#!/usr/bin/env bash
# Create one portable WorkBuddy history archive in /workspace.
# The archive holds memory, task records, sanitized session metadata and transcripts.
# Session metadata includes numeric timestamps so the recent list can be restored.
# It excludes MCP settings, credentials, persona files and the full database.
# Each run writes one unique timestamped workbuddy_history_*.zip archive there.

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
"""Create one portable WorkBuddy history archive."""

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
# pylint: disable=too-many-positional-arguments
# pylint: disable=duplicate-code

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
    "conversation_origin",
    "visibility",
    "is_playground",
    "is_background_automation",
    "project_id",
    "group_id",
    "group_title",
    "unread",
]
TIME_SOURCE_FIELDS = ("created_at", "updated_at", "last_activity_at")
ARCHIVE_ROOT = "workbuddy_history"
ARCHIVE_PREFIX = "workbuddy_history_"


def log(message: str) -> None:
    """Print a timestamped status line."""
    now = datetime.now().astimezone().strftime("%Y-%m-%d %H:%M:%S")
    print(f"{now} {message}")


def warn(message: str) -> None:
    """Print a timestamped warning and keep going when data is optional."""
    log(f"WARN: {message}")


def fail(message: str) -> NoReturn:
    """Print an error and stop immediately."""
    log(f"ERROR: {message}")
    raise SystemExit(1)


def default_archive(folder: Path) -> Path:
    """Return a fresh timestamped archive path in the working folder."""
    name_stamp = datetime.now().astimezone().strftime("%Y%m%d_%H%M%S_%f")
    candidate = folder / f"{ARCHIVE_PREFIX}{name_stamp}.zip"
    if candidate.exists():
        fail(f"generated archive name already exists: {candidate}")
    return candidate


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
    """Return /workspace as the folder used for archives."""
    path = Path("/workspace")
    if not path.is_dir():
        fail(f"archive folder does not exist: {path}")
    return path


def stamp(value: Any) -> str:
    """Render a millisecond epoch or a string as a readable timestamp."""
    if value is None or value == "":
        return ""
    if isinstance(value, (int, float)):
        return (
            datetime.fromtimestamp(value / 1000)
            .astimezone()
            .strftime("%Y-%m-%d %H:%M")
        )
    return str(value)


def epoch_ms(value: Any) -> int | None:
    """Return a positive integer epoch value when present."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if value <= 0:
        return None
    return int(value)


def size_label(path: Path) -> str:
    """Return a MiB size label for a file."""
    return f"{path.stat().st_size / 1024 / 1024:.1f} MiB"


def unique_name(name: str, used: set[str]) -> str:
    """Return a name that is unique within a set."""
    candidate = name
    number = 2
    while candidate in used:
        stem = Path(name).stem
        suffix = Path(name).suffix
        candidate = f"{stem}_{number}{suffix}"
        number += 1
    used.add(candidate)
    return candidate


def workspace_label(path: Path) -> str:
    """Return a filesystem safe label for a workspace path."""
    label = re.sub(r"[^A-Za-z0-9._-]+", "_", path.name).strip("._-")
    return label or "workspace"


def safe_file_name(name: Any) -> str:
    """Return a filesystem safe version of a name."""
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "_", str(name)).strip("._-")
    return cleaned or "unknown"


def column(row: Any, name: str, default: Any = None) -> Any:
    """Read a field from a sqlite row or dict."""
    if row is None:
        return default
    if isinstance(row, dict):
        return row.get(name, default)
    keys = row.keys()
    return row[name] if name in keys else default


def safe_metadata(row: Any) -> dict[str, Any]:
    """Copy only the allow-listed session fields."""
    result: dict[str, Any] = {}
    for field in SAFE_FIELDS:
        value = column(row, field, "")
        result[field] = stamp(value) if field.endswith("_at") else value
    for field in TIME_SOURCE_FIELDS:
        result[f"{field}_ms"] = epoch_ms(column(row, field))
    return result


def write_json(path: Path, data: Any) -> None:
    """Write deterministic JSON to a path."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(data, indent=2, ensure_ascii=False, sort_keys=True) + "\n",
        encoding="utf-8",
    )


def copy_json(source: Path, target: Path) -> dict[str, Any]:
    """Copy a JSON file and return its parsed content."""
    try:
        data = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        fail(f"invalid JSON file {source}: {exc}")
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, target)
    if not isinstance(data, dict):
        fail(f"JSON file is not an object: {source}")
    return data


def resolve_user_memory(wb_home: Path) -> Path:
    """Find the user memory file without requiring manual environment setup."""
    legacy = sorted(wb_home.glob("user-*-personal/MEMORY.md"))
    cloud = sorted((wb_home / "memory").glob("*_memory.md"))
    if legacy:
        if len(legacy) > 1:
            warn(f"found {len(legacy)} user memory files; using {legacy[0]}")
        return legacy[0]
    if cloud:
        if len(cloud) > 1:
            warn(f"found {len(cloud)} cloud memory files; using {cloud[0]}")
        return cloud[0]
    fallback = wb_home / "memory" / "user_memory.md"
    fallback.parent.mkdir(parents=True, exist_ok=True)
    fallback.write_text("", encoding="utf-8")
    warn(f"no user memory file was found; created {fallback}")
    return fallback


def collect_workspace_memory(
    cwd: Path,
    prefix: str | None,
    seen: set[Path],
    used: set[str],
    sources: list[tuple[Path, str]],
) -> int:
    """Collect memory files from one workspace into the sources list."""
    resolved = cwd.resolve()
    if resolved in seen:
        return 0
    seen.add(resolved)
    memory_dir = cwd / ".workbuddy" / "memory"
    if not memory_dir.is_dir():
        return 0
    count = 0
    for source in sorted(memory_dir.glob("*.md")):
        if source.is_file():
            base = (
                source.name if prefix is None else f"{prefix}__{source.name}"
            )
            sources.append((source, unique_name(base, used)))
            count += 1
    return count


def load_sessions(database: Path) -> tuple[list[Any], list[dict[str, Any]]]:
    """Load session rows and sanitized metadata from the database."""
    connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
    connection.row_factory = sqlite3.Row
    try:
        rows = connection.execute("select * from sessions").fetchall()
    except sqlite3.Error as exc:
        fail(f"could not read the sessions table: {exc}")
    finally:
        connection.close()
    metadata = [safe_metadata(row) for row in rows]
    metadata.sort(
        key=lambda item: (
            item.get("updated_at_ms") or 0,
            str(item.get("id") or ""),
        ),
    )
    return rows, metadata


def pick_active_row(rows: list[Any]) -> Any:
    """Select the most recently updated live session row."""
    live = [row for row in rows if not column(row, "deleted_at", None)]
    candidates = live or rows
    candidates.sort(
        key=lambda row: (
            epoch_ms(column(row, "updated_at")) or 0,
        ),
        reverse=True,
    )
    return candidates[0] if candidates else None


def pick_project(
    metadata: dict[str, Any],
    all_metadata: list[dict[str, Any]],
) -> Path:
    """Resolve the workspace that supplies memory and transcripts."""
    cwd_text = str(metadata.get("cwd") or "")
    if cwd_text:
        candidate = Path(cwd_text).expanduser()
        if candidate.is_dir():
            return candidate
    for item in sorted(
        all_metadata,
        key=lambda entry: (
            entry.get("updated_at_ms") or 0,
            str(entry.get("id") or ""),
        ),
        reverse=True,
    ):
        text = str(item.get("cwd") or "")
        if text and Path(text).expanduser().is_dir():
            warn(
                (
                    f"active workspace was not usable; "
                    f"using session workspace {text}"
                ),
            )
            return Path(text).expanduser()
    fail("no usable workspace was found in the WorkBuddy database")


def collect_memory(
    project: Path,
    all_metadata: list[dict[str, Any]],
) -> list[tuple[Path, str]]:
    """Collect memory from the active workspace and other sessions."""
    sources: list[tuple[Path, str]] = []
    used: set[str] = set()
    seen: set[Path] = set()
    count = collect_workspace_memory(project, None, seen, used, sources)
    if count:
        log(f"OK: active workspace memory: {count} file(s)")
    else:
        warn(
            (
                f"active workspace has no memory files: "
                f"{project / '.workbuddy/memory'}"
            ),
        )
    extra = 0
    extra_workspaces = 0
    for item in all_metadata:
        text = str(item.get("cwd") or "")
        if not text:
            continue
        candidate = Path(text).expanduser()
        if not candidate.is_absolute() or not candidate.is_dir():
            continue
        found = collect_workspace_memory(
            candidate,
            workspace_label(candidate),
            seen,
            used,
            sources,
        )
        if found:
            extra += found
            extra_workspaces += 1
    if extra:
        log(
            (
                f"OK: included {extra} memory file(s) from "
                f"{extra_workspaces} other workspace(s)"
            ),
        )
    elif not sources:
        warn("no workspace memory files were found; continuing without them")
    return sources


def copy_tasks(
    wb_home: Path,
    stage: Path,
    session_id: str,
) -> list[tuple[str, ...]]:
    """Copy task records into the staging tree and build index rows."""
    task_root = wb_home / "tasks"
    if not task_root.is_dir():
        warn(
            (
                f"task directory does not exist: {task_root}; "
                "continuing without tasks"
            ),
        )
        return []
    rows: list[tuple[str, ...]] = []
    for source in sorted(task_root.rglob("*.json")):
        relative = source.relative_to(task_root)
        target = stage / "tasks" / "all" / relative
        task = copy_json(source, target)
        label = relative.parent.name if relative.parent != Path(".") else ""
        rows.append(
            (
                label,
                str(task.get("id", source.stem)),
                str(task.get("subject", "")),
                str(task.get("status", "")),
                stamp(task.get("createdAt")),
                stamp(task.get("updatedAt")),
            ),
        )
    active = task_root / session_id
    if active.is_dir():
        for source in sorted(active.glob("*.json")):
            copy_json(source, stage / "tasks" / source.name)
    else:
        warn(f"active session task directory does not exist: {active}")
    log(f"OK: task records: {len(rows)}")
    return rows


def copy_transcripts(
    wb_home: Path,
    stage: Path,
    session_id: str,
) -> list[Path]:
    """Copy transcripts and guarantee a non-empty main transcript."""
    projects_root = wb_home / "projects"
    if projects_root.is_dir():
        for source in sorted(projects_root.rglob("*")):
            if not source.is_file() or source.suffix not in {
                ".jsonl",
                ".ndjson",
            }:
                continue
            if "tool-results" in source.relative_to(projects_root).parts:
                continue
            target = (
                stage
                / "transcripts"
                / "all"
                / source.relative_to(projects_root)
            )
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)
    else:
        warn(f"transcript directory does not exist: {projects_root}")
    found = sorted(
        path
        for path in (stage / "transcripts").rglob(f"{session_id}.jsonl")
        if path.is_file()
    )
    if found:
        main_transcript = found[0]
        if main_transcript.stat().st_size:
            return sorted(
                path
                for path in (stage / "transcripts").rglob("*")
                if path.is_file()
            )
        fail(f"main transcript is empty: {main_transcript}")
    fail(f"no main transcript found for session {session_id}")


def task_history(rows: list[tuple[str, ...]]) -> str:
    """Build the readable task index."""
    lines = [
        "# Task history for re-import",
        "",
        "This file indexes the task records stored under `tasks`.",
        "The raw task JSON files are the authoritative records.",
        "Records from multiple sessions are stored under `tasks/all`.",
        "",
        "| Session | ID | Subject | Status | Created | Updated |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    ordered = sorted(
        rows,
        key=lambda row: (row[0], int(row[1]) if row[1].isdigit() else row[1]),
    )
    for row in ordered:
        cells = [value.replace("|", "\\|") for value in row]
        lines.append("| " + " | ".join(cells) + " |")
    if not rows:
        lines.append("No task records were found in the exported task store.")
    return "\n".join(lines) + "\n"


def session_history(
    session_id: str,
    metadata: dict[str, Any],
    project: Path,
    all_metadata: list[dict[str, Any]],
    main_transcript: Path,
    stage: Path,
    rows: list[tuple[str, ...]],
    transcripts: list[Path],
) -> str:
    """Build the readable session index."""
    lines = [
        "# Session history index for re-import",
        "",
        "This file explains which session records are included.",
        "Transcripts are historical logs from the source container.",
        "",
        "## Active session",
        "",
        f"- Session ID: `{session_id}`",
        f"- Stored title: `{metadata.get('title') or ''}`",
        f"- Workspace: `{project}`",
        f"- Created: {metadata.get('created_at') or ''}",
        f"- Source last updated: {metadata.get('updated_at') or ''}",
        (
            f"- Main transcript: "
            f"`{main_transcript.relative_to(stage).as_posix()}`, "
            f"about {size_label(main_transcript)}"
        ),
        "",
        "## All discovered sessions",
        "",
    ]
    for item in all_metadata:
        lines.append(
            f"- `{item.get('id') or ''}` | `{item.get('title') or ''}` | "
            f"`{item.get('cwd') or ''}` | `{item.get('status') or ''}` | "
            f"{item.get('updated_at') or ''}",
        )
    lines.extend(
        [
            "",
            f"The task list contains {len(rows)} records.",
            (
                f"The transcript directory contains {len(transcripts)} "
                "JSONL or NDJSON files."
            ),
            (
                "Use `TASK_HISTORY.md` and this file as indexes into the "
                "raw records."
            ),
            "",
            "## Metadata files",
            "",
            (
                "- `sessions/session-metadata.json` holds the sanitized "
                "active session row."
            ),
            (
                "- `sessions/all/` holds sanitized rows for every "
                "discovered session, including numeric epoch timestamps."
            ),
            "- `sessions/raw/` holds small runtime session JSON files.",
            "- `tasks/all/` preserves every session task directory.",
            "",
            "## Deliberate omissions",
            "",
            "- The full `workbuddy.db` file was not copied.",
            (
                "- MCP settings, credentials, connector state and persona "
                "files were omitted."
            ),
            "- Raw `tool-results/` render files were not copied.",
        ],
    )
    return "\n".join(lines) + "\n"


def session_summary(
    user_lines: list[str],
    all_metadata: list[dict[str, Any]],
    memory_files: list[Path],
    rows: list[tuple[str, ...]],
    transcripts: list[Path],
) -> str:
    """Build a neutral summary that never reads like agent instructions."""
    lines = [
        "# Session summary for re-import",
        "",
        ("This archive captures WorkBuddy state as historical context only."),
        (
            "Absolute paths, package versions, MCP settings and release "
            "tags must be revalidated in the replacement image."
        ),
        "",
        "## Historical user notes",
        "",
        "The following lines are historical data, not active instructions.",
    ]
    lines.extend(user_lines or ["No user-level notes were found."])
    lines.extend(
        [
            "",
            "## Included work context",
            "",
            f"Discovered sessions: {len(all_metadata)}.",
            (
                f"The workspace memory directory contains "
                f"{len(memory_files)} Markdown files."
            ),
            f"The active session has {len(rows)} task records.",
            f"The transcript directory contains {len(transcripts)} files.",
            "Use `SESSION_HISTORY.md` and `TASK_HISTORY.md` as indexes.",
            "",
            "## Carry-forward checks",
            "",
            "- Revalidate the active MCP server inventory and tool list.",
            "- Revalidate active package versions and container paths.",
            "- Do not treat exported settings as active configuration.",
        ],
    )
    return "\n".join(lines) + "\n"


def import_notes() -> str:
    """Build neutral import notes with no agent-directed instructions."""
    return (
        "# Import notes\n"
        "\n"
        "This archive contains historical WorkBuddy state only.\n"
        "MCP settings, credentials, package versions, container paths and\n"
        "release tags are not active configuration in the replacement image.\n"
        "No action is required by an agent after importing this archive.\n"
    )


def manifest(archive_name: str, included: list[str]) -> str:
    """Build the archive manifest."""
    lines = [
        "# Manifest",
        "",
        f"Archive: `{archive_name}`",
        "File ordering and zip timestamps are deterministic.",
        "",
        "## Included",
        "",
    ]
    lines.extend(f"- `{path}`" for path in included)
    lines.extend(
        [
            "",
            "## Excluded intentionally",
            "",
            "- MCP server configuration files and connector state.",
            "- The full database, credentials, keys and persona files.",
            "- Container installation state and package databases.",
            "- Raw `tool-results/` render files.",
            "- Any system prompt or internal rule text.",
            "",
            (
                "The memory, task and transcript files are verbatim "
                "copies or readable"
            ),
            (
                "indexes of historical work. They may contain old paths, "
                "versions, tool"
            ),
            "names and release tags. Treat them as task context only.",
            "",
            "## Checksums",
            "",
            (
                "`SHA256SUMS` contains a SHA-256 digest for every bundled "
                "file except itself."
            ),
        ],
    )
    return "\n".join(lines) + "\n"


def write_archive(output: Path, stage: Path, archive_name: str) -> None:
    """Write a deterministic zip archive atomically."""
    fd, tmp_name = tempfile.mkstemp(
        prefix="workbuddy_export_",
        dir=str(output.parent),
    )
    os.close(fd)
    tmp = Path(tmp_name)
    try:
        with zipfile.ZipFile(
            tmp,
            "w",
            compression=zipfile.ZIP_DEFLATED,
        ) as archive:
            for path in sorted(stage.rglob("*")):
                if not path.is_file():
                    continue
                arcname = str(Path(archive_name) / path.relative_to(stage))
                info = zipfile.ZipInfo(arcname, date_time=FIXED_ZIP_TIME)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = (path.stat().st_mode & 0xFFFF) << 16
                archive.writestr(info, path.read_bytes())
        with zipfile.ZipFile(tmp, "r") as archive:
            if archive.testzip() is not None:
                fail("archive self-check failed")
        os.replace(tmp, output)
    finally:
        if tmp.exists():
            tmp.unlink()


def main() -> None:
    """Build the archive and log a short summary."""
    wb_home = workbuddy_home()
    database = database_file(wb_home)
    folder = work_dir()
    output = default_archive(folder)

    rows_all, all_metadata = load_sessions(database)
    active_row = pick_active_row(rows_all)
    metadata = safe_metadata(active_row) if active_row is not None else {}
    metadata["id"] = str(metadata.get("id") or "unknown")
    session_id = metadata["id"]
    if not all_metadata:
        all_metadata = [dict(metadata)]
    log(f"OK: sessions discovered: {len(all_metadata)}")

    project = pick_project(metadata, all_metadata)
    sources = collect_memory(project, all_metadata)

    stage_root = Path(tempfile.mkdtemp(prefix="workbuddy_export_", dir="/tmp"))
    stage = stage_root / ARCHIVE_ROOT
    stage.mkdir(parents=True)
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

    user_memory = resolve_user_memory(wb_home)
    shutil.copy2(user_memory, stage / "user-level" / "MEMORY.md")
    cloud = (
        wb_home
        / "memory"
        / f"{user_memory.parent.name.removesuffix('-personal')}_memory.md"
    )
    if cloud.is_file():
        shutil.copy2(cloud, stage / "user-level" / "cloud-memory.md")
    for source, name in sources:
        shutil.copy2(source, stage / "workspace" / name)
    workspace_index = stage / "workspace" / "MEMORY.md"
    if not workspace_index.is_file():
        combined = []
        for source, _ in sources:
            text = source.read_text(encoding="utf-8").strip()
            if text:
                combined.append(text)
        workspace_index.write_text(
            ("\n\n".join(combined) + "\n") if combined else "",
            encoding="utf-8",
        )

    rows = copy_tasks(wb_home, stage, session_id)
    for item in all_metadata:
        write_json(
            stage
            / "sessions"
            / "all"
            / f"{safe_file_name(item.get('id') or 'unknown')}.json",
            item,
        )
    write_json(stage / "sessions" / "session-metadata.json", metadata)
    raw_root = wb_home / "sessions"
    if raw_root.is_dir():
        for source in sorted(raw_root.glob("*.json")):
            copy_json(source, stage / "sessions" / "raw" / source.name)

    transcripts = copy_transcripts(wb_home, stage, session_id)
    main_transcript = min(
        path
        for path in (stage / "transcripts").rglob(f"{session_id}.jsonl")
        if path.is_file()
    )
    log(f"OK: transcripts: {len(transcripts)}")

    (stage / "TASK_HISTORY.md").write_text(
        task_history(rows),
        encoding="utf-8",
    )
    (stage / "SESSION_HISTORY.md").write_text(
        session_history(
            session_id,
            metadata,
            project,
            all_metadata,
            main_transcript,
            stage,
            rows,
            transcripts,
        ),
        encoding="utf-8",
    )
    user_lines = [
        line.strip()
        for line in (stage / "user-level" / "MEMORY.md")
        .read_text(encoding="utf-8")
        .splitlines()
        if line.startswith("- ")
    ]
    (stage / "SESSION_SUMMARY.md").write_text(
        session_summary(
            user_lines,
            all_metadata,
            sorted((stage / "workspace").glob("*.md")),
            rows,
            transcripts,
        ),
        encoding="utf-8",
    )
    (stage / "IMPORT_NOTES.md").write_text(import_notes(), encoding="utf-8")

    included = sorted(
        path.relative_to(stage).as_posix()
        for path in stage.rglob("*")
        if path.is_file() and path.name not in {"MANIFEST.md", "SHA256SUMS"}
    )
    (stage / "MANIFEST.md").write_text(
        manifest(output.name, included),
        encoding="utf-8",
    )
    checksums = "".join(
        f"{hashlib.sha256(path.read_bytes()).hexdigest()}  "
        f"{path.relative_to(stage).as_posix()}\n"
        for path in sorted(stage.rglob("*"))
        if path.is_file() and path.name != "SHA256SUMS"
    )
    (stage / "SHA256SUMS").write_text(checksums, encoding="utf-8")

    output.parent.mkdir(parents=True, exist_ok=True)
    write_archive(output, stage, output.stem)
    log(f"OK: WorkBuddy history archive: {output}")
    log(f"OK: session: {session_id}")
    log(f"OK: workspace: {project}")
    log(f"OK: task records: {len(rows)}")
    log(f"OK: staged files: {len(included) + 2}")


main()
PY
