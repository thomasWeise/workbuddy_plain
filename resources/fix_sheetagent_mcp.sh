#!/bin/bash -
# Deduplicate find() results in the workbuddy-sheetagent MCP server.
# Both the active plugin and every cached copy are patched in place.
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

fail() {
  echo "$(date +'%Y-%m-%d %H:%M:%S'): FAIL: $*" >&2
  exit 1
}

ACTIVE="${SHEETAGENT_ACTIVE_SERVER:-/opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-sheetagent/mcp/server.mjs}"
CACHE_ROOT="${SHEETAGENT_CACHE_ROOT:-/home/user/.workbuddy/plugins/cache/workbuddy-builtin/workbuddy-sheetagent}"
MARKER="WORKBUDDY_SHEETAGENT_DEDUPE"

PYTHON_BIN="$(command -v python3)" || fail "python3 not found in PATH"

echo "$(date +'%Y-%m-%d %H:%M:%S'): Patching workbuddy-sheetagent find() deduplication."
[ -f "$ACTIVE" ] || fail "active sheetagent server.mjs not found at $ACTIVE"
if [ -d "$CACHE_ROOT" ]; then
  echo "$(date +'%Y-%m-%d %H:%M:%S'): Also patching cached copies under $CACHE_ROOT."
else
  echo "$(date +'%Y-%m-%d %H:%M:%S'): Cache root $CACHE_ROOT is absent; patching the active copy only."
fi

"$PYTHON_BIN" - "$ACTIVE" "$CACHE_ROOT" <<'PY'
# ruff: noqa: RUF100
# flake8: noqa: E501, LN001, LN002, TRY003
# pylint: disable=line-too-long
"""Patch the minified find() method in every sheetagent server.mjs copy."""

import pathlib
import sys

MARKER = "WORKBUDDY_SHEETAGENT_DEDUPE"
ANCHOR = (
    'async find(e){this.requireFileId("find",e);let r=await this.upstream.find(e);'
    'return{total_results:r.total_results??0,results:(r.results??[]).map(n=>('
    '{sheet_id:n.sheet_id,row:n.row+1,col:n.col+1,address:n.address})),'
    'overflow:r.overflow??!1,...r.next_offset!==void 0&&r.next_offset!==0&&'
    '{next_offset:r.next_offset}}}'
)
REPLACEMENT = (
    '/* WORKBUDDY_SHEETAGENT_DEDUPE */async find(e){'
    'this.requireFileId("find",e);let r=await this.upstream.find(e);'
    'let a=(r.results??[]).map(n=>({sheet_id:n.sheet_id,row:n.row+1,'
    'col:n.col+1,address:n.address})),s=new Set,o=[];'
    'for(let n of a){let k=[n.sheet_id,n.row,n.col,n.address].join("|");'
    'if(!s.has(k)){s.add(k);o.push(n)}}'
    'let t=r.total_results??0;'
    'return{total_results:t===0?0:o.length,results:o,'
    '...(o.length?{overflow:r.overflow??!1,'
    '...r.next_offset!==void 0&&r.next_offset!==0&&{next_offset:r.next_offset}}:{})}}'
)


def replace_once(text: str, anchor: str, replacement: str, label: str) -> str:
    """Replace a single exact anchor and abort if the count is not one."""
    count = text.count(anchor)
    if count != 1:
        raise SystemExit(f"FAIL: {label} anchor found {count} times; expected exactly 1")
    return text.replace(anchor, replacement, 1)


def collect_copies(active: pathlib.Path, cache_root: pathlib.Path) -> list[pathlib.Path]:
    """Return the active server plus every cached server.mjs copy."""
    result_copies = [active]
    seen = {active.resolve()}
    for candidate in sorted(cache_root.rglob("server.mjs")):
        resolved = candidate.resolve()
        if resolved not in seen:
            seen.add(resolved)
            result_copies.append(candidate)
    return result_copies


active_path = pathlib.Path(sys.argv[1])
cache_path = pathlib.Path(sys.argv[2])
copies = collect_copies(active_path, cache_path)
patched = 0
already = 0
for copy in copies:
    source = copy.read_text(encoding="utf-8")
    if MARKER in source:
        already += 1
        continue
    source = replace_once(source, ANCHOR, REPLACEMENT, str(copy))
    copy.write_text(source, encoding="utf-8")
    patched += 1
if patched == 0 and already != len(copies):
    raise SystemExit("FAIL: no sheetagent copy contained the find() anchor")
print(f"OK: sheetagent patched {patched} copy/copies, {already} already patched")
PY

CACHE_COPIES=()
if [ -d "$CACHE_ROOT" ]; then
  mapfile -d '' -t CACHE_COPIES < <(find "$CACHE_ROOT" -type f -name 'server.mjs' -print0)
fi
for copy in "$ACTIVE" "${CACHE_COPIES[@]}"; do
  grep -Fq "$MARKER" "$copy" || fail "sheetagent dedupe marker missing in $copy"
done

if command -v node >/dev/null 2>&1; then
  echo "$(date +'%Y-%m-%d %H:%M:%S'): Checking minified JavaScript syntax with node."
  for copy in "$ACTIVE" "${CACHE_COPIES[@]}"; do
    node --check "$copy" || fail "minified syntax check failed for $copy"
  done
fi

echo "$(date +'%Y-%m-%d %H:%M:%S'): Done patching workbuddy-sheetagent."
