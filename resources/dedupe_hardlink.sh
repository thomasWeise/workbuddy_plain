#!/bin/bash -

# Replace a duplicate file with a hardlink to a byte-identical source file.
#
# Usage:
#   dedupe_hardlink.sh SOURCE_FILE DUPLICATE_FILE
#
# The script hard-fails unless both paths are regular files with identical
# ownership, access rights and contents.
# No backup copy is made.
# A temporary path in the duplicate's directory is used only to perform the
# final rename atomically.

COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

if [ "$#" -ne 2 ]; then
  fail "Expected exactly two paths. Usage: $0 SOURCE_FILE DUPLICATE_FILE"
fi

sourceFile="$1"
duplicateFile="$2"
tmpPath=""

cleanup() {
  if [ -n "$tmpPath" ] && [ -e "$tmpPath" ]; then
    rm -f -- "$tmpPath" || true
  fi
}
trap cleanup EXIT

log "Checking duplicate pair."
log "  Source file:     '$sourceFile'"
log "  Duplicate file:  '$duplicateFile'"

[ -e "$sourceFile" ] || fail "Source file does not exist: '$sourceFile'."
[ -e "$duplicateFile" ] || fail "Duplicate file does not exist: '$duplicateFile'."
log "Both files exist."

[ -L "$sourceFile" ] && fail "Source path is a symbolic link, not a regular file: '$sourceFile'."
[ -L "$duplicateFile" ] && fail "Duplicate path is a symbolic link, not a regular file: '$duplicateFile'."
[ -f "$sourceFile" ] || fail "Source path is not a regular file: '$sourceFile'."
[ -f "$duplicateFile" ] || fail "Duplicate path is not a regular file: '$duplicateFile'."
log "Both paths are regular files."

sourceOwner="$(stat -c '%u:%g' -- "$sourceFile")" || fail "Could not read ownership of '$sourceFile'."
duplicateOwner="$(stat -c '%u:%g' -- "$duplicateFile")" || fail "Could not read ownership of '$duplicateFile'."
[ "$sourceOwner" = "$duplicateOwner" ] || \
  fail "Ownership differs: '$sourceFile' is $sourceOwner, '$duplicateFile' is $duplicateOwner."
log "Ownership matches: $sourceOwner."

sourceMode="$(stat -c '%a' -- "$sourceFile")" || fail "Could not read access rights of '$sourceFile'."
duplicateMode="$(stat -c '%a' -- "$duplicateFile")" || fail "Could not read access rights of '$duplicateFile'."
[ "$sourceMode" = "$duplicateMode" ] || \
  fail "Access rights differ: '$sourceFile' is $sourceMode, '$duplicateFile' is $duplicateMode."
log "Access rights match: $sourceMode."

if cmp -s -- "$sourceFile" "$duplicateFile"; then
  log "Files are byte-identical."
else
  cmpStatus=$?
  if [ "$cmpStatus" -eq 1 ]; then
    fail "Files are not identical: '$sourceFile' and '$duplicateFile'."
  fi
  fail "Could not compare files '$sourceFile' and '$duplicateFile' (cmp exit code $cmpStatus)."
fi

if [ "$sourceFile" -ef "$duplicateFile" ]; then
  log "Both paths already refer to the same inode; no replacement is necessary."
  exit 0
fi

duplicateDir="$(dirname -- "$duplicateFile")" || fail "Could not determine directory of '$duplicateFile'."
tmpPath="$(mktemp -p "$duplicateDir" .dedupe-hardlink.XXXXXX)" || \
  fail "Could not create a temporary path in '$duplicateDir'."
log "Created temporary path '$tmpPath'."

ln -f -- "$sourceFile" "$tmpPath" || \
  fail "Could not create a hardlink from '$sourceFile' to '$tmpPath'."
log "Created temporary hardlink to the source file."

mv -fT -- "$tmpPath" "$duplicateFile" || \
  fail "Could not replace '$duplicateFile' with the hardlink."
tmpPath=""
log "Replaced '$duplicateFile'."

if [ "$sourceFile" -ef "$duplicateFile" ]; then
  linkCount="$(stat -c '%h' -- "$duplicateFile")" || fail "Could not read link count of '$duplicateFile'."
  log "Verified: '$duplicateFile' is now a hardlink to '$sourceFile' with link count $linkCount."
else
  fail "Replacement did not make '$duplicateFile' a hardlink to '$sourceFile'."
fi

log "Done."
