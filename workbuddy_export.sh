#!/usr/bin/env bash
# Create a deterministic portable WorkBuddy history zip archive.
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
import re
import shutil
import sqlite3
import sys
import tempfile
import zipfile
from datetime import datetime
from pathlib import Path

FIXED_ZIP_TIME = (1980, 1, 1, 0, 0, 0)
SAFE_FIELDS = [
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


def log(message):
    now = datetime.now().astimezone().strftime("%Y-%m-%d %H:%M:%S")
    print(f"{now} {message}")


def warn(message):
    log(f"WARN: {message}")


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
    if value is None or value == "":
        return ""
    if isinstance(value, (int, float)):
        return (
            datetime.fromtimestamp(value / 1000).astimezone().strftime("%Y-%m-%d %H:%M")
        )
    return str(value)


def size_label(path):
    return f"{path.stat().st_size / 1024 / 1024:.1f} MiB"


def task_key(path):
    stem = path.stem
    if stem.isdigit():
        return 0, int(stem)
    return 1, stem


def unique_name(name, used):
    candidate = name
    number = 2
    while candidate in used:
        path = Path(name)
        candidate = f"{path.stem}_{number}{path.suffix}"
        number += 1
    used.add(candidate)
    return candidate


def workspace_label(path):
    label = re.sub(r"[^A-Za-z0-9._-]+", "_", path.name).strip("._-")
    return label or "workspace"


def safe_file_name(name):
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "_", str(name)).strip("._-")
    return cleaned or "unknown"


def column(row, name, default=None):
    if row is None:
        return default
    if isinstance(row, dict):
        return row.get(name, default)
    keys = row.keys()
    return row[name] if name in keys else default


def safe_metadata(row):
    result = {}
    for field in SAFE_FIELDS:
        value = column(row, field, "")
        result[field] = stamp(value) if field.endswith("_at") else value
    return result


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(data, indent=2, ensure_ascii=False, sort_keys=True) + "\n",
        encoding="utf-8",
    )


def copy_json(source, target):
    try:
        data = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        warn(f"skipped invalid JSON file {source}: {exc}")
        return None
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, target)
    return data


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
        / f"workbuddy_history_{datetime.now().astimezone().strftime('%Y%m%d_%H%M%S')}.zip"
    )
else:
    output_zip = Path(output_arg)
if output_zip.suffix != ".zip":
    fail(f"the output must end in .zip: {output_zip}")

if output_zip.exists():
    if not force:
        fail(f"output already exists; use --force to replace it: {output_zip}")
    backup = output_zip.with_name(
        f"{output_zip.name}.bak.{datetime.now().astimezone().strftime('%Y%m%d_%H%M%S')}"
    )
    output_zip.rename(backup)
    log(f"OK: moved existing archive to {backup}")

output_zip.parent.mkdir(parents=True, exist_ok=True)
temp_root = Path(tempfile.mkdtemp(prefix="workbuddy_export_", dir="/tmp"))
archive_name = output_zip.stem
stage = temp_root / archive_name
stage.mkdir(parents=True)

connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
connection.row_factory = sqlite3.Row
try:
    raw_rows = connection.execute("select * from sessions").fetchall()
except sqlite3.Error as exc:
    warn(f"could not read the sessions table: {exc}")
    raw_rows = []

all_metadata = [safe_metadata(row) for row in raw_rows]
all_metadata.sort(
    key=lambda item: (item.get("updated_at") or "", str(item.get("id") or ""))
)

requested_session = os.environ.get("WB_SESSION_ID", "")
active_row = None
if requested_session:
    for row in raw_rows:
        if str(column(row, "id", "")) == requested_session:
            active_row = row
            break
    if active_row is None:
        warn(f"requested session ID is absent from the database: {requested_session}")
if active_row is None:
    live_rows = [row for row in raw_rows if not column(row, "deleted_at", None)]
    candidates = live_rows or raw_rows
    candidates.sort(
        key=lambda row: (
            column(row, "updated_at", 0)
            if isinstance(column(row, "updated_at", 0), (int, float))
            else 0
        ),
        reverse=True,
    )
    active_row = candidates[0] if candidates else None

metadata = safe_metadata(active_row) if active_row is not None else {}
metadata["id"] = str(metadata.get("id") or requested_session or "unknown-session")
session_id = metadata["id"]
if not all_metadata:
    all_metadata = [dict(metadata)]
log(f"OK: sessions discovered: {len(all_metadata)}")

project_dir = None
if project_arg:
    project_dir = Path(project_arg).expanduser()
else:
    cwd_text = str(metadata.get("cwd") or "")
    if cwd_text:
        project_dir = Path(cwd_text).expanduser()
if project_dir is None or not project_dir.is_dir():
    for candidate_meta in sorted(
        all_metadata,
        key=lambda item: (item.get("updated_at") or "", str(item.get("id") or "")),
        reverse=True,
    ):
        candidate_text = str(candidate_meta.get("cwd") or "")
        if candidate_text and Path(candidate_text).expanduser().is_dir():
            project_dir = Path(candidate_text).expanduser()
            warn(
                f"active workspace was not usable; using session workspace {project_dir}"
            )
            break
if project_dir is None or not project_dir.is_dir():
    project_dir = Path("/workspace") if Path("/workspace").is_dir() else Path.cwd()
    warn(f"no recorded workspace was usable; using fallback workspace {project_dir}")

memory_sources: list[tuple[Path, str]] = []
used_memory_names: set[str] = set()
seen_workspaces: set[Path] = set()


def collect_workspace_memory(cwd, prefix=None):
    resolved = cwd.resolve()
    if resolved in seen_workspaces:
        return 0
    seen_workspaces.add(resolved)
    memory_dir = cwd / ".workbuddy/memory"
    if not memory_dir.is_dir():
        return 0
    count = 0
    for source in sorted(memory_dir.glob("*.md")):
        if source.is_file():
            base = source.name if prefix is None else f"{prefix}__{source.name}"
            name = unique_name(base, used_memory_names)
            memory_sources.append((source, name))
            count += 1
    return count


active_memory_count = collect_workspace_memory(project_dir)
if active_memory_count:
    log(f"OK: active workspace memory: {active_memory_count} file(s)")
else:
    warn(f"active workspace has no memory files: {project_dir / '.workbuddy/memory'}")

extra_memory_count = 0
extra_workspace_count = 0
for candidate_meta in all_metadata:
    candidate_text = str(candidate_meta.get("cwd") or "")
    if not candidate_text:
        continue
    candidate_dir = Path(candidate_text).expanduser()
    if not candidate_dir.is_absolute() or not candidate_dir.is_dir():
        continue
    if candidate_dir.resolve() in seen_workspaces:
        continue
    label = workspace_label(candidate_dir)
    count = collect_workspace_memory(candidate_dir, label)
    if count:
        extra_memory_count += count
        extra_workspace_count += 1
if extra_memory_count:
    log(
        f"OK: included {extra_memory_count} memory file(s) from "
        f"{extra_workspace_count} other session workspace(s)"
    )
elif not memory_sources:
    warn("no workspace memory files were found; continuing without them")

user_memory_source = None
user_override = os.environ.get("WB_USER_MEMORY", "")
if user_override:
    candidate = Path(user_override).expanduser()
    if candidate.is_file():
        user_memory_source = candidate
    else:
        warn(f"user memory override is not a file: {candidate}")
else:
    candidates = sorted(wb_home.glob("user-*-personal/MEMORY.md"))
    if candidates:
        user_memory_source = candidates[0]
        if len(candidates) > 1:
            warn(
                f"found {len(candidates)} user memory files; using {user_memory_source}"
            )

user_id = ""
cloud_memory = None
if user_memory_source is not None:
    user_id = user_memory_source.parent.name.removesuffix("-personal")
    cloud_candidate = wb_home / "memory" / f"{user_id}_memory.md"
    cloud_memory = cloud_candidate if cloud_candidate.is_file() else None
else:
    warn("no user memory file was found; creating an empty user memory entry")

for directory in (
    "user-level",
    "workspace",
    "tasks",
    "tasks/all",
    "sessions/all",
    "sessions/raw",
    "transcripts/all",
):
    (stage / directory).mkdir(parents=True, exist_ok=True)

if user_memory_source is not None:
    shutil.copy2(user_memory_source, stage / "user-level/MEMORY.md")
else:
    (stage / "user-level/MEMORY.md").write_text("", encoding="utf-8")
if cloud_memory is not None:
    shutil.copy2(cloud_memory, stage / "user-level/cloud-memory.md")

for source, name in memory_sources:
    shutil.copy2(source, stage / "workspace" / name)
workspace_memory_index = stage / "workspace/MEMORY.md"
if not workspace_memory_index.is_file():
    combined = []
    for source, _ in memory_sources:
        text = source.read_text(encoding="utf-8").strip()
        if text:
            combined.append(text)
    workspace_memory_index.write_text(
        ("\n\n".join(combined) + "\n") if combined else "", encoding="utf-8"
    )
    log(f"OK: created workspace/MEMORY.md from {len(memory_sources)} memory file(s)")

task_root = wb_home / "tasks"
task_rows = []
if task_root.is_dir():
    task_sources = sorted(task_root.rglob("*.json"))
    for source in task_sources:
        relative = source.relative_to(task_root)
        target = stage / "tasks/all" / relative
        task = copy_json(source, target)
        if task is None:
            continue
        session_label = relative.parent.name if relative.parent != Path(".") else ""
        values = [
            session_label,
            str(task.get("id", source.stem)),
            str(task.get("subject", "")),
            str(task.get("status", "")),
            stamp(task.get("createdAt")),
            stamp(task.get("updatedAt")),
        ]
        task_rows.append(tuple(values))
    active_task_dir = task_root / session_id
    if active_task_dir.is_dir():
        for source in sorted(active_task_dir.glob("*.json")):
            copy_json(source, stage / "tasks" / source.name)
    else:
        warn(f"active session task directory does not exist: {active_task_dir}")
    log(f"OK: task records: {len(task_rows)}")
else:
    warn(f"task directory does not exist: {task_root}; continuing without tasks")

for session_meta in all_metadata:
    identifier = safe_file_name(session_meta.get("id") or "unknown")
    write_json(stage / "sessions/all" / f"{identifier}.json", session_meta)
write_json(stage / "sessions/session-metadata.json", metadata)

raw_session_root = wb_home / "sessions"
if raw_session_root.is_dir():
    for source in sorted(raw_session_root.glob("*.json")):
        copy_json(source, stage / "sessions/raw" / source.name)
else:
    warn(f"raw session directory does not exist: {raw_session_root}")

projects_root = wb_home / "projects"
if projects_root.is_dir():
    for source in sorted(projects_root.rglob("*")):
        if not source.is_file() or source.suffix not in {".jsonl", ".ndjson"}:
            continue
        if "tool-results" in source.relative_to(projects_root).parts:
            continue
        target = stage / "transcripts/all" / source.relative_to(projects_root)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
else:
    warn(f"transcript directory does not exist: {projects_root}")

main_candidates = sorted(
    path
    for path in (stage / "transcripts").rglob(f"{session_id}.jsonl")
    if path.is_file()
)
if main_candidates:
    main_transcript = main_candidates[0]
    if main_transcript.stat().st_size == 0:
        main_transcript.write_text(
            json.dumps(
                {
                    "type": "workbuddy_export_placeholder",
                    "session": session_id,
                    "note": "The source transcript was empty.",
                },
                ensure_ascii=False,
            )
            + "\n",
            encoding="utf-8",
        )
        warn(f"replaced empty main transcript: {main_transcript}")
else:
    main_transcript = (
        stage / "transcripts/all" / workspace_label(project_dir) / f"{session_id}.jsonl"
    )
    main_transcript.parent.mkdir(parents=True, exist_ok=True)
    main_transcript.write_text(
        json.dumps(
            {
                "type": "workbuddy_export_placeholder",
                "session": session_id,
                "note": "No source transcript was found.",
            },
            ensure_ascii=False,
        )
        + "\n",
        encoding="utf-8",
    )
    warn(f"created placeholder main transcript: {main_transcript}")

transcript_files = [
    path for path in sorted((stage / "transcripts").rglob("*")) if path.is_file()
]
log(f"OK: transcripts: {len(transcript_files)}")

task_rows.sort(
    key=lambda values: (
        values[0],
        int(values[1]) if values[1].isdigit() else values[1],
    )
)
task_lines = [
    "# Task history for re-import",
    "",
    "This file is a readable index of the task records stored under `tasks`.",
    "The raw task JSON files are copied verbatim and remain the authoritative records.",
    "Records from multiple WorkBuddy sessions are stored under `tasks/all`.",
    "",
    "| Session | ID | Subject | Status | Created | Updated |",
    "| --- | --- | --- | --- | --- | --- |",
]
for row_values in task_rows:
    cells = [value.replace("|", "\\|") for value in row_values]
    task_lines.append("| " + " | ".join(cells) + " |")
if not task_rows:
    task_lines.append(
        "No task records were found in the exported WorkBuddy task store."
    )
(stage / "TASK_HISTORY.md").write_text("\n".join(task_lines) + "\n", encoding="utf-8")

session_lines = [
    "# Session history index for re-import",
    "",
    "This file explains which session records are included in the archive.",
    "Raw transcripts are historical logs and may contain output from the old container.",
    "",
    "## Active session",
    "",
    f"- Session ID: `{session_id}`",
    f"- Stored title: `{metadata.get('title') or ''}`",
    f"- Workspace: `{project_dir}`",
    f"- Created: {metadata.get('created_at') or ''}",
    f"- Last updated in the old database: {metadata.get('updated_at') or ''}",
    f"- Main transcript: `{main_transcript.relative_to(stage).as_posix()}`, about {size_label(main_transcript)}.",
    "",
    "## All discovered sessions",
    "",
]
for session_meta in all_metadata:
    session_lines.append(
        f"- `{session_meta.get('id') or ''}` | `{session_meta.get('title') or ''}` | "
        f"`{session_meta.get('cwd') or ''}` | `{session_meta.get('status') or ''}` | "
        f"{session_meta.get('updated_at') or ''}"
    )
session_lines.extend(
    [
        "",
        f"The task list contains {len(task_rows)} records.",
        f"The transcript directory contains {len(transcript_files)} JSONL or NDJSON files.",
        "The readable indexes are `TASK_HISTORY.md` and this file.",
        "",
        "## Metadata files",
        "",
        "- `sessions/session-metadata.json` contains the sanitized active session row.",
        "- `sessions/all/` contains sanitized rows for every discovered session.",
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
        f"Discovered sessions: {len(all_metadata)}.",
        f"The workspace memory directory contains {len(memory_files)} Markdown files.",
    ]
)
if extra_memory_count:
    summary_lines.append(
        "Memory from other session workspaces is included with workspace-prefixed names."
    )
summary_lines.extend(
    [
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
    "Creation order, file ordering, and zip timestamps are deterministic.",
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
        relative_name = path.relative_to(stage).as_posix()
        checksum = hashlib.sha256(path.read_bytes()).hexdigest()
        checksum_lines.append(f"{checksum}  {relative_name}\n")
(stage / "SHA256SUMS").write_text("".join(checksum_lines), encoding="utf-8")

with zipfile.ZipFile(output_zip, "w", compression=zipfile.ZIP_DEFLATED) as archive:
    for path in sorted(stage.rglob("*")):
        if not path.is_file():
            continue
        arcname = str(Path(archive_name) / path.relative_to(stage))
        info = zipfile.ZipInfo(arcname, date_time=FIXED_ZIP_TIME)
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = (path.stat().st_mode & 0xFFFF) << 16
        archive.writestr(info, path.read_bytes())

log(f"OK: WorkBuddy history archive: {output_zip}")
log(f"OK: session: {session_id}")
log(f"OK: workspace: {project_dir}")
log(f"OK: sessions discovered: {len(all_metadata)}")
log(f"OK: task records: {len(task_rows)}")
log(f"OK: staged files: {sum(1 for path in stage.rglob('*') if path.is_file())}")
PY
