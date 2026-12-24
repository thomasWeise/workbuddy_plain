#!/bin/bash -
# Deduplicate find() results in the workbuddy-sheetagent MCP server.
# Both the active plugin and every cached copy are patched in place.
# The static find() replacement is delegated to the shared patch.sh helper.

COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

PATCH_SH="${WORKBUDDY_PATCH_SH:-/usr/local/libexec/workbuddy-build/patch.sh}"
# Patch assets are bind-mounted for the build and are never baked into the image.
PATCH_DIR="${WORKBUDDY_PATCHES_DIR:-/tmp/resources/patches}"
[ -f "$PATCH_SH" ] || fail "unified patch.sh not found at $PATCH_SH"

ACTIVE="${SHEETAGENT_ACTIVE_SERVER:-/opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-sheetagent/mcp/server.mjs}"
CACHE_ROOT="${SHEETAGENT_CACHE_ROOT:-/home/user/.workbuddy/plugins/cache/workbuddy-builtin/workbuddy-sheetagent}"
MARKER="WORKBUDDY_SHEETAGENT_DEDUPE"
ANCHOR_FILE="${PATCH_DIR}/fix_sheetagent_mcp/SERVER_MJS/fix_sheetagent_mcp_SERVER_MJS_1_find_dedupe_anchor.txt"
REPLACEMENT_FILE="${PATCH_DIR}/fix_sheetagent_mcp/SERVER_MJS/fix_sheetagent_mcp_SERVER_MJS_1_find_dedupe_replacement.txt"

[ -f "$ANCHOR_FILE" ] || fail "anchor file not found: $ANCHOR_FILE"
[ -f "$REPLACEMENT_FILE" ] || fail "replacement file not found: $REPLACEMENT_FILE"

log "Patching workbuddy-sheetagent find() deduplication."
[ -f "$ACTIVE" ] || fail "active sheetagent server.mjs not found at $ACTIVE"
if [ -d "$CACHE_ROOT" ]; then
  log "Also patching cached copies under $CACHE_ROOT."
else
  log "Cache root $CACHE_ROOT is absent; patching the active copy only."
fi

COPIES=()
SEEN=()
COPIES+=("$ACTIVE")
SEEN+=("$(readlink -f "$ACTIVE")")
if [ -d "$CACHE_ROOT" ]; then
  while IFS= read -r -d '' candidate; do
    resolved="$(readlink -f "$candidate")"
    duplicate=0
    for existing in "${SEEN[@]}"; do
      if [ "$existing" = "$resolved" ]; then
        duplicate=1
        break
      fi
    done
    if [ "$duplicate" -eq 0 ]; then
      COPIES+=("$candidate")
      SEEN+=("$resolved")
    fi
  done < <(find "$CACHE_ROOT" -type f -name 'server.mjs' -print0 | sort -z)
fi

PATCHED=0
ALREADY=0
for copy in "${COPIES[@]}"; do
  if grep -Fq "$MARKER" "$copy"; then
    ALREADY=$((ALREADY + 1))
    continue
  fi
  /bin/bash "$PATCH_SH" \
    "$copy" \
    "$ANCHOR_FILE" \
    "$REPLACEMENT_FILE" \
    --omit-trailing-newline \
    --marker "$MARKER" \
    --label "sheetagent find dedupe: $copy" \
    || fail "patch failed: sheetagent find dedupe: $copy"
  PATCHED=$((PATCHED + 1))
done
if [ "$PATCHED" -eq 0 ] && [ "$ALREADY" -ne "${#COPIES[@]}" ]; then
  fail "no sheetagent copy contained the find() anchor"
fi
log "OK: sheetagent patched $PATCHED copy/copies, $ALREADY already patched"

for copy in "${COPIES[@]}"; do
  grep -Fq "$MARKER" "$copy" || fail "sheetagent dedupe marker missing in $copy"
done

if command -v node >/dev/null 2>&1; then
  log "Checking minified JavaScript syntax with node."
  for copy in "${COPIES[@]}"; do
    node --check "$copy" || fail "minified syntax check failed for $copy"
  done
fi

log "Done patching workbuddy-sheetagent."
