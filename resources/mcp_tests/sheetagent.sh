#!/usr/bin/env bash

# Specific tests for the workbuddy-sheetagent MCP server dedupe patch.
# Keep the logging helpers optional so this module can be sourced by a larger
# verifier or executed directly by the plain-image verifier.
if ! declare -F log >/dev/null 2>&1; then
  log() {
    printf '%s %s\n' "$(date +'%0Y-%m-%d %0R:%0S')" "$*"
  }
fi
if ! declare -F fail >/dev/null 2>&1; then
  fail() {
    printf '%s FAIL: %s\n' "$(date +'%0Y-%m-%d %0R:%0S')" "$*" >&2
    return 1
  }
fi

mcp_specific_sheetagent() {
  local name="${1:-workbuddy-sheetagent}" _config="${2:-}"
  local active cache_root out rc
  local -a copies=() cache_copies=()

  if [ "${SHEETAGENT_FIX_TESTED:-0}" = "1" ]; then
    return 0
  fi
  export SHEETAGENT_FIX_TESTED=1

  active="${SHEETAGENT_ACTIVE_SERVER:-/opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-sheetagent/mcp/server.mjs}"
  cache_root="${SHEETAGENT_CACHE_ROOT:-/home/user/.workbuddy/plugins/cache/workbuddy-builtin/workbuddy-sheetagent}"

  if [ ! -f "$active" ]; then
    fail "$name: active server.mjs not found at $active"
    return 1
  fi

  copies=("$active")
  if [ -d "$cache_root" ]; then
    mapfile -d '' -t cache_copies < <(find "$cache_root" -type f -name 'server.mjs' -print0)
    copies+=("${cache_copies[@]}")
  else
    log "  $name: cache root absent at $cache_root; testing active copy only"
  fi

  log "TEST: $name find() dedupe patch on ${#copies[@]} copy/copies"
  out="$(node - "${copies[@]}" <<'JS' 2>&1
const fs = require('fs');

const marker = 'WORKBUDDY_SHEETAGENT_DEDUPE';
const paths = process.argv.slice(2);

function extractFindMethod(source, path) {
  if (!source.includes(marker)) {
    throw new Error(`marker missing in ${path}`);
  }
  const markerIndex = source.indexOf(marker);
  const start = source.indexOf('async find(e){', markerIndex);
  if (start < 0) {
    throw new Error(`find method not found after marker in ${path}`);
  }
  let depth = 0;
  for (let index = start; index < source.length; index += 1) {
    if (source[index] === '{') {
      depth += 1;
    } else if (source[index] === '}') {
      depth -= 1;
      if (depth === 0) {
        return source.slice(start, index + 1);
      }
    }
  }
  throw new Error(`unbalanced find method braces in ${path}`);
}

function assert(condition, message) {
  if (!condition) {
    throw new Error(message);
  }
}

(async () => {
  for (const path of paths) {
    const source = fs.readFileSync(path, 'utf8');
    const method = extractFindMethod(source, path);
    const holder = eval(`({${method}})`);
    if (typeof holder.find !== 'function') {
      throw new Error(`find method could not be evaluated from ${path}`);
    }
    const duplicate = {
      sheet_id: 'sheet-1',
      row: 1,
      col: 0,
      address: 'A2',
    };
    const third = {
      sheet_id: 'sheet-1',
      row: 2,
      col: 0,
      address: 'A3',
    };
    const fake = {
      requireFileId() {},
      upstream: {
        async find() {
          return {
            total_results: 3,
            results: [duplicate, { ...duplicate }, third],
            overflow: true,
            next_offset: 9,
          };
        },
      },
    };
    const result = await holder.find.call(fake, { file_id: 'file-1' });
    assert(result.results.length === 2, `duplicate rows survived in ${path}`);
    assert(result.total_results === 2, `total_results not recomputed in ${path}`);
    assert(result.results[0].row === 2, `row is not one-based in ${path}`);
    assert(result.results[0].col === 1, `col is not one-based in ${path}`);
    assert(result.overflow === true, `overflow was dropped in ${path}`);
    assert(result.next_offset === 9, `next_offset was dropped in ${path}`);

    fake.upstream.find = async () => ({
      total_results: 0,
      results: [],
      overflow: true,
      next_offset: 9,
    });
    const empty = await holder.find.call(fake, { file_id: 'file-1' });
    assert(empty.results.length === 0, `empty results changed in ${path}`);
    assert(empty.total_results === 0, `empty total_results changed in ${path}`);
    assert(!('overflow' in empty), `stale overflow survived in ${path}`);
    assert(!('next_offset' in empty), `stale next_offset survived in ${path}`);
  }
  console.log('OK: sheetagent find() dedupe regressions passed');
})().catch((error) => {
  console.error(`FAIL: ${error.message}`);
  process.exit(1);
});
JS
)"
  rc=$?
  if [ -n "$out" ]; then
    printf '%s\n' "$out" | sed 's/^/  /'
  fi
  if [ "$rc" -ne 0 ]; then
    fail "$name: find() dedupe regression failed"
    return 1
  fi
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  mcp_specific_sheetagent "$@"
fi
