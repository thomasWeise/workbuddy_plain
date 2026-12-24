#!/usr/bin/env bash
# Exhaustive control-flow tests for the shared patch.sh build helper.
# This script is bind-mounted for the build and invoked as a verifier step.
# It is never copied into the image.
# Every branch of the bash argument handling and of the embedded Python main()
# is exercised with at least one success and one failure case.
# New sentences in comments start on new lines.

set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

PATCH_SH="${WORKBUDDY_PATCH_SH:-/usr/local/libexec/workbuddy-build/patch.sh}"
[ -x "$PATCH_SH" ] || { echo "FAIL: patch.sh is not executable at $PATCH_SH" >&2; exit 1; }

WORK="$(mktemp -d /tmp/wb-patch-sh-tests.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
chmod 0777 "$WORK"
OUT="${WORK}/out"
CASES=0
FAILED=0

# Build-time verifiers run as root; a local run may already be user.
# Running the cases unprivileged makes the permission branches meaningful.
AS_USER=()
if [ "$(id -u)" -eq 0 ]; then
  AS_USER=(setpriv --reuid=user --regid=user --clear-groups)
fi

note_fail() {
  echo "FAIL: $1"
  FAILED=$((FAILED + 1))
}

note_ok() {
  echo "OK: $1"
}

# Create a world-writable text file with one trailing newline.
make_file() {
  local path="$1"
  shift
  printf '%s\n' "$*" > "$path"
  chmod 0666 "$path"
}

# expect_ok LABEL ARGS...
expect_ok() {
  local label="$1"
  shift
  CASES=$((CASES + 1))
  if ! "${AS_USER[@]}" /bin/bash "$PATCH_SH" "$@" >"$OUT" 2>&1; then
    note_fail "$label: unexpected failure: $(tail -n 1 "$OUT")"
    return 0
  fi
  if grep -Fq 'FAIL:' "$OUT"; then
    note_fail "$label: FAIL marker in output: $(tail -n 1 "$OUT")"
    return 0
  fi
  note_ok "$label"
}

# expect_fail LABEL MESSAGE ARGS...
expect_fail() {
  local label="$1"
  local message="$2"
  shift 2
  CASES=$((CASES + 1))
  if "${AS_USER[@]}" /bin/bash "$PATCH_SH" "$@" >"$OUT" 2>&1; then
    note_fail "$label: unexpected success"
    return 0
  fi
  if ! grep -Fq -- "$message" "$OUT"; then
    note_fail "$label: wrong message, expected '$message': $(tail -n 1 "$OUT")"
    return 0
  fi
  note_ok "$label"
}

# expect_output LABEL MESSAGE ARGS...
expect_output() {
  local label="$1"
  local message="$2"
  shift 2
  CASES=$((CASES + 1))
  if ! "${AS_USER[@]}" /bin/bash "$PATCH_SH" "$@" >"$OUT" 2>&1; then
    note_fail "$label: unexpected failure: $(tail -n 1 "$OUT")"
    return 0
  fi
  if ! grep -Fq -- "$message" "$OUT"; then
    note_fail "$label: missing '$message': $(tail -n 1 "$OUT")"
    return 0
  fi
  note_ok "$label"
}

A="${WORK}/anchor.txt"
R="${WORK}/replacement.txt"
T="${WORK}/target.txt"
make_file "$A" 'alpha'
make_file "$R" 'beta'
make_file "$T" 'alpha'

log "===== patch.sh exhaustive control-flow tests ====="
log "patch.sh: $PATCH_SH"
log "common.sh: $COMMON_SH"

# ---------------------------------------------------------------------------
# Bash-side: option parsing and validation.
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
if "${AS_USER[@]}" /bin/bash "$PATCH_SH" --help >"$OUT" 2>&1 \
    && grep -Fq 'Usage: patch.sh TARGET ANCHOR_FILE REPLACEMENT_FILE MODE' "$OUT"; then
  note_ok "--help prints usage and exits 0"
else
  note_fail "--help did not print usage"
fi

CASES=$((CASES + 1))
if "${AS_USER[@]}" /bin/bash "$PATCH_SH" -h >"$OUT" 2>&1 \
    && grep -Fq 'Usage: patch.sh' "$OUT"; then
  note_ok "-h is an alias for --help"
else
  note_fail "-h did not print usage"
fi

expect_fail "no positional arguments" \
  'expected exactly 3 absolute paths, got 0' \
  --include-trailing-newline
expect_fail "missing MODE" \
  'exactly one of --include-trailing-newline or --omit-trailing-newline is required' \
  "$T" "$A" "$R"
expect_fail "conflicting newline modes" \
  'conflicting newline modes' \
  "$T" "$A" "$R" --include-trailing-newline --omit-trailing-newline
expect_fail "--expected-count without a value" \
  '--expected-count requires a positive integer' \
  "$T" "$A" "$R" --include-trailing-newline --expected-count
expect_fail "--expected-count with a non-integer" \
  '--expected-count must be a positive integer' \
  "$T" "$A" "$R" --include-trailing-newline --expected-count abc
expect_fail "--expected-count 0" \
  '--expected-count must be at least 1' \
  "$T" "$A" "$R" --include-trailing-newline --expected-count 0
expect_fail "--marker without a value" \
  '--marker requires a value' \
  "$T" "$A" "$R" --include-trailing-newline --marker
expect_fail "--label without a value" \
  '--label requires a value' \
  "$T" "$A" "$R" --include-trailing-newline --label
expect_fail "unknown option" \
  'unknown option' \
  "$T" "$A" "$R" --include-trailing-newline --bogus
expect_fail "replacement-is-regex without anchor-is-regex" \
  '--replacement-is-regex requires --anchor-is-regex' \
  "$T" "$A" "$R" --include-trailing-newline --replacement-is-regex
expect_fail "two positional arguments" \
  'expected exactly 3 absolute paths, got 2' \
  "$T" "$A" --include-trailing-newline
expect_fail "four positional arguments" \
  'expected exactly 3 absolute paths, got 4' \
  "$T" "$A" "$R" "$R" --include-trailing-newline
expect_fail "relative target" \
  'path is not absolute' \
  relative.txt "$A" "$R" --include-trailing-newline
expect_fail "relative anchor" \
  'path is not absolute' \
  "$T" relative.txt "$R" --include-trailing-newline
expect_fail "relative replacement" \
  'path is not absolute' \
  "$T" "$A" relative.txt --include-trailing-newline

# Missing and unreadable file branches.
expect_fail "missing target" \
  'target file does not exist' \
  "${WORK}/missing.txt" "$A" "$R" --include-trailing-newline
expect_fail "missing anchor" \
  'anchor file does not exist' \
  "$T" "${WORK}/missing_anchor.txt" "$R" --include-trailing-newline
expect_fail "missing replacement" \
  'replacement file does not exist' \
  "$T" "$A" "${WORK}/missing_replacement.txt" --include-trailing-newline

chmod 0444 "$T"
expect_fail "unwritable target" \
  'target file is not writable with current permissions' \
  "$T" "$A" "$R" --include-trailing-newline
chmod 0666 "$T"

chmod 0000 "$A"
expect_fail "unreadable anchor" \
  'anchor file is not readable' \
  "$T" "$A" "$R" --include-trailing-newline
chmod 0666 "$A"

chmod 0000 "$R"
expect_fail "unreadable replacement" \
  'replacement file is not readable' \
  "$T" "$A" "$R" --include-trailing-newline
chmod 0666 "$R"

CASES=$((CASES + 1))
if WORKBUDDY_COMMON_SH="${WORK}/no-such-common.sh" \
    "${AS_USER[@]}" /bin/bash "$PATCH_SH" "$T" "$A" "$R" \
    --include-trailing-newline >"$OUT" 2>&1; then
  note_fail "missing common.sh guard did not abort"
elif grep -Fq 'shared common.sh not found' "$OUT"; then
  note_ok "missing common.sh guard aborts"
else
  note_fail "missing common.sh guard printed the wrong message"
fi

# ---------------------------------------------------------------------------
# Python main(): both newline modes, labels and expected counts.
# ---------------------------------------------------------------------------
make_file "$T" 'alpha'
make_file "$A" 'alpha'
make_file "$R" 'beta'
expect_ok "exact patch with --include-trailing-newline" \
  "$T" "$A" "$R" --include-trailing-newline
CASES=$((CASES + 1))
if [ "$(cat "$T")" = 'beta' ]; then
  note_ok "include mode wrote the replacement"
else
  note_fail "include mode wrote '$(cat "$T")'"
fi

make_file "$T" 'alpha'
expect_ok "exact patch with --omit-trailing-newline" \
  "$T" "$A" "$R" --omit-trailing-newline
CASES=$((CASES + 1))
if [ "$(cat "$T")" = 'beta' ]; then
  note_ok "omit mode wrote the replacement"
else
  note_fail "omit mode wrote '$(cat "$T")'"
fi

make_file "$T" 'alpha'
expect_output "default label is the target basename" \
  "Now patching $(basename "$T")" \
  "$T" "$A" "$R" --include-trailing-newline
make_file "$T" 'alpha'
expect_output "--label overrides the log label" \
  'CUSTOM_LABEL' \
  "$T" "$A" "$R" --include-trailing-newline --label CUSTOM_LABEL

make_file "$T" 'alpha alpha'
expect_ok "--expected-count 2 with two anchors" \
  "$T" "$A" "$R" --omit-trailing-newline --expected-count 2
CASES=$((CASES + 1))
if [ "$(cat "$T")" = 'beta beta' ]; then
  note_ok "expected-count replaced both occurrences"
else
  note_fail "expected-count wrote '$(cat "$T")'"
fi

make_file "$T" 'alpha'
expect_fail "anchor count mismatch" \
  'anchor found 1 times; expected 2' \
  "$T" "$A" "$R" --omit-trailing-newline --expected-count 2
make_file "$T" 'omega'
expect_fail "anchor absent and no idempotency evidence" \
  'anchor found 0 times; expected 1' \
  "$T" "$A" "$R" --omit-trailing-newline

make_file "$T" 'beta'
expect_output "already applied via replacement text, no marker" \
  'patch already applied' \
  "$T" "$A" "$R" --omit-trailing-newline

make_file "$A" 'alpha\.'
make_file "$R" '/* MARKER_X */'
make_file "$T" '/* MARKER_X */'
expect_output "already applied via marker, anchor absent" \
  'patch already applied' \
  "$T" "$A" "$R" --omit-trailing-newline --marker MARKER_X

# ---------------------------------------------------------------------------
# Python main(): regex branches.
# ---------------------------------------------------------------------------
make_file "$A" 'alpha[0-9]+'
make_file "$R" 'gamma'
make_file "$T" 'alpha12 and alpha7'
expect_ok "regex anchor with --anchor-is-regex and --expected-count 2" \
  "$T" "$A" "$R" --omit-trailing-newline --anchor-is-regex --expected-count 2
CASES=$((CASES + 1))
if [ "$(cat "$T")" = 'gamma and gamma' ]; then
  note_ok "regex anchor replaced every match"
else
  note_fail "regex anchor wrote '$(cat "$T")'"
fi

make_file "$A" 'alpha.beta'
make_file "$R" 'joined'
make_file "$T" 'alpha
beta'
expect_fail "regex anchor without DOTALL does not match across lines" \
  'anchor found 0 times; expected 1' \
  "$T" "$A" "$R" --omit-trailing-newline --anchor-is-regex
expect_ok "--regex-dotall matches across lines" \
  "$T" "$A" "$R" --omit-trailing-newline --anchor-is-regex --regex-dotall

make_file "$A" '(alpha)'
make_file "$R" '[\g<1>]'
make_file "$T" 'alpha'
expect_ok "--replacement-is-regex expands backreferences" \
  "$T" "$A" "$R" --omit-trailing-newline \
  --anchor-is-regex --replacement-is-regex
CASES=$((CASES + 1))
if [ "$(cat "$T")" = '[alpha]' ]; then
  note_ok "regex replacement produced '[alpha]'"
else
  note_fail "regex replacement wrote '$(cat "$T")'"
fi

make_file "$A" '(alpha)'
make_file "$R" '[\g<1>]'
make_file "$T" 'alpha alpha'
expect_ok "regex replacement with --expected-count 2" \
  "$T" "$A" "$R" --omit-trailing-newline \
  --anchor-is-regex --replacement-is-regex --expected-count 2

make_file "$A" '['
make_file "$R" 'x'
make_file "$T" 'alpha'
expect_fail "invalid anchor regex" \
  'invalid anchor regex' \
  "$T" "$A" "$R" --omit-trailing-newline --anchor-is-regex

# ---------------------------------------------------------------------------
# Insertion patches keep their anchor, so the marker is present while the
# anchor count is still one.
# The patcher must still apply in that case: cs
# markers are often shared with the original source or with earlier patches on
# the same target, so a marker alone must never short-circuit the anchor count.
# A rerun therefore re-applies, which is the documented limitation guarded here.
# ---------------------------------------------------------------------------
make_file "$A" 'def build():'
make_file "$R" '/* INS_HELPER */
def helper():
    return 1


def build():'
make_file "$T" 'def build():
    return 2'
expect_ok "insertion patch first application" \
  "$T" "$A" "$R" --omit-trailing-newline --marker INS_HELPER
CASES=$((CASES + 1))
if [ "$(grep -c 'INS_HELPER' "$T")" -eq 1 ] \
    && grep -Fq 'def helper():' "$T" \
    && grep -Fq 'def build():' "$T"; then
  note_ok "insertion kept the anchor and added the marker once"
else
  note_fail "insertion produced an unexpected file"
fi
expect_ok "marker present and anchor present still applies" \
  "$T" "$A" "$R" --omit-trailing-newline --marker INS_HELPER
CASES=$((CASES + 1))
if [ "$(grep -c 'INS_HELPER' "$T")" -eq 2 ] \
    && [ "$(grep -c 'def helper():' "$T")" -eq 2 ]; then
  note_ok "insertion rerun re-applied while the anchor survived"
else
  note_fail "insertion rerun did not follow the anchor count"
fi

# ---------------------------------------------------------------------------
# Python interpreter selection inside patch.sh.
# ---------------------------------------------------------------------------
mkdir -p "${WORK}/fakevenv/bin"
ln -sfn "$(command -v python3)" "${WORK}/fakevenv/bin/python3"
make_file "$A" 'alpha'
make_file "$R" 'beta'
make_file "$T" 'alpha'
CASES=$((CASES + 1))
if VIRTUAL_ENV="${WORK}/fakevenv" "${AS_USER[@]}" /bin/bash "$PATCH_SH" \
    "$T" "$A" "$R" --include-trailing-newline >"$OUT" 2>&1 \
    && [ "$(cat "$T")" = 'beta' ]; then
  note_ok "VIRTUAL_ENV python3 branch works"
else
  note_fail "VIRTUAL_ENV python3 branch failed: $(tail -n 1 "$OUT")"
fi
make_file "$T" 'alpha'
CASES=$((CASES + 1))
if env -u VIRTUAL_ENV "${AS_USER[@]}" /bin/bash "$PATCH_SH" \
    "$T" "$A" "$R" --include-trailing-newline >"$OUT" 2>&1 \
    && [ "$(cat "$T")" = 'beta' ]; then
  note_ok "python3 fallback branch works"
else
  note_fail "python3 fallback branch failed: $(tail -n 1 "$OUT")"
fi

# ---------------------------------------------------------------------------
# Paths that cannot be reached without a lying filesystem are documented here.
# The regex-replacement count guard and the post-write byte check are
# defence-in-depth: both require the filesystem to disagree with patch.sh.
# ---------------------------------------------------------------------------
log "Defence-in-depth branches (regex replace count, post-write byte check) are unreachable on a normal filesystem."

log "===== patch.sh tests: ${CASES} cases, ${FAILED} failures ====="
if [ "$FAILED" -ne 0 ]; then
  echo "FAIL: patch.sh control-flow tests: ${FAILED} of ${CASES} cases failed" >&2
  exit 1
fi
echo "OK: all ${CASES} patch.sh control-flow cases passed"
