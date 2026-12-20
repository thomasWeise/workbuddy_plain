#!/usr/bin/env bash
# Verify and import one WorkBuddy history bundle additively and idempotently.
# Existing memory, task records, sessions and transcripts are preserved.
# Lines, task records, session rows and transcripts already present are skipped.
# New task records are added to the active task store.
# Missing session rows are added to the recent list; missing transcripts are copied.
# The script never restores MCP settings, credentials or active configuration.
# It imports only the newest archive in /workspace.

set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

if [ -n "${VIRTUAL_ENV:-}" ] && [ -x "$VIRTUAL_ENV/bin/python" ]; then
  PYTHON_BIN="$VIRTUAL_ENV/bin/python"
elif [ -n "${HOME:-}" ] && [ -x "$HOME/venv/bin/python" ]; then
  PYTHON_BIN="$HOME/venv/bin/python"
else
  PYTHON_BIN="$(command -v python3 || true)"
fi

if [ -z "$PYTHON_BIN" ] || [ ! -x "$PYTHON_BIN" ]; then
  printf '%s ERROR: Python interpreter is not executable.\n' "$(date +'%Y-%m-%d %H:%M:%S')" >&2
  exit 1
fi

"$PYTHON_BIN" - <<'PY'
"""Verify and import one WorkBuddy history bundle additively."""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import sqlite3
import tempfile
import zipfile
from datetime import datetime
from pathlib import Path
from typing import Any, NoReturn

# Pylint pragmas are kept narrow and justified by the script style.
# pylint: disable=too-many-locals
# pylint: disable=too-many-branches
# pylint: disable=too-many-statements
# pylint: disable=too-many-arguments
# pylint: disable=too-many-return-statements
# pylint: disable=too-many-positional-arguments
# pylint: disable=too-many-lines
# pylint: disable=duplicate-code

ARCHIVE_GLOB = "workbuddy_history_*.zip"
SESSION_LEDGER_NAME = ".handoff-recent-import.json"
TRANSCRIPT_SUFFIXES = {".jsonl", ".ndjson"}
SESSION_ID_RE = re.compile(
    r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-"
    r"[0-9a-fA-F]{4}-[0-9a-fA-F]{12}",
)
SESSION_COLUMNS = (
    "id",
    "cwd",
    "user_id",
    "title",
    "custom_title",
    "status",
    "created_at",
    "updated_at",
    "last_activity_at",
    "source_mode",
    "mode",
    "model",
    "context_window",
    "thought_level",
    "transport",
    "conversation_origin",
    "visibility",
    "is_playground",
    "is_background_automation",
    "project_id",
    "group_id",
    "group_title",
    "unread",
    "deleted_at",
)


def log(message: str) -> None:
    """Print a timestamped status line."""
    now = datetime.now().astimezone().strftime("%Y-%m-%d %H:%M:%S")
    print(f"{now} {message}")


def fail(message: str) -> NoReturn:
    """Print an error and stop immediately."""
    log(f"ERROR: {message}")
    raise SystemExit(1)


def warn(message: str) -> None:
    """Print a timestamped warning and keep going."""
    log(f"WARN: {message}")


def epoch_ms(value: Any) -> int | None:
    """Parse an epoch value or a historical display timestamp."""
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return int(value) if value > 0 else None
    if not isinstance(value, str):
        return None
    text = value.strip()
    if not text:
        return None
    if text.isdigit():
        number = int(text)
        return number if number > 0 else None
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M"):
        try:
            parsed = datetime.strptime(text, fmt)
        except ValueError:
            continue
        tzinfo = datetime.now().astimezone().tzinfo
        return int(parsed.replace(tzinfo=tzinfo).timestamp() * 1000)
    return None


def safe_session_id(value: Any) -> str:
    """Return a filesystem-safe session ID or fail."""
    text = str(value or "").strip()
    if not text or text in {".", ".."}:
        fail(f"invalid session ID: {text!r}")
    if not re.fullmatch(r"[A-Za-z0-9._-]{1,128}", text):
        fail(f"unsafe session ID: {text!r}")
    return text


def project_slug(path: Path) -> str:
    """Return the project directory name used by WorkBuddy."""
    text = str(path).strip("/")
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "-", text).strip("-")
    return cleaned or "workspace"


def now_ms() -> int:
    """Return the current time in milliseconds."""
    return int(datetime.now().astimezone().timestamp() * 1000)


def optional_int(value: Any) -> int | None:
    """Return an integer when the value is numeric."""
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, (int, float)):
        return int(value)
    return None


def text_or_none(value: Any) -> str | None:
    """Return a SQLite-safe scalar text value."""
    if value is None or isinstance(value, (dict, list)):
        return None
    return str(value)


def workbuddy_home() -> Path:
    """Return the WorkBuddy home below the system home directory."""
    home = Path.home() / ".workbuddy"
    if not home.is_dir():
        fail(f"WorkBuddy home does not exist: {home}")
    return home


def database_file(wb_home: Path) -> Path:
    """Find the WorkBuddy database below the home directory."""
    candidate = wb_home / "workbuddy.db"
    if candidate.is_file():
        return candidate
    candidates = sorted(
        path for path in wb_home.glob("*.db") if path.is_file()
    )
    if len(candidates) != 1:
        fail(f"expected exactly one WorkBuddy database in {wb_home}")
    return candidates[0]


def work_dir() -> Path:
    """Return /workspace as the folder used to locate archives."""
    path = Path("/workspace")
    if not path.is_dir():
        fail(f"archive folder does not exist: {path}")
    return path


def digest(path: Path) -> str:
    """Return the SHA-256 digest of a file."""
    return hashlib.sha256(path.read_bytes()).hexdigest()


def line_key(line: str) -> str:
    """Return the comparison key for a memory line."""
    return line.rstrip()


def plain_description(text: str) -> str:
    """Strip the import banner from a task description."""
    parts = text.split("\n", 2)
    if (
        len(parts) == 3
        and parts[0].startswith("Imported from handoff session ")
        and parts[0].endswith(".")
        and parts[1] == ""
    ):
        return parts[2]
    return text


def task_fingerprint(task: dict[str, Any]) -> str:
    """Return a stable fingerprint for a task record."""
    core = {
        "subject": str(task.get("subject", "")),
        "description": plain_description(str(task.get("description", ""))),
        "createdAt": task.get("createdAt"),
    }
    payload = json.dumps(
        core,
        sort_keys=True,
        ensure_ascii=False,
        separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def task_identity(
    source: Path,
    fallback_session: str,
    task: dict[str, Any],
) -> str:
    """Return a unique identity for a task across sessions."""
    source_session = source.parent.name
    if source_session in {"all", "tasks", "."}:
        source_session = fallback_session
    return f"{source_session}:{task.get('id', source.stem)}"


def read_json_set(raw: dict[str, Any], field: str) -> set[str]:
    """Read a list of strings from a JSON object."""
    values = raw.get(field, [])
    if not isinstance(values, list):
        return set()
    return {str(value) for value in values}


def task_json_files(root: Path) -> list[Path]:
    """Return sorted task JSON files under a root."""
    if not root.is_dir():
        return []
    return sorted(
        path
        for path in root.rglob("*.json")
        if path.is_file() and not path.name.startswith(".")
    )


def resolve_user_memory(wb_home: Path) -> Path:
    """Find the user memory file without requiring manual environment setup."""
    legacy = sorted(wb_home.glob("user-*-personal/MEMORY.md"))
    cloud = sorted((wb_home / "memory").glob("*_memory.md"))
    if legacy:
        if len(legacy) > 1:
            log(
                (
                    f"OK: using first of {len(legacy)} user memory "
                    f"files: {legacy[0]}"
                ),
            )
        return legacy[0]
    if cloud:
        if len(cloud) > 1:
            log(
                (
                    f"OK: using first of {len(cloud)} cloud memory "
                    f"files: {cloud[0]}"
                ),
            )
        return cloud[0]
    fallback = wb_home / "memory" / "user_memory.md"
    fallback.parent.mkdir(parents=True, exist_ok=True)
    fallback.write_text("", encoding="utf-8")
    log(f"OK: created empty user memory file: {fallback}")
    return fallback


def select_archive(folder: Path) -> Path:
    """Select the newest history archive in the working folder."""
    candidates = [
        path for path in folder.glob(ARCHIVE_GLOB) if path.is_file()
    ]
    if not candidates:
        fail(f"no {ARCHIVE_GLOB} archive found in {folder}")
    candidate = max(
        candidates,
        key=lambda path: (path.stat().st_mtime_ns, path.name),
    )
    log(f"OK: newest archive selected: {candidate}")
    if not candidate.exists():
        fail(f"history input does not exist: {candidate}")
    return candidate


def select_workspace(database: Path) -> Path:
    """Select the active session workspace from the database."""
    workspace = Path("")
    if database.is_file():
        connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
        row = connection.execute(
            "select cwd from sessions where deleted_at is null "
            "order by coalesce(last_activity_at, updated_at, created_at) "
            "desc limit 1",
        ).fetchone()
        connection.close()
        if row is not None:
            workspace = Path(str(row[0])).expanduser()
    if not str(workspace):
        workspace = Path.cwd()
    if not workspace.is_dir():
        fail(f"workspace does not exist: {workspace}")
    return workspace


def extract_archive(archive: Path) -> tuple[Path, Path]:
    """Extract a zip archive or accept a directory."""
    if archive.is_dir():
        return archive, archive
    if archive.suffix != ".zip":
        fail("history input must be a directory or a zip file")
    extract_root = Path(
        tempfile.mkdtemp(prefix="workbuddy_import_", dir="/tmp"),
    )
    try:
        with zipfile.ZipFile(archive, "r") as bundle:
            if bundle.testzip() is not None:
                fail(f"archive self-check failed: {archive}")
            bundle.extractall(extract_root)
    except zipfile.BadZipFile as exc:
        fail(f"invalid zip archive {archive}: {exc}")
    extracted = sorted(
        path for path in extract_root.iterdir() if path.is_dir()
    )
    if len(extracted) != 1:
        fail("expected exactly one directory inside the history zip")
    return extract_root, extracted[0]


def verify_bundle(handoff: Path) -> str:
    """Verify files, checksums, JSON validity and the main transcript."""
    required = [
        "SHA256SUMS",
        "MANIFEST.md",
        "SESSION_SUMMARY.md",
        "TASK_HISTORY.md",
        "SESSION_HISTORY.md",
        "user-level/MEMORY.md",
        "workspace/MEMORY.md",
        "sessions/session-metadata.json",
    ]
    for name in required:
        if not (handoff / name).is_file():
            fail(f"missing required history file: {name}")
    checked = 0
    for line in (
        (handoff / "SHA256SUMS").read_text(encoding="utf-8").splitlines()
    ):
        if not line.strip():
            continue
        expected, relative = line.split("  ", 1)
        path = handoff / relative.removeprefix("./")
        if not path.is_file():
            fail(f"checksum target is missing: {relative}")
        if digest(path) != expected:
            fail(f"checksum mismatch: {relative}")
        checked += 1
    if not checked:
        fail("SHA256SUMS contains no checksums")
    log(f"OK: verified {checked} checksums")
    json_files = sorted(handoff.rglob("*.json"))
    if not json_files:
        fail("history archive contains no JSON records")
    for path in json_files:
        try:
            json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            fail(f"invalid JSON in {path}: {exc}")
    log(f"OK: validated {len(json_files)} JSON files")
    metadata = json.loads(
        (handoff / "sessions" / "session-metadata.json").read_text(
            encoding="utf-8",
        ),
    )
    session_id = str(metadata.get("id", ""))
    if not session_id:
        fail("session metadata has no session ID")
    transcript = next(
        (
            path
            for path in sorted(
                (handoff / "transcripts").rglob(f"{session_id}.jsonl"),
            )
            if path.is_file() and path.stat().st_size
        ),
        None,
    )
    if transcript is None:
        fail(f"missing or empty main transcript for session {session_id}")
    log(f"OK: main transcript found for session {session_id}")
    return session_id


def load_task_state(
    wb_home: Path,
) -> tuple[Path, set[str], set[str], set[str]]:
    """Load the task import ledger and current identities."""
    root = wb_home / "tasks"
    ledger_path = root / ".handoff-task-import.json"
    imported: set[str] = set()
    identities: set[str] = set()
    fingerprints: set[str] = set()
    if ledger_path.is_file():
        raw = json.loads(ledger_path.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            fail(f"invalid task import ledger: {ledger_path}")
        imported.update(read_json_set(raw, "imported"))
        identities.update(read_json_set(raw, "identities"))
        fingerprints.update(read_json_set(raw, "fingerprints"))
    for legacy in sorted(root.glob("*/.handoff-task-import.json")):
        if legacy == ledger_path or not legacy.is_file():
            continue
        raw = json.loads(legacy.read_text(encoding="utf-8"))
        if isinstance(raw, dict):
            imported.update(read_json_set(raw, "imported"))
    if root.is_dir():
        for path in sorted(root.rglob("*.json")):
            if path.name.startswith(".") or not path.is_file():
                continue
            try:
                task = json.loads(path.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                continue
            if not isinstance(task, dict):
                continue
            identities.add(f"{path.parent.name}:{task.get('id', path.stem)}")
            fingerprints.add(task_fingerprint(task))
    return ledger_path, imported, identities, fingerprints


def collect_seen_lines(targets: list[Path]) -> set[str]:
    """Collect all existing memory lines."""
    seen: set[str] = set()
    for target in targets:
        if not target.is_file():
            continue
        for line in target.read_text(encoding="utf-8").splitlines():
            key = line_key(line)
            if key:
                seen.add(key)
    return seen


def plan_memory_merge(
    sources: list[tuple[Path, Path, str]],
    seen: set[str],
) -> list[dict[str, Any]]:
    """Plan additive memory merges."""
    plan: list[dict[str, Any]] = []
    for source, target, label in sources:
        text = source.read_text(encoding="utf-8")
        additions: list[str] = []
        overlap = False
        for line in text.splitlines():
            key = line_key(line)
            if not key:
                continue
            if key in seen:
                overlap = True
                continue
            additions.append(line)
            seen.add(key)
        if not additions:
            log(f"OK: all lines already present for {label}")
            continue
        if not target.exists() and not overlap:
            plan.append({"action": "copy", "target": target, "text": text})
            log(f"PLAN: would create {label}")
            continue
        header = f"<!-- handoff import: {label} sha256:{digest(source)} -->"
        lines: list[str] = []
        if line_key(header) not in seen:
            lines.append(header)
            seen.add(line_key(header))
        lines.extend(additions)
        plan.append(
            {
                "action": "append",
                "target": target,
                "lines": lines,
                "count": len(additions),
            },
        )
        log(f"PLAN: would add {len(additions)} lines to {label}")
    return plan


def apply_memory_merge(plan: list[dict[str, Any]]) -> None:
    """Apply planned memory merges."""
    for item in plan:
        target = item["target"]
        target.parent.mkdir(parents=True, exist_ok=True)
        if item["action"] == "copy":
            target.write_text(item["text"], encoding="utf-8")
            log(f"OK: created {target}")
            continue
        existing = (
            target.read_text(encoding="utf-8") if target.is_file() else ""
        )
        separator = "" if not existing or existing.endswith("\n") else "\n"
        updated = existing + separator + "\n".join(item["lines"]) + "\n"
        target.write_text(updated, encoding="utf-8")
        log(f"OK: added {item['count']} lines to {target}")


def create_backups(memory_dir: Path, user_memory: Path, stamp: str) -> None:
    """Back up memory files before a change."""
    backup_dir = memory_dir / "backups" / f"handoff-import-{stamp}"
    backup_dir.mkdir(parents=True, exist_ok=False)
    user_backup = user_memory.with_name(
        f"{user_memory.name}.handoff-import-{stamp}.bak",
    )
    shutil.copy2(user_memory, user_backup)
    log(f"OK: user memory backup: {user_backup}")
    for path in sorted(memory_dir.glob("*.md")):
        shutil.copy2(path, backup_dir / path.name)
    log(f"OK: workspace memory backup: {backup_dir}")


def plan_staging(
    task_sources: list[Path],
    task_root: Path,
    stage_root: Path,
    fingerprints: set[str],
    history_source: Path,
) -> list[tuple[Path, Path]]:
    """Plan staged copies of new task records."""
    pairs: list[tuple[Path, Path]] = []
    skipped = 0
    for source in task_sources:
        task = json.loads(source.read_text(encoding="utf-8"))
        if isinstance(task, dict) and task_fingerprint(task) in fingerprints:
            skipped += 1
            continue
        pairs.append(
            (source, stage_root / "tasks" / source.relative_to(task_root)),
        )
    if pairs:
        pairs.insert(0, (history_source, stage_root / "TASK_HISTORY.md"))
    if skipped:
        log(
            (
                f"OK: skipped {skipped} task records already present "
                "in the task store"
            ),
        )
    plan: list[tuple[Path, Path]] = []
    for source, target in pairs:
        if not target.is_file():
            plan.append((source, target))
        elif digest(target) != digest(source):
            log(f"OK: kept existing staged file: {target}")
    if plan:
        log(f"PLAN: would stage {len(plan)} files in {stage_root}")
    else:
        log(f"OK: no new files need staging in {stage_root}")
    return plan


def apply_staging(plan: list[tuple[Path, Path]]) -> None:
    """Apply planned staged copies."""
    for source, target in plan:
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_file() and digest(target) == digest(source):
            continue
        if target.exists():
            continue
        shutil.copy2(source, target)
        log(f"OK: staged {target}")


def plan_task_restore(
    sources: list[Path],
    imported: set[str],
    identities: set[str],
    fingerprints: set[str],
    session_id: str,
) -> list[dict[str, Any]]:
    """Plan restoration of new task records."""
    plan: list[dict[str, Any]] = []
    for source in sources:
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
            },
        )
        imported.add(source_hash)
        identities.add(identity)
        fingerprints.add(fingerprint)
    if plan:
        log(
            (
                f"PLAN: would restore {len(plan)} tasks into the "
                "active task list"
            ),
        )
    else:
        log("OK: no new tasks to restore")
    return plan


def active_session(database: Path) -> str:
    """Return the most recently updated active session ID."""
    if not database.is_file():
        fail(f"WorkBuddy database does not exist: {database}")
    connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
    row = connection.execute(
        "select id from sessions where deleted_at is null "
        "order by updated_at desc limit 1",
    ).fetchone()
    connection.close()
    if row is None:
        fail("no active WorkBuddy session found for task restoration")
    return str(row[0])


def apply_task_restore(
    plan: list[dict[str, Any]],
    database: Path,
    wb_home: Path,
    ledger_path: Path,
    imported: set[str],
    identities: set[str],
    fingerprints: set[str],
) -> None:
    """Restore planned tasks into the active task store."""
    active = active_session(database)
    task_dir = wb_home / "tasks" / active
    task_dir.mkdir(parents=True, exist_ok=True)
    next_id = 1
    for path in task_dir.glob("*.json"):
        if path.stem.isdigit():
            next_id = max(next_id, int(path.stem) + 1)
    for item in plan:
        task = dict(item["task"])
        old_session = item["source"].parent.name
        task["description"] = (
            f"Imported from handoff session {old_session}.\n\n"
            f"{task.get('description', '')}"
        )
        task["id"] = str(next_id)
        target = task_dir / f"{next_id}.json"
        target.write_text(
            json.dumps(task, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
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
        json.dumps(ledger, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    log(f"OK: restored {len(plan)} tasks into {task_dir}")
    log(f"OK: updated global task ledger: {ledger_path}")


def check_database_access(database: Path) -> None:
    """Fail early when the live database cannot be written safely."""
    if not os.access(database, os.R_OK | os.W_OK):
        fail(f"WorkBuddy database is not readable and writable: {database}")
    if not os.access(database.parent, os.W_OK | os.X_OK):
        fail(
            f"WorkBuddy database directory is not writable: {database.parent}",
        )
    connection = sqlite3.connect(str(database), timeout=10)
    try:
        connection.execute("PRAGMA busy_timeout=10000")
        connection.execute("BEGIN IMMEDIATE")
        connection.execute("ROLLBACK")
    except sqlite3.Error as exc:
        fail(f"cannot acquire a write lock on {database}: {exc}")
    finally:
        connection.close()
    log(f"OK: database is writable: {database}")


def check_projects_access(projects_root: Path) -> None:
    """Fail early when transcripts cannot be copied."""
    projects_root.mkdir(parents=True, exist_ok=True)
    if not os.access(projects_root, os.W_OK | os.X_OK):
        fail(f"transcript directory is not writable: {projects_root}")


def load_session_ledger(
    wb_home: Path,
) -> tuple[Path, set[str], dict[str, str]]:
    """Load the session and transcript import ledger."""
    ledger_path = wb_home / SESSION_LEDGER_NAME
    session_ids: set[str] = set()
    transcripts: dict[str, str] = {}
    if not ledger_path.is_file():
        return ledger_path, session_ids, transcripts
    try:
        raw = json.loads(ledger_path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        fail(f"invalid recent-import ledger {ledger_path}: {exc}")
    if not isinstance(raw, dict):
        fail(f"invalid recent-import ledger: {ledger_path}")
    session_ids.update(read_json_set(raw, "sessionIds"))
    stored = raw.get("transcripts", {})
    if not isinstance(stored, dict):
        fail(f"invalid transcript ledger in {ledger_path}")
    for key, value in stored.items():
        if isinstance(value, str):
            transcripts[str(key)] = value
    return ledger_path, session_ids, transcripts


def write_session_ledger(
    path: Path,
    session_ids: set[str],
    transcripts: dict[str, str],
) -> None:
    """Write the session and transcript import ledger atomically."""
    payload = {
        "version": 1,
        "sessionIds": sorted(session_ids),
        "transcripts": dict(sorted(transcripts.items())),
    }
    tmp = path.with_name(f"{path.name}.tmp")
    tmp.write_text(
        json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    os.replace(tmp, path)
    log(f"OK: updated recent-import ledger: {path}")


def session_sort_key(record: dict[str, Any]) -> int:
    """Return the best available activity time for a session record."""
    for field in (
        "last_activity_at_ms",
        "last_activity_at",
        "updated_at_ms",
        "updated_at",
        "created_at_ms",
        "created_at",
    ):
        value = epoch_ms(record.get(field))
        if value:
            return value
    return 0


def load_session_records(handoff: Path) -> list[dict[str, Any]]:
    """Load and validate sanitized session records from the archive."""
    root = handoff / "sessions" / "all"
    paths = sorted(root.glob("*.json"))
    if not paths:
        fail("history archive contains no session records")
    records: list[dict[str, Any]] = []
    seen: set[str] = set()
    for path in paths:
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            fail(f"invalid session record {path}: {exc}")
        if not isinstance(raw, dict):
            fail(f"session record is not an object: {path}")
        session_id = safe_session_id(raw.get("id") or path.stem)
        if session_id in seen:
            continue
        raw["id"] = session_id
        seen.add(session_id)
        records.append(raw)
    records.sort(key=session_sort_key, reverse=True)
    log(f"OK: session records discovered: {len(records)}")
    return records


def current_user_id(database: Path) -> str:
    """Return the current WorkBuddy user ID from the live database."""
    connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
    try:
        row = connection.execute(
            "select user_id from sessions where deleted_at is null "
            "order by coalesce(last_activity_at, updated_at, created_at) "
            "desc limit 1",
        ).fetchone()
    finally:
        connection.close()
    if row is None:
        fail("no active WorkBuddy user found for session restoration")
    return str(row[0])


def existing_session_state(database: Path) -> tuple[set[str], set[str]]:
    """Return current session IDs and workspace paths."""
    connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
    try:
        session_ids = {
            str(row[0])
            for row in connection.execute("select id from sessions")
        }
        workspaces = {
            str(row[0])
            for row in connection.execute("select path from workspaces")
        }
    finally:
        connection.close()
    return session_ids, workspaces


def resolve_session_cwd(record: dict[str, Any], workspace: Path) -> Path:
    """Use the historical workspace when it exists, else the live one."""
    original = str(record.get("cwd") or "")
    if original:
        candidate = Path(original).expanduser()
        if candidate.is_dir():
            return candidate
    return workspace


def session_values(
    record: dict[str, Any],
    user_id: str,
    cwd: Path,
    now: int,
) -> tuple[Any, ...]:
    """Build one INSERT row for a historical session."""
    created = (
        epoch_ms(record.get("created_at_ms"))
        or epoch_ms(record.get("created_at"))
        or now
    )
    updated = (
        epoch_ms(record.get("updated_at_ms"))
        or epoch_ms(record.get("updated_at"))
        or created
    )
    last = (
        epoch_ms(record.get("last_activity_at_ms"))
        or epoch_ms(record.get("last_activity_at"))
        or updated
    )
    return (
        safe_session_id(record.get("id")),
        str(cwd),
        user_id,
        text_or_none(record.get("title")),
        text_or_none(record.get("custom_title")),
        str(record.get("status") or "Pending"),
        created,
        updated,
        last,
        text_or_none(record.get("source_mode")),
        text_or_none(record.get("mode")),
        text_or_none(record.get("model")),
        optional_int(record.get("context_window")),
        text_or_none(record.get("thought_level")),
        str(record.get("transport") or "local"),
        text_or_none(record.get("conversation_origin")),
        text_or_none(record.get("visibility")),
        optional_int(record.get("is_playground")) or 0,
        optional_int(record.get("is_background_automation")) or 0,
        text_or_none(record.get("project_id")),
        text_or_none(record.get("group_id")),
        text_or_none(record.get("group_title")),
        optional_int(record.get("unread")) or 0,
        None,
    )


def plan_session_rows(
    records: list[dict[str, Any]],
    database: Path,
    workspace: Path,
    imported_ids: set[str],
    now: int,
) -> list[tuple[Any, ...]]:
    """Plan missing session rows for the recent list."""
    existing_ids, _ = existing_session_state(database)
    user_id = current_user_id(database)
    rows: list[tuple[Any, ...]] = []
    for record in records:
        session_id = safe_session_id(record.get("id"))
        if session_id in existing_ids or session_id in imported_ids:
            continue
        cwd = resolve_session_cwd(record, workspace)
        rows.append(session_values(record, user_id, cwd, now))
    if rows:
        log(f"PLAN: would restore {len(rows)} session(s) to the recent list")
    else:
        log("OK: no new sessions to restore")
    return rows


def plan_workspace_rows(
    database: Path,
    paths: set[str],
    now: int,
) -> list[tuple[str, int]]:
    """Plan missing workspace rows for restored sessions."""
    _, existing = existing_session_state(database)
    rows = [(path, now) for path in sorted(paths) if path not in existing]
    if rows:
        log(f"PLAN: would add {len(rows)} workspace row(s)")
    return rows


def plan_transcript_copies(
    handoff: Path,
    cwd_map: dict[str, Path],
    workspace: Path,
    projects_root: Path,
    ledger: dict[str, str],
) -> list[dict[str, Any]]:
    """Plan transcript copies into live project directories."""
    source_root = handoff / "transcripts" / "all"
    if not source_root.is_dir():
        warn("history archive has no transcript directory")
        return []
    plan: list[dict[str, Any]] = []
    for source in sorted(source_root.rglob("*")):
        if not source.is_file() or source.suffix not in TRANSCRIPT_SUFFIXES:
            continue
        relative = source.relative_to(source_root)
        if len(relative.parts) < 2:
            warn(f"transcript has no project directory; skipped: {relative}")
            continue
        match = SESSION_ID_RE.search(relative.name)
        if match is None:
            for part in relative.parts[1:-1]:
                match = SESSION_ID_RE.search(part)
                if match is not None:
                    break
        if match is None:
            warn(f"transcript has no session ID; skipped: {relative}")
            continue
        cwd = cwd_map.get(match.group(0), workspace)
        destination = Path(project_slug(cwd)).joinpath(*relative.parts[1:])
        key = destination.as_posix()
        target = projects_root / destination
        if key in ledger or target.exists():
            continue
        plan.append(
            {
                "source": source,
                "target": target,
                "key": key,
                "digest": digest(source),
            },
        )
    if plan:
        log(f"PLAN: would copy {len(plan)} transcript(s)")
    else:
        log("OK: no new transcripts to copy")
    return plan


def backup_database(database: Path, stamp: str) -> None:
    """Create a consistent database backup before changing session rows."""
    backup_dir = database.parent / "backups"
    backup_dir.mkdir(parents=True, exist_ok=True)
    target = backup_dir / f"{database.name}.handoff-recent-{stamp}.bak"
    if target.exists():
        fail(f"database backup already exists: {target}")
    source_connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
    target_connection = sqlite3.connect(str(target))
    try:
        source_connection.backup(target_connection)
    except (sqlite3.Error, OSError) as exc:
        fail(f"database backup failed: {exc}")
    finally:
        target_connection.close()
        source_connection.close()
    log(f"OK: database backup: {target}")


def apply_session_restore(
    session_rows: list[tuple[Any, ...]],
    workspace_rows: list[tuple[str, int]],
    transcript_plan: list[dict[str, Any]],
    database: Path,
) -> None:
    """Apply session, workspace and transcript changes transactionally."""
    created: list[Path] = []
    connection = sqlite3.connect(str(database), timeout=10)
    try:
        connection.execute("PRAGMA busy_timeout=10000")
        connection.execute("BEGIN IMMEDIATE")
        if session_rows:
            columns = ",".join(SESSION_COLUMNS)
            markers = ",".join("?" for _ in SESSION_COLUMNS)
            connection.executemany(
                f"insert into sessions ({columns}) values ({markers})",
                session_rows,
            )
        if workspace_rows:
            connection.executemany(
                "insert or ignore into workspaces (path,last_opened_at) "
                "values (?,?)",
                workspace_rows,
            )
        for item in transcript_plan:
            target = item["target"]
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(item["source"], target)
            created.append(target)
        connection.commit()
    except (sqlite3.Error, OSError) as exc:
        connection.rollback()
        for target in created:
            try:
                target.unlink()
            except OSError:
                pass
        fail(f"failed to restore recent sessions: {exc}")
    finally:
        connection.close()
    log(f"OK: restored {len(session_rows)} session(s) to the recent list")
    log(f"OK: added {len(workspace_rows)} workspace row(s)")
    log(f"OK: copied {len(transcript_plan)} transcript(s)")


def plan_source_pointer(
    pointer: Path,
    handoff_id: str,
    session_id: str,
    task_root: Path,
) -> list[str] | None:
    """Plan a source pointer entry."""
    entry = f"- `{handoff_id}` | session `{session_id}` | tasks `{task_root}`"
    if pointer.is_file():
        existing = {
            line_key(line)
            for line in pointer.read_text(encoding="utf-8").splitlines()
            if line.strip()
        }
        if entry in existing:
            log(f"OK: source pointer already present in {pointer}")
            return None
        log("PLAN: would add an entry to the source pointer")
        return [entry]
    log("PLAN: would create the source pointer")
    return [
        "# Handoff sources",
        "",
        "This file lists imported WorkBuddy history archives.",
        "",
        entry,
    ]


def apply_source_pointer(pointer: Path, lines: list[str]) -> None:
    """Apply the planned source pointer entry."""
    existing = pointer.read_text(encoding="utf-8") if pointer.is_file() else ""
    separator = "" if not existing or existing.endswith("\n") else "\n"
    pointer.parent.mkdir(parents=True, exist_ok=True)
    pointer.write_text(
        existing + separator + "\n".join(lines) + "\n",
        encoding="utf-8",
    )
    log(f"OK: updated source pointer: {pointer}")


def main() -> None:
    """Import one archive and log a short summary."""
    wb_home = workbuddy_home()
    database = database_file(wb_home)
    check_database_access(database)
    folder = work_dir()
    archive = select_archive(folder)
    workspace = select_workspace(database)
    temp_root, handoff = extract_archive(archive)
    session_id = verify_bundle(handoff)

    session_records = load_session_records(handoff)
    session_ledger_path, session_ledger_ids, transcript_ledger = (
        load_session_ledger(wb_home)
    )
    cwd_map = {
        safe_session_id(record.get("id")): resolve_session_cwd(
            record,
            workspace,
        )
        for record in session_records
    }
    timestamp = now_ms()
    session_rows = plan_session_rows(
        session_records,
        database,
        workspace,
        session_ledger_ids,
        timestamp,
    )
    planned_cwds = {str(cwd_map[str(row[0])]) for row in session_rows}
    workspace_rows = plan_workspace_rows(database, planned_cwds, timestamp)
    projects_root = wb_home / "projects"
    transcript_plan = plan_transcript_copies(
        handoff,
        cwd_map,
        workspace,
        projects_root,
        transcript_ledger,
    )

    user_memory = resolve_user_memory(wb_home)
    memory_dir = workspace / ".workbuddy" / "memory"
    handoff_id = digest(handoff / "SHA256SUMS")
    stamp = datetime.now().astimezone().strftime("%Y%m%d-%H%M%S-%f")
    seen = collect_seen_lines([user_memory, *sorted(memory_dir.glob("*.md"))])
    memory_sources: list[tuple[Path, Path, str]] = [
        (
            handoff / "user-level" / "MEMORY.md",
            user_memory,
            "user-level MEMORY.md",
        ),
    ]
    for source in sorted((handoff / "workspace").glob("*.md")):
        memory_sources.append(
            (source, memory_dir / source.name, f"workspace/{source.name}"),
        )
    memory_plan = plan_memory_merge(memory_sources, seen)

    all_tasks = task_json_files(handoff / "tasks" / "all")
    if all_tasks:
        task_root = handoff / "tasks" / "all"
        sources = all_tasks
    else:
        task_root = handoff / "tasks"
        sources = task_json_files(task_root)
    staged_root = memory_dir.parent / "handoff" / f"import-{handoff_id[:12]}"
    ledger, imported, identities, fingerprints = load_task_state(wb_home)
    stage_plan = plan_staging(
        sources,
        task_root,
        staged_root,
        fingerprints,
        handoff / "TASK_HISTORY.md",
    )
    restore_plan = plan_task_restore(
        sources,
        imported,
        identities,
        fingerprints,
        session_id,
    )

    pointer = memory_dir / "HANDOFF_SOURCE.md"
    pointer_plan = plan_source_pointer(
        pointer,
        handoff_id[:12],
        session_id,
        staged_root / "tasks",
    )
    changes = len(memory_plan) + len(stage_plan) + len(restore_plan)
    changes += len(session_rows) + len(workspace_rows) + len(transcript_plan)
    changes += 1 if pointer_plan else 0
    if changes:
        create_backups(memory_dir, user_memory, stamp)
        if session_rows or workspace_rows or transcript_plan:
            backup_database(database, stamp)
        if transcript_plan:
            check_projects_access(projects_root)
    else:
        log("OK: no changes needed; this archive is already imported")
    apply_memory_merge(memory_plan)
    apply_staging(stage_plan)
    if restore_plan:
        apply_task_restore(
            restore_plan,
            database,
            wb_home,
            ledger,
            imported,
            identities,
            fingerprints,
        )
    if session_rows or workspace_rows or transcript_plan:
        apply_session_restore(
            session_rows,
            workspace_rows,
            transcript_plan,
            database,
        )
        write_session_ledger(
            session_ledger_path,
            session_ledger_ids | {str(row[0]) for row in session_rows},
            transcript_ledger
            | {item["key"]: item["digest"] for item in transcript_plan},
        )
    if pointer_plan:
        apply_source_pointer(pointer, pointer_plan)
    log(f"OK: applied {changes} change(s)")
    log(f"OK: history archive verified from {handoff}")
    log(f"OK: history identity: {handoff_id[:12]}")
    log(f"OK: workspace memory directory: {memory_dir}")
    log(f"OK: user memory file: {user_memory}")
    shutil.rmtree(temp_root, ignore_errors=True)


main()
PY
