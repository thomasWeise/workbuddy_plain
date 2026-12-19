#!/usr/bin/env bash
# Verify and import a WorkBuddy history bundle additively and idempotently.
# Existing memory and task records are preserved.
# Memory lines and task records that already exist anywhere are skipped.
# New task records are added to the active task store by default.
# Use --no-restore-tasks to stage records without changing the active task store.
# The script never restores MCP settings, credentials, or active configuration.

set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

PYTHON="${PYTHON:-/home/user/venv/bin/python}"

if [ ! -x "$PYTHON" ]; then
  printf '%s ERROR: Python interpreter is not executable: %s\n' "$(date +'%0Y-%0m-%0d %0R:%0S')" "$PYTHON" >&2
  exit 1
fi

"$PYTHON" - "$@" <<'PY'
import hashlib
import json
import os
import shutil
import sqlite3
import sys
import tempfile
import zipfile
from datetime import datetime
from pathlib import Path


def log(message):
    now = datetime.now().astimezone().strftime("%Y-%m-%d %H:%M:%S")
    print(f"{now} {message}")


def fail(message):
    log(f"ERROR: {message}")
    raise SystemExit(1)


def parse_args(argv):
    dry_run = False
    restore_tasks = True
    restore_choice = None
    positional = []
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg in {"-h", "--help"}:
            print(
                "Usage: workbuddy_import.sh [--dry-run] [--no-restore-tasks] [HISTORY_DIR_OR_ZIP] [WORKSPACE_DIR]"
            )
            print("  --dry-run  Validate and report changes without writing files.")
            print(
                "  --restore-tasks  Accepted for compatibility; task restoration is the default."
            )
            print(
                "  --no-restore-tasks  Stage records without changing the active task list."
            )
            print(
                "  HISTORY_DIR_OR_ZIP  Defaults to the newest /workspace/workbuddy_history_*.zip."
            )
            print(
                "  WORKSPACE_DIR       Defaults to the active WorkBuddy session workspace."
            )
            print(
                "Environment overrides: WORKBUDDY_HOME, WORKBUDDY_DB, WB_USER_MEMORY, WB_IMPORT_WORKSPACE, WB_HISTORY_INPUT_DIR."
            )
            raise SystemExit(0)
        if arg == "--dry-run":
            dry_run = True
            index += 1
            continue
        if arg == "--restore-tasks":
            if restore_choice is False:
                fail("--restore-tasks and --no-restore-tasks cannot be combined")
            restore_choice = True
            restore_tasks = True
            index += 1
            continue
        if arg == "--no-restore-tasks":
            if restore_choice is True:
                fail("--restore-tasks and --no-restore-tasks cannot be combined")
            restore_choice = False
            restore_tasks = False
            index += 1
            continue
        positional.append(arg)
        index += 1
    if len(positional) > 2:
        fail("too many arguments")
    return dry_run, restore_tasks, positional


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def line_key(line):
    return line.rstrip()


def plain_description(text):
    parts = text.split("\n", 2)
    if (
        len(parts) == 3
        and parts[0].startswith("Imported from handoff session ")
        and parts[0].endswith(".")
        and parts[1] == ""
    ):
        return parts[2]
    return text


def task_fingerprint(task):
    core = {
        "subject": str(task.get("subject", "")),
        "description": plain_description(str(task.get("description", ""))),
        "createdAt": task.get("createdAt"),
    }
    payload = json.dumps(
        core, sort_keys=True, ensure_ascii=False, separators=(",", ":")
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def task_identity(source, fallback_session, task):
    source_session = source.parent.name
    if source_session in {"all", "tasks", "."}:
        source_session = fallback_session
    return f"{source_session}:{task.get('id', source.stem)}"


def read_json_set(raw, field):
    values = raw.get(field, [])
    if not isinstance(values, list):
        return set()
    return {str(value) for value in values}


def task_json_files(root):
    if not root.is_dir():
        return []
    return sorted(
        path
        for path in root.rglob("*.json")
        if path.is_file() and not path.name.startswith(".")
    )


def load_task_state(wb_home):
    task_root = wb_home / "tasks"
    ledger_path = task_root / ".handoff-task-import.json"
    imported = set()
    identities = set()
    fingerprints = set()
    if ledger_path.is_file():
        raw = json.loads(ledger_path.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            fail(f"invalid task import ledger: {ledger_path}")
        imported.update(read_json_set(raw, "imported"))
        identities.update(read_json_set(raw, "identities"))
        fingerprints.update(read_json_set(raw, "fingerprints"))
    for legacy in sorted(task_root.glob("*/.handoff-task-import.json")):
        if legacy == ledger_path or not legacy.is_file():
            continue
        raw = json.loads(legacy.read_text(encoding="utf-8"))
        if isinstance(raw, dict):
            imported.update(read_json_set(raw, "imported"))
    if task_root.is_dir():
        for path in sorted(task_root.rglob("*.json")):
            if path.name.startswith(".") or not path.is_file():
                continue
            try:
                task = json.loads(path.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                continue
            if not isinstance(task, dict):
                continue
            raw_id = task.get("id", path.stem)
            identities.add(f"{path.parent.name}:{raw_id}")
            fingerprints.add(task_fingerprint(task))
    return ledger_path, imported, identities, fingerprints


def collect_seen_lines(targets):
    seen = set()
    for target in targets:
        if not target.is_file():
            continue
        for line in target.read_text(encoding="utf-8").splitlines():
            key = line_key(line)
            if key:
                seen.add(key)
    return seen


def plan_memory_merge(memory_sources, seen_lines):
    plan = []
    for source, target, label in memory_sources:
        source_text = source.read_text(encoding="utf-8")
        additions = []
        overlap = False
        for line in source_text.splitlines():
            key = line_key(line)
            if not key:
                continue
            if key in seen_lines:
                overlap = True
                continue
            additions.append(line)
            seen_lines.add(key)
        if not additions:
            log(f"OK: all lines already present for {label}")
            continue
        if not target.exists() and not overlap:
            plan.append(
                {
                    "action": "copy",
                    "source": source,
                    "target": target,
                    "text": source_text,
                }
            )
            log(f"DRY-RUN: would create {label}")
            continue
        header = f"<!-- handoff import: {label} sha256:{digest(source)} -->"
        lines_to_write = []
        header_key = line_key(header)
        if header_key not in seen_lines:
            lines_to_write.append(header)
            seen_lines.add(header_key)
        lines_to_write.extend(additions)
        plan.append(
            {
                "action": "append",
                "source": source,
                "target": target,
                "lines": lines_to_write,
                "count": len(additions),
            }
        )
        log(f"DRY-RUN: would add {len(additions)} lines to {label}")
    return plan


def apply_memory_merge(plan):
    for item in plan:
        target = item["target"]
        target.parent.mkdir(parents=True, exist_ok=True)
        if item["action"] == "copy":
            target.write_text(item["text"], encoding="utf-8")
            log(f"OK: created {target}")
            continue
        existing_text = target.read_text(encoding="utf-8") if target.is_file() else ""
        separator = "" if not existing_text or existing_text.endswith("\n") else "\n"
        updated = existing_text + separator + "\n".join(item["lines"]) + "\n"
        target.write_text(updated, encoding="utf-8")
        log(f"OK: added {item['count']} lines to {target}")


def create_backups(memory_dir, user_memory, stamp):
    backup_dir = memory_dir / "backups" / f"handoff-import-{stamp}"
    backup_dir.mkdir(parents=True, exist_ok=False)
    user_backup = user_memory.with_name(
        f"{user_memory.name}.handoff-import-{stamp}.bak"
    )
    shutil.copy2(user_memory, user_backup)
    log(f"OK: user memory backup: {user_backup}")
    for path in sorted(memory_dir.glob("*.md")):
        shutil.copy2(path, backup_dir / path.name)
    log(f"OK: workspace memory backup: {backup_dir}")


def plan_staging(
    task_sources, task_source_root, stage_root, fingerprints, history_source
):
    pairs = []
    skipped = 0
    for source in task_sources:
        task = json.loads(source.read_text(encoding="utf-8"))
        if isinstance(task, dict) and task_fingerprint(task) in fingerprints:
            skipped += 1
            continue
        relative = source.relative_to(task_source_root)
        pairs.append((source, stage_root / "tasks" / relative))
    if pairs:
        pairs.insert(0, (history_source, stage_root / "TASK_HISTORY.md"))
    if skipped:
        log(f"OK: skipped {skipped} task records already present in the task store")
    plan = []
    for source, target in pairs:
        if not target.is_file():
            plan.append((source, target))
            continue
        if digest(target) != digest(source):
            log(f"OK: kept existing staged file: {target}")
    if plan:
        log(f"DRY-RUN: would stage {len(plan)} files in {stage_root}")
    else:
        log(f"OK: no new files need staging in {stage_root}")
    return plan


def apply_staging(plan):
    for source, target in plan:
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_file() and digest(target) == digest(source):
            continue
        if target.exists():
            continue
        shutil.copy2(source, target)
        log(f"OK: staged {target}")


def plan_task_restore(restore_sources, imported, identities, fingerprints, session_id):
    plan = []
    for source in restore_sources:
        source_hash = digest(source)
        task = json.loads(source.read_text(encoding="utf-8"))
        if not isinstance(task, dict):
            continue
        identity = task_identity(source, session_id, task)
        fingerprint = task_fingerprint(task)
        if (
            source_hash in imported
            or identity in identities
            or fingerprint in fingerprints
        ):
            continue
        plan.append(
            {
                "source": source,
                "task": task,
                "identity": identity,
                "fingerprint": fingerprint,
                "sourceHash": source_hash,
            }
        )
        imported.add(source_hash)
        identities.add(identity)
        fingerprints.add(fingerprint)
    if plan:
        log(f"DRY-RUN: would restore {len(plan)} tasks into the active task list")
    else:
        log("OK: no new tasks to restore")
    return plan


def active_session(database):
    if not database.is_file():
        fail(f"WorkBuddy database does not exist: {database}")
    connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
    row = connection.execute(
        "select id from sessions where deleted_at is null "
        "order by updated_at desc limit 1"
    ).fetchone()
    connection.close()
    if row is None:
        fail("no active WorkBuddy session found for task restoration")
    return str(row[0])


def apply_task_restore(
    plan,
    database,
    wb_home,
    ledger_path,
    imported,
    identities,
    fingerprints,
):
    active_session_id = active_session(database)
    active_task_dir = wb_home / "tasks" / active_session_id
    active_task_dir.mkdir(parents=True, exist_ok=True)
    next_id = 1
    for path in active_task_dir.glob("*.json"):
        if path.stem.isdigit():
            next_id = max(next_id, int(path.stem) + 1)
    for item in plan:
        task = dict(item["task"])
        source = item["source"]
        old_session = source.parent.name
        description = str(task.get("description", ""))
        task["description"] = (
            f"Imported from handoff session {old_session}.\n\n{description}"
        )
        task["id"] = str(next_id)
        target = active_task_dir / f"{next_id}.json"
        target.write_text(
            json.dumps(task, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        imported.add(item["sourceHash"])
        identities.add(item["identity"])
        fingerprints.add(item["fingerprint"])
        next_id += 1
    ledger = {
        "version": 2,
        "imported": sorted(imported),
        "identities": sorted(identities),
        "fingerprints": sorted(fingerprints),
    }
    ledger_path.parent.mkdir(parents=True, exist_ok=True)
    ledger_path.write_text(
        json.dumps(ledger, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    log(f"OK: restored {len(plan)} tasks into {active_task_dir}")
    log(f"OK: updated global task ledger: {ledger_path}")


def plan_source_pointer(pointer, handoff_id, session_id, task_destination_root):
    entry = (
        f"- `{handoff_id}` | session `{session_id}` | tasks `{task_destination_root}`"
    )
    if pointer.is_file():
        existing = {
            line_key(line)
            for line in pointer.read_text(encoding="utf-8").splitlines()
            if line.strip()
        }
        if entry in existing:
            log(f"OK: source pointer already present in {pointer}")
            return None
        lines = [entry]
    else:
        lines = [
            "# Handoff sources",
            "",
            "This file lists imported WorkBuddy history archives.",
            "",
            entry,
        ]
    log(f"DRY-RUN: would add an entry to {pointer}")
    return lines


def apply_source_pointer(pointer, lines):
    existing_text = pointer.read_text(encoding="utf-8") if pointer.is_file() else ""
    separator = "" if not existing_text or existing_text.endswith("\n") else "\n"
    pointer.parent.mkdir(parents=True, exist_ok=True)
    pointer.write_text(
        existing_text + separator + "\n".join(lines) + "\n", encoding="utf-8"
    )
    log(f"OK: updated source pointer: {pointer}")


dry_run, restore_tasks, positional = parse_args(sys.argv[1:])
wb_home = Path(os.environ.get("WORKBUDDY_HOME", "/home/user/.workbuddy"))
database = Path(os.environ.get("WORKBUDDY_DB", str(wb_home / "workbuddy.db")))
input_dir = Path(os.environ.get("WB_HISTORY_INPUT_DIR", "/workspace"))

handoff_input = Path(positional[0]) if positional else None
if handoff_input is None:
    candidates = sorted(input_dir.glob("workbuddy_history_*.zip"))
    if not candidates:
        fail(f"no workbuddy_history_*.zip found in {input_dir}")
    handoff_input = candidates[-1]
if not handoff_input.exists():
    fail(f"history input does not exist: {handoff_input}")

workspace_dir = Path(positional[1]) if len(positional) > 1 else None
if workspace_dir is None:
    override = os.environ.get("WB_IMPORT_WORKSPACE", "")
    if override:
        workspace_dir = Path(override)
if workspace_dir is None and database.is_file():
    connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
    row = connection.execute(
        "select cwd from sessions where deleted_at is null "
        "order by updated_at desc limit 1"
    ).fetchone()
    connection.close()
    if row is not None:
        workspace_dir = Path(row[0])
if workspace_dir is None:
    workspace_dir = Path("/workspace")
if not workspace_dir.is_dir():
    fail(f"workspace does not exist: {workspace_dir}")
assert workspace_dir is not None

handoff_dir = None
if handoff_input.is_dir():
    handoff_dir = handoff_input
elif handoff_input.suffix == ".zip":
    extract_root = Path(tempfile.mkdtemp(prefix="workbuddy_import_", dir="/tmp"))
    with zipfile.ZipFile(handoff_input, "r") as archive:
        archive.extractall(extract_root)
    extracted = sorted(path for path in extract_root.iterdir() if path.is_dir())
    if len(extracted) != 1:
        fail("expected exactly one directory inside the history zip")
    handoff_dir = extracted[0]
else:
    fail("history input must be a directory or a zip file")
assert handoff_dir is not None

required = [
    "SHA256SUMS",
    "MANIFEST.md",
    "SESSION_SUMMARY.md",
    "TASK_HISTORY.md",
    "SESSION_HISTORY.md",
    "IMPORT_PROMPT.md",
    "user-level/MEMORY.md",
    "workspace/MEMORY.md",
    "sessions/session-metadata.json",
]
for name in required:
    if not (handoff_dir / name).is_file():
        fail(f"missing required history file: {name}")

checksum_text = (handoff_dir / "SHA256SUMS").read_text(encoding="utf-8")
checked = 0
for line in checksum_text.splitlines():
    if not line.strip():
        continue
    expected, relative_name = line.split("  ", 1)
    relative_name = relative_name.removeprefix("./")
    path = handoff_dir / relative_name
    if not path.is_file():
        fail(f"checksum target is missing: {relative_name}")
    if digest(path) != expected:
        fail(f"checksum mismatch: {relative_name}")
    checked += 1
log(f"OK: verified {checked} checksums")

json_files = sorted(handoff_dir.rglob("*.json"))
if not json_files:
    fail("history archive contains no JSON records")
for path in json_files:
    try:
        json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        fail(f"invalid JSON in {path}: {exc}")
log(f"OK: validated {len(json_files)} JSON files")

metadata = json.loads(
    (handoff_dir / "sessions/session-metadata.json").read_text(encoding="utf-8")
)
session_id = str(metadata.get("id", ""))
if not session_id:
    fail("session metadata has no session ID")
transcript_path = next(
    (
        path
        for path in sorted((handoff_dir / "transcripts").rglob(f"{session_id}.jsonl"))
        if path.is_file()
    ),
    None,
)
if transcript_path is None or transcript_path.stat().st_size == 0:
    fail(f"missing or empty main transcript for session {session_id}")
log(f"OK: main transcript found for session {session_id}")

user_override = os.environ.get("WB_USER_MEMORY", "")
if user_override:
    user_memory = Path(user_override)
else:
    candidates = sorted(wb_home.glob("user-*-personal/MEMORY.md"))
    if len(candidates) != 1:
        fail("expected exactly one user memory file; set WB_USER_MEMORY")
    user_memory = candidates[0]
if not user_memory.is_file():
    fail(f"user memory file does not exist: {user_memory}")

memory_dir = workspace_dir / ".workbuddy/memory"
handoff_id = digest(handoff_dir / "SHA256SUMS")
stamp = datetime.now().astimezone().strftime("%Y%m%d-%H%M%S-%f")
seen_lines = collect_seen_lines([user_memory, *sorted(memory_dir.glob("*.md"))])
memory_sources = [
    (handoff_dir / "user-level/MEMORY.md", user_memory, "user-level MEMORY.md")
]
for source in sorted((handoff_dir / "workspace").glob("*.md")):
    memory_sources.append(
        (source, memory_dir / source.name, f"workspace/{source.name}")
    )
memory_plan = plan_memory_merge(memory_sources, seen_lines)

all_task_sources = task_json_files(handoff_dir / "tasks/all")
if all_task_sources:
    task_source_root = handoff_dir / "tasks/all"
    task_sources = all_task_sources
else:
    task_source_root = handoff_dir / "tasks"
    task_sources = task_json_files(task_source_root)
staged_root = memory_dir.parent / "handoff" / f"import-{handoff_id[:12]}"
task_destination_root = staged_root / "tasks"
ledger_path, imported, identities, fingerprints = load_task_state(wb_home)
stage_plan = plan_staging(
    task_sources,
    task_source_root,
    staged_root,
    fingerprints,
    handoff_dir / "TASK_HISTORY.md",
)

restore_sources = task_sources
if restore_tasks:
    restore_plan = plan_task_restore(
        restore_sources, imported, identities, fingerprints, session_id
    )
else:
    restore_plan = []
    log(
        "OK: task restoration disabled with --no-restore-tasks; active task state is untouched"
    )

pointer = memory_dir / "HANDOFF_SOURCE.md"
pointer_plan = plan_source_pointer(
    pointer, handoff_id[:12], session_id, task_destination_root
)
change_count = (
    len(memory_plan) + len(stage_plan) + len(restore_plan) + (1 if pointer_plan else 0)
)

if dry_run:
    log(f"DRY-RUN: {change_count} change(s) planned")
else:
    if change_count:
        create_backups(memory_dir, user_memory, stamp)
    else:
        log("OK: no changes needed; this history archive is already imported")
    apply_memory_merge(memory_plan)
    apply_staging(stage_plan)
    if restore_plan:
        apply_task_restore(
            restore_plan,
            database,
            wb_home,
            ledger_path,
            imported,
            identities,
            fingerprints,
        )
    if pointer_plan is not None:
        apply_source_pointer(pointer, pointer_plan)
    log(f"OK: applied {change_count} change(s)")

log(f"OK: history archive verified from {handoff_dir}")
log(f"OK: history identity: {handoff_id[:12]}")
log(f"OK: workspace memory directory: {memory_dir}")
log(f"OK: user memory file: {user_memory}")
PY
