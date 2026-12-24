#!/usr/bin/env bash
# Unified, fail-fast file patcher for the workbuddy_plain and workbuddy_cs builds.
# Sources common.sh for strict mode, dated logging, and fail-fast errors.
# Takes an absolute target path, an anchor file, and a replacement file.
# Exactly one of --include-trailing-newline or --omit-trailing-newline is required.
# Editors may ensure a trailing newline in the anchor and replacement files.
# The flag is authoritative over the final newline: --include-trailing-newline
# guarantees one, --omit-trailing-newline removes one if present.
# Deliberate trailing blank lines are preserved, because an editor only adds a
# newline when the file has none.
# For regex anchors, trailing newlines are stripped without adding one, because
# regex patterns use \n escapes and must never gain a literal trailing newline.
# A --marker makes reruns authoritative even when the anchor survives.
# New sentences in comments start on new lines.

COMMON_SH="${WORKBUDDY_COMMON_SH:-$(dirname "$0")/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

usage() {
  cat >&2 <<'EOF'
Usage: patch.sh TARGET ANCHOR_FILE REPLACEMENT_FILE MODE [OPTIONS]
  TARGET, ANCHOR_FILE, REPLACEMENT_FILE must be absolute paths.
  MODE is exactly one of:
    --include-trailing-newline
    --omit-trailing-newline
  OPTIONS:
    --anchor-is-regex          strip trailing newlines from the pattern, never add one
    --replacement-is-regex
    --expected-count N
    --marker MARKER
    --label LABEL
EOF
}

POSITIONAL=()
MODE=""
ANCHOR_IS_REGEX=0
REPLACEMENT_IS_REGEX=0
EXPECTED_COUNT=1
MARKER=""
LABEL=""
REGEX_FLAGS=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --include-trailing-newline|--omit-trailing-newline)
      [ -z "$MODE" ] || fail "conflicting newline modes: '$MODE' and '$1'"
      MODE="$1"
      ;;
    --anchor-is-regex)
      ANCHOR_IS_REGEX=1
      ;;
    --replacement-is-regex)
      REPLACEMENT_IS_REGEX=1
      ;;
    --expected-count)
      [ "$#" -ge 2 ] || fail "--expected-count requires a positive integer"
      EXPECTED_COUNT="$2"
      shift
      ;;
    --marker)
      [ "$#" -ge 2 ] || fail "--marker requires a value"
      MARKER="$2"
      shift
      ;;
    --label)
      [ "$#" -ge 2 ] || fail "--label requires a value"
      LABEL="$2"
      shift
      ;;
    --regex-dotall)
      REGEX_FLAGS="DOTALL"
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      fail "unknown option: '$1'"
      ;;
    *)
      POSITIONAL+=("$1")
      ;;
  esac
  shift
done

[ "${#POSITIONAL[@]}" -eq 3 ] \
  || { usage; fail "expected exactly 3 absolute paths, got ${#POSITIONAL[@]}"; }
[ -n "$MODE" ] \
  || fail "exactly one of --include-trailing-newline or --omit-trailing-newline is required"
[ "$REPLACEMENT_IS_REGEX" -eq 0 ] || [ "$ANCHOR_IS_REGEX" -eq 1 ] \
  || fail "--replacement-is-regex requires --anchor-is-regex"

TARGET="${POSITIONAL[0]}"
ANCHOR_FILE="${POSITIONAL[1]}"
REPLACEMENT_FILE="${POSITIONAL[2]}"

for path in "$TARGET" "$ANCHOR_FILE" "$REPLACEMENT_FILE"; do
  case "$path" in
    /*) ;;
    *) fail "path is not absolute: '$path'" ;;
  esac
done

case "$EXPECTED_COUNT" in
  ''|*[!0-9]*) fail "--expected-count must be a positive integer: '$EXPECTED_COUNT'" ;;
esac
[ "$EXPECTED_COUNT" -ge 1 ] \
  || fail "--expected-count must be at least 1: '$EXPECTED_COUNT'"

[ -f "$TARGET" ] || fail "target file does not exist: '$TARGET'"
[ -w "$TARGET" ] || fail "target file is not writable with current permissions: '$TARGET'"
[ -f "$ANCHOR_FILE" ] || fail "anchor file does not exist: '$ANCHOR_FILE'"
[ -r "$ANCHOR_FILE" ] || fail "anchor file is not readable: '$ANCHOR_FILE'"
[ -f "$REPLACEMENT_FILE" ] || fail "replacement file does not exist: '$REPLACEMENT_FILE'"
[ -r "$REPLACEMENT_FILE" ] || fail "replacement file is not readable: '$REPLACEMENT_FILE'"

if [ -z "$LABEL" ]; then
  LABEL="$(basename "$TARGET")"
fi

log "Now patching $LABEL: '$TARGET'."
log "Anchor file: '$ANCHOR_FILE'."
log "Replacement file: '$REPLACEMENT_FILE'."
log "Newline mode: '$MODE' (authoritative over file endings), expected count: $EXPECTED_COUNT."

PYTHON_BIN="${VIRTUAL_ENV:+$VIRTUAL_ENV/bin/python3}"
[ -x "$PYTHON_BIN" ] || PYTHON_BIN="python3"

"$PYTHON_BIN" - \
  "$TARGET" "$ANCHOR_FILE" "$REPLACEMENT_FILE" \
  "$MODE" "$ANCHOR_IS_REGEX" "$REPLACEMENT_IS_REGEX" "$REGEX_FLAGS" \
  "$EXPECTED_COUNT" "$MARKER" "$LABEL" <<'PY'
# ruff: noqa: RUF100
# flake8: noqa: E501, LN001, LN002, TRY003, C812
# pylint: disable=too-many-locals,too-many-branches
"""Apply one exact or regex patch and verify that it landed byte-for-byte."""

import datetime
import re
import sys
from pathlib import Path


def fail(message: str) -> None:
    """Print a dated FAIL message and abort the build."""
    stamp = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    raise SystemExit(f"{stamp}: FAIL: {message}")


def ok(message: str) -> None:
    """Print a dated OK message."""
    stamp = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    print(f"{stamp}: OK: {message}")


def normalize_newline(text: str, include: bool) -> str:
    """Enforce the final newline while preserving deliberate trailing blank lines."""
    if include:
        return text.removesuffix("\n") + "\n"
    return text.removesuffix("\n")


def main() -> None:
    """Read the three files, apply one patch, and verify the written bytes."""
    (
        target_arg,
        anchor_arg,
        replacement_arg,
        mode_arg,
        anchor_regex_arg,
        replacement_regex_arg,
        regex_flags_arg,
        count_arg,
        marker_arg,
        label,
    ) = sys.argv[1:11]

    include_newline = mode_arg == "--include-trailing-newline"
    anchor_is_regex = anchor_regex_arg == "1"
    replacement_is_regex = replacement_regex_arg == "1"
    expected_count = int(count_arg)
    marker = marker_arg if marker_arg else None

    target = Path(target_arg)
    anchor_path = Path(anchor_arg)
    replacement_path = Path(replacement_arg)

    anchor_text = anchor_path.read_bytes().decode("utf-8")
    if anchor_is_regex:
        anchor = anchor_text.rstrip("\n")
    else:
        anchor = normalize_newline(anchor_text, include_newline)
    replacement = normalize_newline(
        replacement_path.read_bytes().decode("utf-8"), include_newline
    )
    source = target.read_bytes().decode("utf-8")

    if anchor_is_regex:
        flags = re.DOTALL if regex_flags_arg == "DOTALL" else 0
        try:
            pattern = re.compile(anchor, flags)
        except re.error as exc:
            fail(f"{label}: invalid anchor regex: {exc}")
        found = len(pattern.findall(source))
    else:
        pattern = None
        found = source.count(anchor)

    marker_present = marker is not None and marker in source
    already = marker_present or replacement in source
    # A caller-supplied marker is authoritative: insertion patches can leave
    # their anchor in place, so an anchor count alone cannot detect a rerun.
    if marker_present:
        ok(f"{label}: patch already applied (marker present)")
        return

    if found == 0 and already:
        ok(f"{label}: patch already applied")
        return

    if found != expected_count:
        fail(f"{label}: anchor found {found} times; expected {expected_count}")

    if pattern is not None:
        if replacement_is_regex:
            expected, replaced = pattern.subn(replacement, source, count=expected_count)
        else:
            expected, replaced = pattern.subn(
                lambda _match: replacement, source, count=expected_count
            )
        if replaced != expected_count:
            fail(f"{label}: regex replaced {replaced} times; expected {expected_count}")
    else:
        expected = source.replace(anchor, replacement, expected_count)

    target.write_bytes(expected.encode("utf-8"))
    written = target.read_bytes().decode("utf-8")
    if written != expected:
        fail(f"{label}: post-write verification failed; patch did not land cleanly")

    ok(f"{label}: applied {expected_count} patch(es) to '{target}'")


if __name__ == "__main__":
    main()
PY

log "Done patching $LABEL."
