#!/usr/bin/env python3
"""Sandbox-aware gzip launcher that tolerates misleading exit code 2."""

from __future__ import annotations

import os
import subprocess
import sys
from collections.abc import Sequence
from pathlib import Path

DEFAULT_REAL_GZIP = "/usr/bin/gzip"


def real_gzip_path() -> str:
    """Return the real gzip binary selected by the environment."""
    return os.environ.get("WB_REAL_GZIP") or DEFAULT_REAL_GZIP


def uses_stdout_or_decompression(argv: Sequence[str]) -> bool:
    """Return whether argv decompresses or writes data to stdout."""
    for arg in argv:
        if arg in ("--decompress", "--stdout"):
            return True
        if (
            arg.startswith("-")
            and not arg.startswith("--")
            and ("d" in arg[1:] or "c" in arg[1:])
        ):
            return True
    return False


def find_operands(argv: Sequence[str]) -> list[str]:
    """Return the non-option file operands from a gzip argument vector."""
    operands: list[str] = []
    skip_next = False
    for arg in argv:
        if skip_next:
            skip_next = False
            continue
        if arg in ("-S", "--suffix"):
            skip_next = True
            continue
        if arg.startswith("-") and arg != "-":
            continue
        if arg != "-":
            operands.append(arg)
    return operands


def has_nonempty_output(operands: Sequence[str]) -> bool:
    """Return whether an operand produced a non-empty .gz file."""
    for operand in operands:
        candidate = Path(f"{operand}.gz")
        if candidate.is_file() and candidate.stat().st_size > 0:
            return True
    return False


def run_gzip(
    real_gzip: str,
    args: Sequence[str],
) -> subprocess.CompletedProcess[str]:
    """Run the real gzip with stdout passed through and stderr captured."""
    return subprocess.run(
        [real_gzip, *args],
        stdout=None,
        stderr=subprocess.PIPE,
        text=True,
        check=False,
    )


def main(argv: Sequence[str]) -> int:
    """Run gzip and normalize a misleading exit code 2 after compression."""
    args = list(argv[1:])
    real_gzip = real_gzip_path()
    try:
        completed = run_gzip(real_gzip, args)
    except OSError as exc:
        print(
            f"sandbox_gzip_wrapper: cannot execute '{real_gzip}': {exc}",
            file=sys.stderr,
        )
        return 2
    captured = completed.stderr or ""
    if (
        completed.returncode == 2
        and not uses_stdout_or_decompression(args)
        and has_nonempty_output(find_operands(args))
    ):
        return 0
    if captured:
        print(captured, file=sys.stderr, end="")
    return completed.returncode


if __name__ == "__main__":
    sys.exit(main(sys.argv))
