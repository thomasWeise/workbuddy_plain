#!/usr/bin/env python3
"""Sandbox-aware tar launcher that blocks unsafe -C targets and members."""

from __future__ import annotations

import os
import subprocess
import sys
from collections.abc import Sequence
from pathlib import Path

DEFAULT_REAL_TAR = "/usr/bin/tar"
DEFAULT_EXTRA_ROOTS = "/workspace:/w:/tmp"
REJECT_PREFIX = "sandbox_tar_wrapper: rejecting"


def write_error(message: str) -> None:
    """Write a single diagnostic line to standard error."""
    print(message, file=sys.stderr)


def real_tar_path() -> str:
    """Return the real tar binary selected by the environment."""
    return os.environ.get("WB_REAL_TAR") or DEFAULT_REAL_TAR


def allowed_roots() -> list[Path]:
    """Return resolved roots that a -C target may resolve within."""
    home = os.environ.get("HOME") or str(Path.home())
    raw = os.environ.get("WB_SANDBOX_ALLOWED_ROOTS")
    roots_value = f"{home}:{DEFAULT_EXTRA_ROOTS}" if not raw else raw
    roots: list[Path] = []
    for entry in roots_value.split(":"):
        if entry:
            roots.append(Path(entry).expanduser().resolve())
    return roots


def find_chdir_targets(argv: Sequence[str]) -> list[str]:
    """Return every directory requested by a -C option in argv."""
    targets: list[str] = []
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg == "-C":
            if index + 1 < len(argv):
                targets.append(argv[index + 1])
                index += 2
                continue
        elif arg.startswith("-C") and len(arg) > 2:
            targets.append(arg[2:])
        index += 1
    return targets


def resolved_chdir_targets(argv: Sequence[str]) -> list[Path]:
    """Resolve every -C target and reject paths outside the allowed roots."""
    roots = allowed_roots()
    cwd = Path.cwd()
    resolved_targets: list[Path] = []
    for target in find_chdir_targets(argv):
        resolved = (cwd / target).resolve()
        if not any(
            resolved == root or root in resolved.parents for root in roots
        ):
            write_error(
                f"{REJECT_PREFIX}: -C target '{target}' resolves to "
                f"'{resolved}' outside the allowed roots",
            )
            return []
        resolved_targets.append(resolved)
    return resolved_targets


def consume_first_chdir(argv: Sequence[str]) -> tuple[list[str], str | None]:
    """Remove the first -C option and return its target separately."""
    args = list(argv)
    for index, arg in enumerate(args):
        if arg == "-C" and index + 1 < len(args):
            target = args[index + 1]
            del args[index:index + 2]
            return args, target
        if arg.startswith("-C") and len(arg) > 2:
            target = arg[2:]
            del args[index]
            return args, target
    return args, None


def is_extraction(argv: Sequence[str]) -> bool:
    """Return whether argv requests an extraction operation."""
    for arg in argv:
        if arg == "--extract":
            return True
        if arg.startswith("-") and not arg.startswith("--") and "x" in arg[1:]:
            return True
    return False


def bundled_file_option(arg: str) -> bool:
    """Return whether arg is a short option cluster ending in f."""
    return (
        arg.startswith("-")
        and not arg.startswith("--")
        and arg.endswith("f")
        and len(arg) > 2
    )


def find_archive(argv: Sequence[str]) -> str | None:
    """Return the archive named by -f or --file, when one is present."""
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg == "--file" and index + 1 < len(argv):
            return argv[index + 1]
        if arg.startswith("--file="):
            return arg.removeprefix("--file=")
        if arg == "-f" and index + 1 < len(argv):
            return argv[index + 1]
        if bundled_file_option(arg) and index + 1 < len(argv):
            return argv[index + 1]
        index += 1
    return None


def unsafe_member(member: str) -> bool:
    """Return whether a member path is absolute or traverses upward."""
    stripped = member.strip()
    if not stripped:
        return False
    if stripped.startswith("/"):
        return True
    return ".." in stripped.split("/")


def list_archive_members(real_tar: str, archive: str) -> list[str] | None:
    """List safe archive members, or return None when the archive is unsafe."""
    try:
        listed = subprocess.run(
            [real_tar, "-tf", archive],
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError as exc:
        write_error(f"{REJECT_PREFIX}: cannot list archive '{archive}': {exc}")
        return None
    if listed.returncode != 0:
        return []
    members: list[str] = []
    for member in listed.stdout.splitlines():
        stripped = member.strip()
        if not stripped:
            continue
        if unsafe_member(stripped):
            write_error(
                f"{REJECT_PREFIX}: unsafe member '{stripped}' "
                f"in archive '{archive}'",
            )
            return None
        members.append(stripped)
    return members


def extracted_members_present(members: Sequence[str], cwd: str | None) -> bool:
    """Return whether every listed archive member exists after extraction."""
    base = Path(cwd) if cwd else Path.cwd()
    return all((base / member).exists() for member in members)


def make_archive_absolute(argv: Sequence[str], archive: str) -> list[str]:
    """Replace a relative archive operand with an absolute path."""
    if Path(archive).is_absolute():
        return list(argv)
    absolute = str((Path.cwd() / archive).resolve())
    return [absolute if arg == archive else arg for arg in argv]


def main(argv: Sequence[str]) -> int:
    """Validate the tar request and run the real tar with the same argv."""
    args = list(argv[1:])
    resolved_targets = resolved_chdir_targets(args)
    if not resolved_targets and find_chdir_targets(args):
        return 2
    real_tar = real_tar_path()
    extracting = is_extraction(args)
    members: list[str] | None = None
    if extracting:
        archive = find_archive(args)
        if archive:
            members = list_archive_members(real_tar, archive)
            if members is None:
                return 2
            args = make_archive_absolute(args, archive)
    args, chdir_target = consume_first_chdir(args)
    cwd = str(resolved_targets[0]) if chdir_target is not None else None
    try:
        completed = subprocess.run(
            [real_tar, *args],
            cwd=cwd,
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError as exc:
        write_error(f"sandbox_tar_wrapper: cannot execute '{real_tar}': {exc}")
        return 2
    if completed.stdout:
        print(completed.stdout, end="")
    normalized = (
        completed.returncode == 2
        and extracting
        and members is not None
        and extracted_members_present(members, cwd)
    )
    if normalized:
        return 0
    if completed.stderr:
        print(completed.stderr, end="", file=sys.stderr)
    return completed.returncode


if __name__ == "__main__":
    sys.exit(main(sys.argv))
