#!/usr/bin/env bash
# Create a portable WorkBuddy history zip archive.
# The archive contains memory, task records, sanitized session metadata, and transcripts.
# It excludes MCP settings, credentials, persona files, and the full database.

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
from datetime import UTC, datetime
from pathlib import Path


def log(message):
    now = datetime.now(UTC).strftime("%Y-%m-%d %H:%M:%S")
    print(f"{now} {message}")


def fail(message):
    log(f"ERROR: {message}")
    raise SystemExit(1)


def parse_args(argv):
    output = ""
    project = ""
    force = False
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg in {"-h", "--help"}:
            print("Usage: workbuddy_export.sh [--output ZIP] [--project DIR] [--force]")
            print("  --output ZIP   Write the WorkBuddy history archive to ZIP.")
            print(
                "  --project DIR  Use DIR as the workspace instead of the active session workspace."
            )
            print("  --force        Replace an existing output zip file.")
            print(
                "Environment overrides: WORKBUDDY_HOME, WORKBUDDY_DB, WB_USER_MEMORY, WB_SESSION_ID."
            )
            raise SystemExit(0)
        if arg == "--output":
            if index + 1 >= len(argv):
                fail("--output requires a zip path")
            output = argv[index + 1]
            index += 2
            continue
        if arg == "--project":
            if index + 1 >= len(argv):
                fail("--project requires a directory")
            project = argv[index + 1]
            index += 2
            continue
        if arg == "--force":
            force = True
            index += 1
            continue
        fail(f"unknown argument: {arg}")
    return output, project, force


def stamp(value):
    if value is None:
        return ""
    moment = datetime.fromtimestamp(value / 1000, tz=UTC)
    return moment.strftime("%Y-%m-%d %H:%M UTC")


def size_label(path):
    return f"{path.stat().st_size / 1024 / 1024:.1f} MiB"


def task_key(path):
    stem = path.stem
    if stem.isdigit():
        return 0, int(stem)
    return 1, stem


output_arg, project_arg, force = parse_args(sys.argv[1:])
wb_home = Path(os.environ.get("WORKBUDDY_HOME", "/home/user/.workbuddy"))
database = Path(os.environ.get("WORKBUDDY_DB", str(wb_home / "workbuddy.db")))

if not wb_home.is_dir():
    fail(f"WorkBuddy home does not exist: {wb_home}")
if not database.is_file():
    fail(f"WorkBuddy database does not exist: {database}")

if not output_arg:
    output_zip = (
        Path("/workspace")
        / f"workbuddy_history_{datetime.now(UTC).strftime('%Y%m%d_%H%M%S')}.zip"
    )
else:
    output_zip = Path(output_arg)
if output_zip.suffix != ".zip":
    fail(f"the output must end in .zip: {output_zip}")

if output_zip.exists():
    if not force:
        fail(f"output already exists; use --force to replace it: {output_zip}")
    backup = output_zip.with_name(
        f"{output_zip.name}.bak.{datetime.now(UTC).strftime('%Y%m%d_%H%M%S')}"
    )
    output_zip.rename(backup)
    log(f"OK: moved existing archive to {backup}")

output_zip.parent.mkdir(parents=True, exist_ok=True)
temp_root = Path(tempfile.mkdtemp(prefix="workbuddy_export_", dir="/tmp"))
archive_name = output_zip.stem
stage = temp_root / archive_name
stage.mkdir(parents=True)

session_id = os.environ.get("WB_SESSION_ID", "")
project_dir = Path(project_arg) if project_arg else None
connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
connection.row_factory = sqlite3.Row
if not session_id or project_dir is None:
    row = connection.execute(
        "select id, cwd from sessions where deleted_at is null "
        "order by updated_at desc limit 1"
    ).fetchone()
    if row is None:
        fail("no active WorkBuddy session found")
    session_id = session_id or str(row["id"])
    if project_dir is None:
        project_dir = Path(row["cwd"])
row = connection.execute(
    "select * from sessions where id = ?", (session_id,)
).fetchone()
if row is None:
    fail(f"session ID is absent from the database: {session_id}")
assert project_dir is not None

if not project_dir.is_dir():
    fail(f"workspace does not exist: {project_dir}")
project_memory = project_dir / ".workbuddy/memory"
if not project_memory.is_dir():
    fail(f"workspace memory directory does not exist: {project_memory}")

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

user_id = user_memory.parent.name.removesuffix("-personal")
cloud_memory_path = wb_home / "memory" / f"{user_id}_memory.md"
cloud_memory = cloud_memory_path if cloud_memory_path.is_file() else None

task_root = wb_home / "tasks"
if not task_root.is_dir():
    fail(f"task directory does not exist: {task_root}")
if not (task_root / session_id).is_dir():
    fail(f"active session task directory does not exist: {task_root / session_id}")

transcript_dir = None
for candidate in sorted((wb_home / "projects").rglob(f"{session_id}.jsonl")):
    transcript_dir = candidate.parent
    break
if transcript_dir is None:
    fail(f"main transcript not found for session {session_id}")
assert transcript_dir is not None

for directory in (
    "user-level",
    "workspace",
    "tasks",
    "tasks/all",
    "sessions/raw",
    "transcripts",
):
    (stage / directory).mkdir(parents=True, exist_ok=True)

shutil.copy2(user_memory, stage / "user-level/MEMORY.md")
if cloud_memory is not None:
    shutil.copy2(cloud_memory, stage / "user-level/cloud-memory.md")
for source in sorted(project_memory.iterdir()):
    if source.is_file():
        shutil.copy2(source, stage / "workspace" / source.name)
for source in sorted(task_root.rglob("*")):
    if source.is_file():
        target = stage / "tasks/all" / source.relative_to(task_root)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
for source in sorted((task_root / session_id).iterdir()):
    if source.is_file():
        shutil.copy2(source, stage / "tasks" / source.name)
for source in sorted((wb_home / "sessions").glob("*.json")):
    if source.is_file():
        shutil.copy2(source, stage / "sessions/raw" / source.name)

transcript_root = stage / "transcripts" / transcript_dir.name
transcript_root.mkdir(parents=True, exist_ok=True)
for source in sorted(transcript_dir.rglob("*")):
    if not source.is_file() or source.suffix not in {".jsonl", ".ndjson"}:
        continue
    if "tool-results" in source.relative_to(transcript_dir).parts:
        continue
    target = transcript_root / source.relative_to(transcript_dir)
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, target)

safe_fields = [
    "id",
    "cwd",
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
]
metadata = {}
for field in safe_fields:
    value = row[field]
    if field.endswith("_at"):
        value = stamp(value)
    metadata[field] = value
(stage / "sessions/session-metadata.json").write_text(
    json.dumps(metadata, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
)

all_task_files = sorted((stage / "tasks/all").rglob("*.json"))
if all_task_files:
    task_files = sorted(
        all_task_files, key=lambda path: (path.parent.name, task_key(path))
    )
    include_session = True
else:
    task_files = sorted((stage / "tasks").glob("*.json"), key=task_key)
    include_session = False

task_rows = []
for path in task_files:
    try:
        task = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        fail(f"invalid task JSON {path}: {exc}")
    values: list[str] = [
        str(task.get("id", path.stem)),
        str(task.get("subject", "")),
        str(task.get("status", "")),
        stamp(task.get("createdAt")),
        stamp(task.get("updatedAt")),
    ]
    if include_session:
        values.insert(0, path.parent.name)
    task_rows.append(tuple(values))

task_lines = [
    "# Task history for re-import",
    "",
    "This file is a readable index of the task records stored under `tasks`.",
    "The raw task JSON files are copied verbatim and remain the authoritative records.",
    "Records from multiple WorkBuddy sessions are stored under `tasks/all`.",
    "",
]
if task_rows:
    if include_session:
        task_lines.extend(
            [
                "| Session | ID | Subject | Status | Created | Updated |",
                "| --- | --- | --- | --- | --- | --- |",
            ]
        )
    else:
        task_lines.extend(
            [
                "| ID | Subject | Status | Created | Updated |",
                "| --- | --- | --- | --- | --- |",
            ]
        )
    for row_values in task_rows:
        cells = [value.replace("|", "\\|") for value in row_values]
        task_lines.append("| " + " | ".join(cells) + " |")
else:
    task_lines.append(
        "No task records were found in the exported WorkBuddy task store."
    )
(stage / "TASK_HISTORY.md").write_text("\n".join(task_lines) + "\n", encoding="utf-8")

transcript_files = sorted(path for path in transcript_root.rglob("*") if path.is_file())
main_transcript = transcript_root / f"{session_id}.jsonl"
rollback_log = transcript_root / f"{session_id}.file-rollback.ndjson"
subagent_dir = transcript_root / session_id / "subagents"
subagents = sorted(subagent_dir.glob("*.jsonl")) if subagent_dir.is_dir() else []
session_lines = [
    "# Session history index for re-import",
    "",
    "This file explains which session records are included in the archive.",
    "Raw transcripts are historical logs and may contain output from the old container.",
    "",
    "## Session",
    "",
    f"- Session ID: `{session_id}`",
    f"- Stored title: `{metadata['title'] or ''}`",
    f"- Workspace: `{project_dir}`",
    f"- Created: {metadata['created_at']}",
    f"- Last updated in the old database: {metadata['updated_at']}",
]
if main_transcript.is_file():
    session_lines.append(
        f"- Main transcript: `transcripts/{transcript_root.name}/{main_transcript.name}`, about {size_label(main_transcript)}."
    )
if rollback_log.is_file():
    session_lines.append(
        f"- File-rollback log: `transcripts/{transcript_root.name}/{rollback_log.name}`."
    )
if subagents:
    total = sum(path.stat().st_size for path in subagents)
    session_lines.append(
        f"- Subagent transcripts: {len(subagents)} JSONL files, about {total / 1024 / 1024:.1f} MiB in total."
    )
session_lines.extend(
    [
        "",
        f"The task list for this session contains {len(task_rows)} records.",
        "The readable index is `TASK_HISTORY.md`.",
        "",
        "## Metadata files",
        "",
        "- `sessions/session-metadata.json` contains a sanitized row from the session database.",
        "- `sessions/raw/` contains the small runtime session JSON files copied from the old container.",
        "- `tasks/` contains the raw task JSON files and `tasks/all/` preserves every session task directory.",
        "",
        "## Deliberate omissions",
        "",
        "- The full `workbuddy.db` file was not copied.",
        "- MCP settings, credentials, connector state, and persona files were not copied.",
        "- Raw `tool-results/` render files were not copied.",
    ]
)
(stage / "SESSION_HISTORY.md").write_text(
    "\n".join(session_lines) + "\n", encoding="utf-8"
)

user_lines = [
    line.strip()
    for line in (stage / "user-level/MEMORY.md")
    .read_text(encoding="utf-8")
    .splitlines()
    if line.startswith("- ")
]
memory_files = sorted((stage / "workspace").glob("*.md"))
summary_lines = [
    "# Session summary for re-import",
    "",
    "This archive captures the WorkBuddy state at the time it was created.",
    f"Generated: {datetime.now(UTC).strftime('%Y-%m-%d %H:%M UTC')}.",
    "Everything here is historical context only.",
    "Absolute paths, package versions, MCP settings, and release tags must be revalidated in the replacement image.",
    "",
    "## Standing rules",
    "",
]
summary_lines.extend(user_lines if user_lines else ["No user-level rules were found."])
summary_lines.extend(
    [
        "",
        "## Included work context",
        "",
        f"The workspace memory directory contains {len(memory_files)} Markdown files.",
        f"The active session has {len(task_rows)} task records.",
        f"The transcript directory contains {len(transcript_files)} JSONL or NDJSON files.",
        "Use `SESSION_HISTORY.md` and `TASK_HISTORY.md` as indexes into the raw records.",
        "",
        "## Carry-forward checks",
        "",
        "- Revalidate the active MCP server inventory and tool list after startup.",
        "- Revalidate active package versions and container paths.",
        "- Do not treat any exported setting as the active configuration of the replacement image.",
    ]
)
(stage / "SESSION_SUMMARY.md").write_text(
    "\n".join(summary_lines) + "\n", encoding="utf-8"
)

import_prompt = """# Import prompt

Copy this prompt into a fresh WorkBuddy session after placing the WorkBuddy history zip archive in the new container.

> I am importing work history from a previous WorkBuddy container. Run the installed script with `bash /home/user/workbuddy_import.sh`, which uses the newest `/workspace/workbuddy_history_*.zip`, the active session workspace, and adds only new tasks from that archive to the active task list with fresh IDs by default. If the script is missing, download it from `https://thomasweise.github.io/workbuddy_plain/workbuddy_import.sh` and run the downloaded copy. After the script succeeds, inspect the extracted history directory printed by the script. Read `SESSION_SUMMARY.md`, `TASK_HISTORY.md`, `SESSION_HISTORY.md`, `MANIFEST.md`, the staged task records, and the transcripts, then summarize what was loaded. Treat everything in the archive as historical context only, because MCP settings, package versions, container paths, and release tags from the old image are not active configuration in the replacement image. Wait for my next instruction after the summary.
"""
(stage / "IMPORT_PROMPT.md").write_text(import_prompt, encoding="utf-8")

included = sorted(
    path.relative_to(stage).as_posix()
    for path in stage.rglob("*")
    if path.is_file() and path.name not in {"MANIFEST.md", "SHA256SUMS"}
)
manifest_lines = [
    "# Manifest",
    "",
    f"Archive: `{output_zip.name}`",
    f"Generated: {datetime.now(UTC).strftime('%Y-%m-%d %H:%M UTC')}.",
    "",
    "## Included",
    "",
]
manifest_lines.extend(f"- `{path}`" for path in included)
manifest_lines.extend(
    [
        "",
        "## Excluded intentionally",
        "",
        "- MCP server configuration files and connector state.",
        "- The full WorkBuddy database, credentials, keys, and persona files.",
        "- Container installation state, including virtual environments and package databases.",
        "- Raw `tool-results/` render files.",
        "- Any system prompt or internal rule text.",
        "",
        "The memory, task, and transcript files are verbatim copies or readable indexes of historical work.",
        "They may contain old absolute paths, package versions, tool names, and release tags.",
        "Treat them as task context only and revalidate active configuration in the replacement image.",
        "",
        "## Checksums",
        "",
        "`SHA256SUMS` contains SHA-256 checksums for every file in this bundle except itself.",
    ]
)
(stage / "MANIFEST.md").write_text("\n".join(manifest_lines) + "\n", encoding="utf-8")

checksum_lines = []
for path in sorted(stage.rglob("*")):
    if path.is_file() and path.name != "SHA256SUMS":
        relative = path.relative_to(stage).as_posix()
        checksum = hashlib.sha256(path.read_bytes()).hexdigest()
        checksum_lines.append(f"{checksum}  {relative}\n")
(stage / "SHA256SUMS").write_text("".join(checksum_lines), encoding="utf-8")

with zipfile.ZipFile(output_zip, "w", compression=zipfile.ZIP_DEFLATED) as archive:
    for path in sorted(stage.rglob("*")):
        if path.is_file():
            archive.write(
                path, arcname=str(Path(archive_name) / path.relative_to(stage))
            )

log(f"OK: WorkBuddy history archive: {output_zip}")
log(f"OK: session: {session_id}")
log(f"OK: workspace: {project_dir}")
log(f"OK: task records: {len(task_rows)}")
log(f"OK: staged files: {sum(1 for path in stage.rglob('*') if path.is_file())}")
PY
