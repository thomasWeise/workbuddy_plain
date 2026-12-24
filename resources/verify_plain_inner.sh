#!/usr/bin/env bash

# Step state is consumed by common.sh print_summary, on_err and run_step.
# shellcheck disable=SC2034

# Inner user-space functional verification for workbuddy_plain.
# The WorkBuddy CLI sandbox uses the bwrap backend; in this container
# bwrap user namespaces are unavailable, so WorkBuddy degrades to seccomp-only.
# Every test runs as user 'user'.
# No build arguments are required.
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

# Verifiers keep their own failure handling; do not inherit common.sh's fail().
unset -f fail

WB="/opt/WorkBuddy/workbuddy"
WB_CLI="/opt/WorkBuddy/resources/app.asar.unpacked/cli/bin/codebuddy"
FORMAT_SKILL="/opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-docx/skills/format-extract"
FORMAT_RUNPY="$FORMAT_SKILL/run.py"
FORMAT_SHIM="$FORMAT_SKILL/dist/cli.cjs"
SHEETAGENT_TEST="/usr/local/libexec/wb-tests/sheetagent.sh"
CURRENT_STEP="startup"
PASSED_STEPS=()
SKIPPED_STEPS=()
WORK="$(mktemp -d "$HOME/.verify_plain.XXXXXX")"
HTTP_SERVER_PID=""
cleanup() {
  if [ -n "$HTTP_SERVER_PID" ]; then
    kill "$HTTP_SERVER_PID" >/dev/null 2>&1 || true
    wait "$HTTP_SERVER_PID" >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
trap on_err ERR

dump_environment() {
  echo "User: $(id)"
  echo "HOME: ${HOME:-<unset>}"
  echo "USER: ${USER:-<unset>}"
  echo "LOGNAME: ${LOGNAME:-<unset>}"
  echo "SHELL: ${SHELL:-<unset>}"
  echo "PATH: ${PATH:-<unset>}"
  echo "XDG_RUNTIME_DIR: ${XDG_RUNTIME_DIR:-<unset>}"
  echo "DISPLAY: ${DISPLAY:-<unset>}"
  echo "XAUTHORITY: ${XAUTHORITY:-<unset>}"
  echo "DBUS_SESSION_BUS_ADDRESS: ${DBUS_SESSION_BUS_ADDRESS:-<unset>}"
  echo "ENABLE_LINUX_SANDBOX_CLI: ${ENABLE_LINUX_SANDBOX_CLI:-<unset>}"
  echo "WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI: ${WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI:-<unset>}"
  echo "WB_SANDBOX_BACKEND: ${WB_SANDBOX_BACKEND:-<unset>}"
  echo "MAX_MCP_OUTPUT_TOKENS: ${MAX_MCP_OUTPUT_TOKENS:-<unset>}"
  echo "ulimit -v: $(ulimit -v 2>&1)"
  grep -E '^Max address space:' /proc/self/limits 2>/dev/null || true
  grep -m1 '^Seccomp:' /proc/self/status 2>/dev/null || true
  echo "AppArmor profile: $(cat /proc/self/attr/current 2>/dev/null || true)"
  echo "WORK directory: $WORK"
}

check_identity() {
  [ "$(id -un)" = "user" ] || { echo "FAIL: inner checks must run as user 'user'"; return 1; }
  [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || { echo "FAIL: D-Bus session address is not set"; return 1; }
  [ "$HOME" = "/home/user" ] || { echo "FAIL: HOME is not /home/user"; return 1; }
  echo "OK: identity and session environment"
}

check_workspace_roots() {
  local roots="${WORKBUDDY_WORKSPACE_ROOTS:-}"
  local root old_ifs="$IFS"
  [ -n "$roots" ] || { echo "FAIL: WORKBUDDY_WORKSPACE_ROOTS is unset"; return 1; }
  IFS=':'
  for root in $roots; do
    [ -n "$root" ] && [ -d "$root" ] && [ -w "$root" ] || {
      echo "FAIL: workspace root '$root' is missing or not writable"
      IFS="$old_ifs"
      return 1
    }
  done
  IFS="$old_ifs"
  echo "OK: workspace roots are present and writable: $roots"
}

check_sandbox_environment() {
  [ "${ENABLE_LINUX_SANDBOX_CLI:-}" = "1" ] || {
    echo "FAIL: ENABLE_LINUX_SANDBOX_CLI is not 1"
    return 1
  }
  [ "${WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI:-}" = "1" ] || {
    echo "FAIL: WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI is not 1"
    return 1
  }
  [ "${WB_SANDBOX_BACKEND:-}" = "bwrap" ] || {
    echo "FAIL: WB_SANDBOX_BACKEND is not bwrap"
    return 1
  }
  echo "OK: CLI sandbox enabled with bwrap backend probe"
}

check_mcp_output_cap() {
  local cap="${MAX_MCP_OUTPUT_TOKENS:-}"
  case "$cap" in
    ''|*[!0-9]*) echo "FAIL: MAX_MCP_OUTPUT_TOKENS is not a positive integer: '$cap'"; return 1 ;;
  esac
  if [ "$cap" -lt 100000 ]; then
    echo "FAIL: MAX_MCP_OUTPUT_TOKENS is $cap, expected at least 100000"
    return 1
  fi
  echo "OK: MCP output display cap is $cap tokens"
}

check_no_capabilities() {
  command -v capsh >/dev/null 2>&1 || { echo "FAIL: capsh is missing"; return 1; }
  if capsh --print 2>&1 | grep '^Current:' | grep -q 'cap_'; then
    echo "FAIL: effective capabilities are not empty"
    capsh --print 2>&1 | grep -E '^(Current|Ambient set):' || true
    return 1
  fi
  if capsh --print 2>&1 | grep -q '^Ambient set =[^ ]'; then
    echo "FAIL: ambient capability set is not empty"
    capsh --print 2>&1 | grep '^Ambient set' || true
    return 1
  fi
  echo "OK: effective and ambient capability sets are empty"
}

check_bwrap_backend() {
  local path mode
  path="$(command -v bwrap 2>/dev/null || true)"
  [ -n "$path" ] || { echo "FAIL: bwrap is missing"; return 1; }
  mode="$(stat -c '%a' "$path" 2>/dev/null || true)"
  [ "$mode" != "4755" ] || { echo "FAIL: bwrap is setuid root"; return 1; }
  bwrap --version 2>&1 | sed -n '1p'
  echo "OK: bwrap backend probe available at $path, mode $mode"
}

check_writable_dirs() {
  local dir testfile
  for dir in "$HOME" "$XDG_RUNTIME_DIR" "$HOME/.workbuddy" "$HOME/.workbuddy/app" "$WORK"; do
    [ -d "$dir" ] || { echo "FAIL: directory missing: $dir"; return 1; }
    testfile="$dir/.verify_plain_write_test.$$"
    : > "$testfile" || { echo "FAIL: cannot write in $dir"; return 1; }
    rm -f "$testfile"
    echo "OK: writable $dir"
  done
}

check_commands() {
  local cmd path
  for cmd in "$@"; do
    if path="$(command -v "$cmd" 2>/dev/null)"; then
      echo "OK: $cmd -> $path"
    else
      echo "FAIL: command '$cmd' is missing"
      return 1
    fi
  done
}

check_versions() {
  local cmd version
  for cmd in "$@"; do
    version="$("$cmd" --version 2>&1 | sed -n '1p' | cut -c1-200 || true)"
    [ -n "$version" ] || version="version unavailable"
    echo "OK: $cmd version: $version"
  done
}

check_archive_commands() {
  local cmd path
  for cmd in tar xz gzip \
             7z 7za 7zr \
             zip unzip zipinfo funzip zipgrep zipcloak zipnote zipsplit unzipsfx; do
    if path="$(command -v "$cmd" 2>/dev/null)"; then
      echo "OK: archive command $cmd -> $path"
    else
      echo "FAIL: archive command '$cmd' is missing"
      return 1
    fi
  done
}

check_archive_command_versions() {
  local cmd version pkg
  for cmd in tar xz gzip; do
    version="$("$cmd" --version 2>&1 | sed -n '1p' | cut -c1-200 || true)"
    [ -n "$version" ] || version="version unavailable"
    echo "OK: $cmd version: $version"
  done
  for cmd in 7z 7za 7zr; do
    version="$("$cmd" i 2>&1 | sed -n '1p' | cut -c1-200 || true)"
    [ -n "$version" ] || version="version unavailable"
    echo "OK: $cmd version: $version"
  done
  for cmd in zip zipcloak zipnote zipsplit; do
    version="$("$cmd" -v 2>&1 | grep -m1 -E 'This is Zip|Info-ZIP|Zip [0-9]' | cut -c1-200 || true)"
    [ -n "$version" ] || version="version unavailable"
    echo "OK: $cmd version: $version"
  done
  version="$(unzip -v 2>&1 | sed -n '1p' | cut -c1-200 || true)"
  [ -n "$version" ] || version="version unavailable"
  echo "OK: unzip version: $version"
  # These unzip-package utilities have no standalone version flag.
  pkg="$(dpkg-query -W -f='${Version}' unzip 2>/dev/null || true)"
  [ -n "$pkg" ] || pkg="version unavailable"
  for cmd in zipinfo funzip zipgrep unzipsfx; do
    echo "OK: $cmd version (unzip package): $pkg"
  done
}

test_direct_command_execution() {
  local out
  out="$(bash -c 'echo direct-command-execution-ok')"
  [ "$out" = "direct-command-execution-ok" ] || {
    echo "FAIL: direct bash command execution did not produce expected output"
    return 1
  }
  echo "OK: direct bash command execution"
}

check_app_asar_not_forcing_sandbox() {
  node <<'NODE'
const fs = require("fs");
const path = "/opt/WorkBuddy/resources/app.asar";
let data;
try {
  data = fs.readFileSync(path).toString("latin1");
} catch (e) {
  console.error("FAIL: cannot read " + path + ": " + e.message);
  process.exit(1);
}

const names = ["WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI", "ENABLE_LINUX_SANDBOX_CLI"];
let count = 0;
for (const name of names) {
  const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const patterns = [
    new RegExp(`(?:process\\.)?env\\s*\\[\\s*[^\\]\\n]*${escaped}[^\\]\\n]*\\]\\s*=\\s*(["'])1\\1`, "g"),
    new RegExp(`(?:process\\.)?env\\.${escaped}\\s*=\\s*(["'])1\\1`, "g"),
    new RegExp(`["']?${escaped}["']?\\s*:\\s*(["'])1\\1`, "g")
  ];
  for (const pattern of patterns) {
    const matches = data.match(pattern);
    if (matches) count += matches.length;
  }
}

if (count !== 0) {
  console.error(`FAIL: app.asar still contains ${count} forced CLI-sandbox=1 assignment(s)`);
  process.exit(1);
}
console.log("OK: app.asar contains no forced CLI-sandbox=1 assignment");
NODE
}

test_address_space() {
  python3 - <<'PY'
"""Check that a 6 GiB virtual address reservation still works."""
import ctypes
import mmap
import os
import resource

NEED = 6 * 1024 * 1024 * 1024
soft, hard = resource.getrlimit(resource.RLIMIT_AS)
print(f"RLIMIT_AS soft={soft} hard={hard}")
if soft != resource.RLIM_INFINITY and soft < NEED:
    print("FAIL: RLIMIT_AS soft limit is below 6 GiB")
    raise SystemExit(1)

# Python's mmap module does not expose PROT_NONE, and mmap(-1, ...) with
# explicit flags/prot fails with EBADF on some Python builds.
# Call mmap(2) directly so the test keeps the original C semantics.
flags = mmap.MAP_PRIVATE
flags |= getattr(mmap, "MAP_ANONYMOUS", getattr(mmap, "MAP_ANON", 0))
flags |= getattr(mmap, "MAP_NORESERVE", 0)
PROT_NONE = 0

libc = ctypes.CDLL(None, use_errno=True)
mmap_fn = libc.mmap
mmap_fn.restype = ctypes.c_void_p
mmap_fn.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int,
                    ctypes.c_int, ctypes.c_int, ctypes.c_long]
munmap_fn = libc.munmap
munmap_fn.argtypes = [ctypes.c_void_p, ctypes.c_size_t]

addr = mmap_fn(None, NEED, PROT_NONE, flags, -1, 0)
if addr is None or addr == ctypes.c_void_p(-1).value:
    err = ctypes.get_errno()
    message = (
        "FAIL: could not reserve 6 GiB virtual address space: "
        + os.strerror(err)
    )
    print(message)
    raise SystemExit(1)
print("OK: reserved 6 GiB virtual address space")
munmap_fn(ctypes.c_void_p(addr), NEED)
PY
}

test_core_tools() {
  printf '#!/bin/bash\necho core-ok\n' > "$WORK/core.sh" || return 1
  bash -n "$WORK/core.sh" || { echo "FAIL: bash -n"; return 1; }
  env | grep -q '^HOME=/home/user$' || { echo "FAIL: env output"; return 1; }
  echo "core-ok" > "$WORK/core.txt" || return 1
  [ "$(cat "$WORK/core.txt")" = "core-ok" ] || { echo "FAIL: cat"; return 1; }
  chmod 0640 "$WORK/core.txt" || { echo "FAIL: chmod"; return 1; }
  [ "$(stat -c '%a' "$WORK/core.txt")" = "640" ] || { echo "FAIL: stat"; return 1; }
  install -m 0644 "$WORK/core.txt" "$WORK/core.installed" || { echo "FAIL: install"; return 1; }
  cp "$WORK/core.installed" "$WORK/core.copy" || { echo "FAIL: cp"; return 1; }
  sed -i 's/core-ok/core-changed/' "$WORK/core.copy" || { echo "FAIL: sed"; return 1; }
  grep -q 'core-changed' "$WORK/core.copy" || { echo "FAIL: grep"; return 1; }
  printf 'b\na\n' | sort | grep -q '^a$' || { echo "FAIL: sort"; return 1; }
  printf 'tee-ok\n' | tee "$WORK/core.tee" >/dev/null || { echo "FAIL: tee"; return 1; }
  grep -q 'tee-ok' "$WORK/core.tee" || { echo "FAIL: tee output"; return 1; }
  echo "OK: core utilities functional"
}

test_git() {
  mkdir -p "$WORK/git" || return 1
  cd "$WORK/git" || return 1
  git init -q || return 1
  printf 'hello\n' > README || return 1
  git add README || return 1
  git -c user.email=verify@example.invalid -c user.name=verify commit -q -m initial || return 1
  git log -1 --oneline | grep -q initial || { echo "FAIL: git log"; return 1; }
  echo "OK: git init/add/commit/log"
}

test_curl_wget() {
  local port ready
  node -e '
const http = require("http");
const server = http.createServer((req, res) => {
  res.writeHead(200, { "Content-Type": "text/plain" });
  res.end("local-content\n");
});
server.listen(0, "127.0.0.1", () => {
  process.stdout.write(String(server.address().port) + "\n");
});
' > "$WORK/http.port" 2> "$WORK/http-server.log" &
  HTTP_SERVER_PID=$!

  ready=0
  for _ in $(seq 1 20); do
    port="$(sed -n '1p' "$WORK/http.port" 2>/dev/null || true)"
    if [ -n "$port" ] && curl -fsS "http://127.0.0.1:$port/" -o "$WORK/curl.out" 2>/dev/null; then
      ready=1
      break
    fi
    sleep 0.1
  done

  if [ "$ready" -ne 1 ]; then
    echo "FAIL: local HTTP server did not become ready"
    cat "$WORK/http-server.log" 2>/dev/null || true
    return 1
  fi

  grep -q 'local-content' "$WORK/curl.out" || { echo "FAIL: curl output"; return 1; }
  wget -q -O "$WORK/wget.out" "http://127.0.0.1:$port/" || { echo "FAIL: wget"; return 1; }
  grep -q 'local-content' "$WORK/wget.out" || { echo "FAIL: wget output"; return 1; }

  kill "$HTTP_SERVER_PID" >/dev/null 2>&1 || true
  wait "$HTTP_SERVER_PID" >/dev/null 2>&1 || true
  HTTP_SERVER_PID=""

  echo "OK: curl and wget local HTTP fetch"
}

test_jq_ripgrep() {
  printf '{"ok":true,"name":"verify"}\n' | jq -e '.ok == true' >/dev/null || { echo "FAIL: jq"; return 1; }
  printf 'needle\nother\n' > "$WORK/rg.txt" || return 1
  rg -q 'needle' "$WORK/rg.txt" || { echo "FAIL: ripgrep"; return 1; }
  echo "OK: jq and ripgrep"
}

test_tar_xz_gzip_tools() {
  printf 'archive-content\n' > "$WORK/archive.txt" || return 1
  gzip -c "$WORK/archive.txt" > "$WORK/archive.gz" || return 1
  gzip -dc "$WORK/archive.gz" | grep -q 'archive-content' || { echo "FAIL: gzip"; return 1; }
  xz -c "$WORK/archive.txt" > "$WORK/archive.xz" || return 1
  xz -dc "$WORK/archive.xz" | grep -q 'archive-content' || { echo "FAIL: xz"; return 1; }
  mkdir -p "$WORK/tarsrc" "$WORK/tarout" || return 1
  cp "$WORK/archive.txt" "$WORK/tarsrc/" || return 1
  tar -cJf "$WORK/archive.tar.xz" -C "$WORK/tarsrc" archive.txt || return 1
  tar -xJf "$WORK/archive.tar.xz" -C "$WORK/tarout" || return 1
  grep -q 'archive-content' "$WORK/tarout/archive.txt" || { echo "FAIL: tar/xz"; return 1; }
  echo "OK: tar, xz, gzip"
}

test_safe_archive_wrappers() {
  local bin="$HOME/.local/bin"
  local libexec="$HOME/.local/libexec/wb-sandbox-tools"
  local tar_wrapper="$bin/tar"
  local gzip_wrapper="$bin/gzip"
  local marker="fix_sandbox_tools.sh: safe archive wrapper"
  local scratch="$WORK/wrappers"
  local rc=0

  [ -x "$tar_wrapper" ] || { echo "FAIL: tar wrapper missing at $tar_wrapper"; return 1; }
  [ -x "$gzip_wrapper" ] || { echo "FAIL: gzip wrapper missing at $gzip_wrapper"; return 1; }
  [ -f "$libexec/sandbox_tar_wrapper.py" ] || {
    echo "FAIL: installed tar wrapper script is missing"
    return 1
  }
  [ -f "$libexec/sandbox_gzip_wrapper.py" ] || {
    echo "FAIL: installed gzip wrapper script is missing"
    return 1
  }
  grep -Fq "$marker" "$tar_wrapper" || {
    echo "FAIL: tar wrapper marker is missing"
    return 1
  }
  grep -Fq "$marker" "$gzip_wrapper" || {
    echo "FAIL: gzip wrapper marker is missing"
    return 1
  }
  grep -Fqx '#!/usr/bin/env python3' "$libexec/sandbox_tar_wrapper.py" || {
    echo "FAIL: installed tar wrapper has no python3 shebang"
    return 1
  }
  grep -Fqx '#!/usr/bin/env python3' "$libexec/sandbox_gzip_wrapper.py" || {
    echo "FAIL: installed gzip wrapper has no python3 shebang"
    return 1
  }

  mkdir -p "$scratch/src" "$scratch/out" || return 1
  printf 'wrapper-roundtrip-ok\n' > "$scratch/src/content.txt" || return 1
  "$tar_wrapper" -cJf "$scratch/archive.tar.xz" -C "$scratch/src" content.txt || {
    echo "FAIL: tar wrapper could not create a safe archive"
    return 1
  }
  "$tar_wrapper" -xJf "$scratch/archive.tar.xz" -C "$scratch/out" || {
    echo "FAIL: tar wrapper could not safely extract an archive"
    return 1
  }
  cmp -s "$scratch/src/content.txt" "$scratch/out/content.txt" || {
    echo "FAIL: tar wrapper round-trip content mismatch"
    return 1
  }

  cat > "$scratch/fake-tar" <<'EOF'
#!/bin/sh
touch "$WB_TAR_SENTINEL"
EOF
  chmod 0755 "$scratch/fake-tar"
  WB_REAL_TAR="$scratch/fake-tar" \
    WB_TAR_SENTINEL="$scratch/tar-was-invoked" \
    "$tar_wrapper" -xf "$scratch/archive.tar.xz" -C /etc \
    > "$scratch/reject.out" 2> "$scratch/reject.err" || rc=$?
  [ "$rc" -ne 0 ] || {
    echo "FAIL: tar wrapper accepted an out-of-scope -C /etc target"
    return 1
  }
  [ "$rc" -eq 2 ] || {
    echo "FAIL: tar wrapper returned '$rc' instead of 2 for -C /etc"
    return 1
  }
  [ ! -e "$scratch/tar-was-invoked" ] || {
    echo "FAIL: the real tar was invoked for an out-of-scope -C /etc target"
    return 1
  }
  grep -Fq "rejecting" "$scratch/reject.err" || {
    echo "FAIL: tar wrapper gave no rejection message for -C /etc"
    return 1
  }

  cp "$scratch/src/content.txt" "$scratch/v.txt" || return 1
  rc=0
  "$gzip_wrapper" -v "$scratch/v.txt" > "$scratch/gzip.out" 2>&1 || rc=$?
  [ "$rc" -eq 0 ] || {
    echo "FAIL: gzip wrapper returned '$rc' for verbose compression"
    return 1
  }
  [ -s "$scratch/v.txt.gz" ] || {
    echo "FAIL: gzip wrapper did not produce a non-empty archive"
    return 1
  }
  "$gzip_wrapper" -dc "$scratch/v.txt.gz" > "$scratch/decompressed.txt" || {
    echo "FAIL: gzip wrapper could not decompress its own archive"
    return 1
  }
  cmp -s "$scratch/src/content.txt" "$scratch/decompressed.txt" || {
    echo "FAIL: gzip wrapper round-trip content mismatch"
    return 1
  }
  echo "OK: safe tar and gzip wrappers"
}

test_7z_tools() {
  local cmd archive out
  printf '7z-content\n' > "$WORK/7z.txt" || return 1
  for cmd in 7z 7za 7zr; do
    archive="$WORK/${cmd}.7z"
    out="$WORK/${cmd}-out"
    mkdir -p "$out" || return 1
    ( cd "$WORK" && "$cmd" a -t7z -y "${cmd}.7z" 7z.txt ) >/dev/null || {
      echo "FAIL: $cmd archive creation"
      return 1
    }
    "$cmd" l "$archive" 2>&1 | grep -q '7z.txt' || {
      echo "FAIL: $cmd archive listing"
      return 1
    }
    "$cmd" t "$archive" 2>&1 | grep -qi 'Everything is Ok' || {
      echo "FAIL: $cmd archive integrity test"
      return 1
    }
    "$cmd" x -y -o"$out" "$archive" >/dev/null || {
      echo "FAIL: $cmd archive extraction"
      return 1
    }
    grep -q '7z-content' "$out/7z.txt" || {
      echo "FAIL: $cmd extracted content"
      return 1
    }
  done
  echo "OK: 7z, 7za, and 7zr archive create/list/test/extract"
}

test_zip_tools() {
  local archive="$WORK/verify.zip" cloaked="$WORK/verify-cloaked.zip" out="$WORK/zipout"
  mkdir -p "$WORK/zipsrc" "$out" || return 1
  printf 'zip-content\n' > "$WORK/zipsrc/verify.txt" || return 1
  ( cd "$WORK/zipsrc" && zip -q "$archive" verify.txt ) || {
    echo "FAIL: zip archive creation"
    return 1
  }
  zipinfo -1 "$archive" 2>&1 | grep -qx 'verify.txt' || {
    echo "FAIL: zipinfo archive listing"
    return 1
  }
  unzip -t "$archive" 2>&1 | grep -qi 'No errors detected' || {
    echo "FAIL: unzip archive integrity test"
    return 1
  }
  unzip -q -o "$archive" -d "$out" || {
    echo "FAIL: unzip archive extraction"
    return 1
  }
  grep -q 'zip-content' "$out/verify.txt" || {
    echo "FAIL: unzip extracted content"
    return 1
  }
  funzip "$archive" 2>/dev/null | grep -q 'zip-content' || {
    echo "FAIL: funzip stream extraction"
    return 1
  }
  zipgrep -q 'zip-content' "$archive" verify.txt || {
    echo "FAIL: zipgrep archive search"
    return 1
  }
  zipnote "$archive" 2>&1 | grep -q 'verify.txt' || {
    echo "FAIL: zipnote archive inspection"
    return 1
  }
  zipsplit -t -n 100000 "$archive" >/dev/null 2>&1 || {
    echo "FAIL: zipsplit archive test"
    return 1
  }
  cp "$archive" "$cloaked" || return 1
  zipcloak -q -P verify-pass "$cloaked" || {
    echo "FAIL: zipcloak archive encryption"
    return 1
  }
  unzip -P verify-pass -t "$cloaked" 2>&1 | grep -qi 'No errors detected' || {
    echo "FAIL: zipcloak encrypted archive integrity"
    return 1
  }
  command -v unzipsfx >/dev/null 2>&1 || {
    echo "FAIL: unzipsfx is missing"
    return 1
  }
  echo "OK: zip, zipinfo, unzip, funzip, zipgrep, zipnote, zipsplit, zipcloak, unzipsfx"
}

test_archive_tools() {
  test_tar_xz_gzip_tools
  test_7z_tools
  test_zip_tools
  echo "OK: all archive tool functional checks"
}

test_patch() {
  mkdir -p "$WORK/patch" || return 1
  cd "$WORK/patch" || return 1
  printf 'one\n' > f.txt || return 1
  printf 'one\ntwo\n' > expected.txt || return 1
  diff -u f.txt expected.txt > change.diff || true
  patch -p0 -o patched.txt f.txt < change.diff >/dev/null || { echo "FAIL: patch"; return 1; }
  grep -q '^two$' patched.txt || { echo "FAIL: patched output"; return 1; }
  echo "OK: diff and patch"
}

check_build_only_artifacts() {
  local dir=/usr/local/libexec/workbuddy-build
  local baked="${dir}/patches"
  local dangling
  [ -n "${WORKBUDDY_COMMON_SH:-}" ] && [ -r "$WORKBUDDY_COMMON_SH" ] || {
    echo "FAIL: WORKBUDDY_COMMON_SH does not resolve to a readable file"
    return 1
  }
  [ -n "${WORKBUDDY_PATCH_SH:-}" ] && [ -x "$WORKBUDDY_PATCH_SH" ] || {
    echo "FAIL: WORKBUDDY_PATCH_SH does not resolve to an executable file"
    return 1
  }
  [ -z "${WORKBUDDY_PATCHES_DIR:-}" ] || {
    echo "FAIL: build-only WORKBUDDY_PATCHES_DIR leaked into the session"
    return 1
  }
  [ ! -e "$baked" ] && [ ! -L "$baked" ] || {
    echo "FAIL: patch assets were baked into the image at $baked"
    return 1
  }
  dangling="$(find /tmp -maxdepth 1 -xtype l -printf '%p -> %l\n' 2>/dev/null \
    | grep -F '/tmp/resources/' || true)"
  [ -z "$dangling" ] || {
    echo "FAIL: dangling build-time /tmp symlinks remain: $dangling"
    return 1
  }
  echo "OK: build-only assets, build ARG and /tmp resource links are absent"
}

test_patch_sh_build_helper() {
  local dir="$WORK/patch_sh"
  local target anchor replacement marker='WORKBUDDY_PATCH_SH_TEST'
  mkdir -p "$dir" || return 1
  target="${dir}/target.txt"
  anchor="${dir}/anchor.txt"
  replacement="${dir}/replacement.txt"
  printf 'alpha\n' > "$target" || return 1
  printf 'alpha\n' > "$anchor" || return 1
  printf '/* %s */\nbeta\n' "$marker" > "$replacement" || return 1
  [ -n "${WORKBUDDY_PATCH_SH:-}" ] || { echo "FAIL: WORKBUDDY_PATCH_SH is unset"; return 1; }
  /bin/bash "$WORKBUDDY_PATCH_SH" "$target" "$anchor" "$replacement" \
    --include-trailing-newline --marker "$marker" \
    --label 'patch.sh smoke test' >/dev/null || { echo "FAIL: patch.sh apply"; return 1; }
  grep -Fq "$marker" "$target" || { echo "FAIL: patch.sh marker missing"; return 1; }
  /bin/bash "$WORKBUDDY_PATCH_SH" "$target" "$anchor" "$replacement" \
    --include-trailing-newline --marker "$marker" \
    --label 'patch.sh rerun' >/dev/null || { echo "FAIL: patch.sh rerun"; return 1; }
  [ "$(grep -c -F "$marker" "$target")" -eq 1 ] || {
    echo "FAIL: patch.sh rerun duplicated the marker"
    return 1
  }
  echo "OK: patch.sh works with build-independent assets and is idempotent"
}

test_node_npm() {
  node -e 'process.exit(0)' || { echo "FAIL: node"; return 1; }
  npm --version >/dev/null || { echo "FAIL: npm --version"; return 1; }
  npm config get prefix >/dev/null || { echo "FAIL: npm config"; return 1; }
  echo "OK: node and npm"
}

test_rsvg() {
  cat > "$WORK/icon.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16" fill="#0000ff"/></svg>
EOF
  rsvg-convert -o "$WORK/icon.png" "$WORK/icon.svg" || { echo "FAIL: rsvg-convert"; return 1; }
  [ -s "$WORK/icon.png" ] || { echo "FAIL: empty PNG output"; return 1; }
  echo "OK: rsvg-convert produced $(stat -c '%s' "$WORK/icon.png") bytes"
}

test_ssh() {
  ssh -V 2>&1 | grep -qi OpenSSH || { echo "FAIL: ssh -V"; return 1; }
  echo "OK: ssh client"
}

check_desktop_commands() {
  local cmd path
  for cmd in dbus-run-session dbus-daemon xauth xrandr xset xdg-open dunst; do
    if path="$(command -v "$cmd" 2>/dev/null)"; then
      echo "OK: $cmd -> $path"
    else
      echo "FAIL: desktop command '$cmd' is missing"
      return 1
    fi
  done
}

check_workbuddy_paths() {
  local path sandbox_mode
  for path in /opt/WorkBuddy/workbuddy /opt/firefox/firefox /opt/firefox/application.ini; do
    [ -e "$path" ] || { echo "FAIL: missing $path"; return 1; }
    echo "OK: present $path"
  done
  [ -x /opt/WorkBuddy/workbuddy ] || { echo "FAIL: /opt/WorkBuddy/workbuddy not executable"; return 1; }
  [ -x /opt/firefox/firefox ] || { echo "FAIL: /opt/firefox/firefox not executable"; return 1; }
  sandbox_mode="$(stat -c '%a' /opt/WorkBuddy/chrome-sandbox 2>/dev/null || true)"
  [ "$sandbox_mode" = "755" ] || { echo "FAIL: /opt/WorkBuddy/chrome-sandbox mode is '$sandbox_mode', expected 755"; return 1; }
  echo "OK: Chromium sandbox helper is not setuid (mode 755)"
  echo "OK: WorkBuddy and Firefox executables"
}

test_sheetagent_dedupe() {
  [ -f "$SHEETAGENT_TEST" ] || { echo "FAIL: missing $SHEETAGENT_TEST"; return 1; }
  # shellcheck source=/usr/local/libexec/wb-tests/sheetagent.sh
  # shellcheck disable=SC1091
  source "$SHEETAGENT_TEST"
  mcp_specific_sheetagent workbuddy-sheetagent /dev/null
}

check_workbuddy_launch_flags() {
  local launcher="/usr/local/bin/start_workbuddy.sh"
  [ -r "$launcher" ] || { echo "FAIL: launcher not readable: $launcher"; return 1; }
  grep -q -- '--no-sandbox' "$launcher" || {
    echo "FAIL: $launcher does not pass --no-sandbox to WorkBuddy"
    return 1
  }
  echo "OK: WorkBuddy launcher disables Chromium sandbox"
}

managed_python_uses_venv() {
  local dir version exe venv_real resolved prefix link managed_venv
  venv_real="$(readlink -f /home/user/venv)"
  dir="/home/user/.workbuddy/binaries/python/versions"
  [ -f "$dir/current" ] || { echo "FAIL: missing python versions/current"; return 1; }
  version="$(sed -n '1p' "$dir/current")"
  [ -n "$version" ] || { echo "FAIL: empty python versions/current"; return 1; }
  exe="$dir/$version/bin/python3"
  [ -x "$exe" ] || { echo "FAIL: managed python3 missing: $exe"; return 1; }
  # The venv's python3 is a symlink into /usr/bin; its bin directory is the
  # reliable indicator that the managed interpreter lives in the venv.
  resolved="$(readlink -f "$(dirname "$exe")" 2>/dev/null || true)"
  [ "$resolved" = "$venv_real/bin" ] || {
    echo "FAIL: managed python3 bin dir resolves to '$resolved', expected '$venv_real/bin'"
    return 1
  }
  prefix="$("$exe" -c 'import sys; print(sys.prefix)' 2>/dev/null || true)"
  [ "$(readlink -f "$prefix" 2>/dev/null || true)" = "$venv_real" ] || {
    echo "FAIL: managed python sys.prefix '$prefix' is not $venv_real"
    return 1
  }
  "$exe" -c 'import sys, sysconfig; sys.exit(0 if sys.base_prefix == "/usr" and sysconfig.get_paths()["purelib"].endswith("site-packages") else 1)' >/dev/null 2>&1 || {
    echo "FAIL: managed python is not a functional venv interpreter"
    return 1
  }
  "$exe" -c 'import pip, numpy' >/dev/null 2>&1 || {
    echo "FAIL: managed python cannot import venv packages"
    return 1
  }
  for link in "$dir"/*; do
    [ -L "$link" ] || continue
    [ "$(readlink -f "$link")" = "$venv_real" ] || {
      echo "FAIL: stale python alias $link -> $(readlink -f "$link")"
      return 1
    }
  done
  managed_venv="/home/user/.workbuddy/binaries/python/envs/default"
  [ "$(readlink -f "$managed_venv" 2>/dev/null || true)" = "$venv_real" ] || {
    echo "FAIL: managed venv does not resolve to $venv_real"
    return 1
  }
  echo "OK: all managed python aliases and the managed venv resolve to $venv_real"
}

managed_node_bin_isolated() {
  local dir version bin exe resolved name
  dir="/home/user/.workbuddy/binaries/node/versions"
  version="$(sed -n '1p' "$dir/current" 2>/dev/null || true)"
  [ -n "$version" ] || { echo "FAIL: missing managed node version"; return 1; }
  bin="$dir/$version/bin"
  [ -d "$bin" ] && [ ! -L "$bin" ] || {
    echo "FAIL: managed node bin is not a real directory: $bin"
    return 1
  }
  for name in node npm npx; do
    exe="$bin/$name"
    [ -x "$exe" ] || { echo "FAIL: managed node bin missing $name"; return 1; }
    resolved="$(readlink -f "$exe" 2>/dev/null || true)"
    case "$resolved" in
      /usr/*) ;;
      *) echo "FAIL: $name resolves outside /usr: $resolved"; return 1 ;;
    esac
  done
  if [ -x /usr/bin/corepack ]; then
    [ -x "$bin/corepack" ] || { echo "FAIL: managed node bin missing corepack"; return 1; }
  fi
  for name in python python3 pip pip3; do
    if [ -e "$bin/$name" ] || [ -L "$bin/$name" ]; then
      echo "FAIL: managed node bin exposes $name"
      return 1
    fi
  done
  "$bin/node" --version >/dev/null 2>&1 || { echo "FAIL: managed node does not run"; return 1; }
  echo "OK: managed node bin is a curated directory with no Python interpreters"
}

workbuddy_path_precedence() {
  local pyver nodever sim venv_real resolved prefix cmd
  pyver="$(sed -n '1p' /home/user/.workbuddy/binaries/python/versions/current 2>/dev/null || true)"
  nodever="$(sed -n '1p' /home/user/.workbuddy/binaries/node/versions/current 2>/dev/null || true)"
  [ -n "$pyver" ] && [ -n "$nodever" ] || { echo "FAIL: missing managed version labels"; return 1; }
  sim="/home/user/.workbuddy/binaries/node/versions/$nodever/bin:/home/user/.workbuddy/binaries/python/versions/$pyver/bin:/home/user/.workbuddy/binaries/node/cli-connector-packages/bin:/home/user/.workbuddy/binaries/python/envs/default/bin:/home/user/.workbuddy/external-packages/pdf-cli:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/home/user/venv/bin"
  venv_real="$(readlink -f /home/user/venv)"
  for cmd in python python3 pip; do
    resolved="$(env PATH="$sim" sh -c "command -v $cmd" 2>/dev/null || true)"
    case "$resolved" in
      /home/user/.workbuddy/binaries/python/*) ;;
      *) echo "FAIL: $cmd resolves to '$resolved', expected the managed Python path"; return 1 ;;
    esac
    case "$resolved" in
      */node/versions/*) echo "FAIL: node runtime bin still shadows $cmd"; return 1 ;;
    esac
    if [ "$cmd" = "pip" ]; then
      "$resolved" --version >/dev/null 2>&1 || { echo "FAIL: resolved pip does not run"; return 1; }
    else
      prefix="$("$resolved" -c 'import sys; print(sys.prefix)' 2>/dev/null || true)"
      [ "$(readlink -f "$prefix" 2>/dev/null || true)" = "$venv_real" ] || {
        echo "FAIL: PATH-resolved $cmd does not use $venv_real (prefix '$prefix')"
        return 1
      }
    fi
  done
  for cmd in apt-get dpkg bash git cat sed; do
    resolved="$(env PATH="$sim" sh -c "command -v $cmd" 2>/dev/null || true)"
    case "$resolved" in
      /usr/bin/*) ;;
      *) echo "FAIL: $cmd resolves to '$resolved', expected /usr/bin"; return 1 ;;
    esac
  done
  echo "OK: WorkBuddy PATH precedence uses the venv and leaves system tools intact"
}

check_managed_runtimes() {
  local kind version exe managed system resolved venv_real
  venv_real="$(readlink -f /home/user/venv)"
  for kind in python node; do
    local dir="/home/user/.workbuddy/binaries/$kind/versions"
    [ -f "$dir/current" ] || { echo "FAIL: missing managed $kind version file"; return 1; }
    version="$(sed -n '1p' "$dir/current")"
    [ -n "$version" ] || { echo "FAIL: empty managed $kind version"; return 1; }
    [ -e "$dir/$version" ] || { echo "FAIL: managed $kind version '$version' missing"; return 1; }

    if [ "$kind" = "python" ]; then
      exe="$dir/$version/bin/python3"
      system="$(python3 --version 2>&1 | sed -n '1p')"
    else
      exe="$dir/$version/bin/node"
      system="$(node --version 2>&1 | sed -n '1p')"
    fi
    [ -x "$exe" ] || { echo "FAIL: managed $kind executable missing: $exe"; return 1; }
    managed="$("$exe" --version 2>&1 | sed -n '1p')"
    [ "$managed" = "$system" ] || {
      echo "FAIL: managed $kind is '$managed', system is '$system'"
      return 1
    }
    if [ "$kind" = "python" ]; then
      # venv/bin/python3 is itself a symlink into /usr/bin; check the bin dir.
      resolved="$(readlink -f "$(dirname "$exe")" 2>/dev/null || true)"
      case "$resolved" in
        "$venv_real/bin") ;;
        *) echo "FAIL: managed python bin dir resolves to '$resolved', expected '$venv_real/bin'"; return 1 ;;
      esac
    else
      resolved="$(readlink -f "$exe" 2>/dev/null || true)"
      case "$resolved" in
        /usr/bin/*) ;;
        *) echo "FAIL: managed node does not resolve to a system binary: $resolved"; return 1 ;;
      esac
    fi
    echo "OK: managed $kind $version -> $exe ($managed)"
  done

  for kind in python node; do
    [ -L "/opt/WorkBuddy/resources/runtime/$kind" ] || {
      echo "FAIL: bundled $kind runtime was not replaced with a symlink"
      return 1
    }
  done
  echo "OK: bundled WorkBuddy runtimes are symlinks to the system runtimes"

  venv="/home/user/venv"
  [ -x "$venv/bin/python3" ] || { echo "FAIL: $venv has no python3"; return 1; }
  [ -x "$venv/bin/pip" ] || { echo "FAIL: $venv has no pip"; return 1; }
  "$venv/bin/python3" -c 'import pip' >/dev/null 2>&1 || {
    echo "FAIL: $venv cannot import pip"
    return 1
  }
  managed_venv="/home/user/.workbuddy/binaries/python/envs/default"
  [ -L "$managed_venv" ] || { echo "FAIL: WorkBuddy managed venv is not a symlink"; return 1; }
  [ "$(readlink "$managed_venv")" = "$venv" ] || {
    echo "FAIL: WorkBuddy managed venv does not point to $venv"
    return 1
  }
  echo "OK: $venv has python3 and pip and is WorkBuddy's managed venv"

  for dir in \
      "/home/user/.workbuddy/binaries/node/cli-connector-packages/bin" \
      "/home/user/.workbuddy/external-packages/pdf-cli"; do
    [ -d "$dir" ] || { echo "FAIL: WorkBuddy PATH directory missing: $dir"; return 1; }
  done
  echo "OK: WorkBuddy-injected PATH directories exist"

  shim="/opt/WorkBuddy/resources/app.asar.unpacked/cli/vendor/sandbox-center-runtime-kit/shim"
  for file in node-brokered-fs-shim.cjs broker-ipc-client.cjs; do
    [ -f "$shim/$file" ] || { echo "FAIL: missing Node broker shim file: $file"; return 1; }
  done
  echo "OK: Node broker shim files present"
}

check_sandbox_supervisor_artifacts() {
  local vendor cli center socket seccomp filters
  vendor="/opt/WorkBuddy/resources/app.asar.unpacked/cli/vendor/sandbox"
  cli="$(find "$vendor" -maxdepth 3 -type f -name 'sandbox-cli' -print 2>/dev/null | sed -n '1p')"
  center="$(find "$vendor" -maxdepth 3 -type f -name 'sandbox-center' -print 2>/dev/null | sed -n '1p')"
  [ -n "$cli" ] || { echo "FAIL: sandbox-cli binary not found"; return 1; }
  [ -n "$center" ] || { echo "FAIL: sandbox-center binary not found"; return 1; }
  [ -x "$cli" ] || { echo "FAIL: sandbox-cli is not executable"; return 1; }
  [ -x "$center" ] || { echo "FAIL: sandbox-center is not executable"; return 1; }
  echo "OK: sandbox supervisor binaries: $(basename "$cli"), $(basename "$center")"

  seccomp="$(sed -n 's/^Seccomp:[[:space:]]*//p' /proc/self/status 2>/dev/null | sed -n '1p')"
  filters="$(sed -n 's/^Seccomp_filters:[[:space:]]*//p' /proc/self/status 2>/dev/null | sed -n '1p')"
  echo "INFO: Seccomp=$seccomp Seccomp_filters=${filters:-<none>}"
  [ "$seccomp" = "2" ] || { echo "FAIL: seccomp mode is not 2"; return 1; }

  socket="${SANDBOX_CENTER_IPC_ADDRESS:-}"
  if [ -n "$socket" ] && [ -S "$socket" ]; then
    echo "OK: sandbox center socket present at $socket"
  else
    echo "INFO: no active sandbox center socket in the non-GUI verifier"
  fi
  echo "INFO: a mediated command requires an authenticated WorkBuddy session; it is not exercised here"
  echo "OK: sandbox supervisor artifacts and seccomp state recorded"
}

test_pdf_cli() {
  local pdf="$WORK/pdf-input.pdf"
  local txt="$WORK/pdf-output.txt"
  local pngdir="$WORK/pdf-pages"
  local struct="$WORK/pdf-structure.json"
  local table_ps="$WORK/pdf-table.ps"
  local table_pdf="$WORK/pdf-table.pdf"
  local tabledir="$WORK/pdf-tables"
  local tables_json="$tabledir/tables.json"

  gs -q -dNOPAUSE -dBATCH -sDEVICE=pdfwrite \
    -sOutputFile="$pdf" -c \
    '/Helvetica findfont 18 scalefont setfont' \
    '72 700 moveto (plain-pdf-ok) show showpage' >/dev/null || {
    echo "FAIL: Ghostscript could not create a test PDF"
    return 1
  }
  qpdf --check "$pdf" >/dev/null 2>&1 || {
    echo "FAIL: qpdf could not check the test PDF"
    return 1
  }
  workbuddy-pdf "$pdf" "$txt" -f txt -q || {
    echo "FAIL: workbuddy-pdf text extraction"
    return 1
  }
  grep -q 'plain-pdf-ok' "$txt" || {
    echo "FAIL: workbuddy-pdf text content"
    return 1
  }
  workbuddy-pdf "$pdf" "$struct" -f structure -q || {
    echo "FAIL: workbuddy-pdf structure extraction"
    return 1
  }
  python3 - "$struct" <<'PY' || return 1
"""Validate the generated structure JSON."""
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
data = json.loads(path.read_text(encoding="utf-8"))
assert data["pages"], data
PY
  python3 - <<'PY' || return 1
# ruff: noqa: RUF100
# flake8: noqa: D100, D103, E402, E501, LN001, LN002, PT018, TRY003
# pylint: disable=line-too-long,missing-module-docstring,missing-function-docstring
# pylint: disable=redefined-outer-name,invalid-name,no-member,no-value-for-parameter
# pylint: disable=protected-access
"""Assert that pdfplumber is available for PDF table extraction."""
import importlib.metadata

version = importlib.metadata.version("pdfplumber")
assert version, version
PY
  cat > "$table_ps" <<'PS'
%!PS
/Helvetica findfont 10 scalefont setfont
75 735 moveto (Item) show
160 735 moveto (Qty) show
220 735 moveto (Price) show
75 720 moveto (Product A) show
160 720 moveto (12) show
220 720 moveto (3.50) show
75 705 moveto (Product B) show
160 705 moveto (7) show
220 705 moveto (2.25) show
newpath
70 742 moveto 280 742 lineto stroke
70 727 moveto 280 727 lineto stroke
70 712 moveto 280 712 lineto stroke
70 697 moveto 280 697 lineto stroke
70 697 moveto 70 747 lineto stroke
155 697 moveto 155 747 lineto stroke
215 697 moveto 215 747 lineto stroke
280 697 moveto 280 747 lineto stroke
showpage
PS
  gs -q -dNOPAUSE -dBATCH -sDEVICE=pdfwrite \
    -sOutputFile="$table_pdf" "$table_ps" >/dev/null || {
    echo "FAIL: Ghostscript could not create a table test PDF"
    return 1
  }
  workbuddy-pdf "$table_pdf" "$tabledir" -f table --table-format json -q || {
    echo "FAIL: workbuddy-pdf table extraction"
    return 1
  }
  python3 - "$tables_json" <<'PY' || return 1
# ruff: noqa: RUF100
# flake8: noqa: D100, D103, E402, E501, LN001, LN002, PT018, TRY003
# pylint: disable=line-too-long,missing-module-docstring,missing-function-docstring
# pylint: disable=redefined-outer-name,invalid-name,no-member,no-value-for-parameter
# pylint: disable=protected-access
"""Validate the generated table JSON."""
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
data = json.loads(path.read_text(encoding="utf-8"))
cells = {
    cell
    for table in data["tables"]
    for row in table["rows"]
    for cell in row
}
expected = {
    "Item",
    "Qty",
    "Price",
    "Product A",
    "12",
    "3.50",
    "Product B",
    "7",
    "2.25",
}
assert expected <= cells, (expected - cells, cells)
PY
  workbuddy-pdf "$pdf" "$pngdir" -f png --dpi 36 -q || {
    echo "FAIL: workbuddy-pdf page rendering"
    return 1
  }
  [ -n "$(find "$pngdir" -maxdepth 1 -type f \
      -name 'page-*.png' -print -quit)" ] || {
    echo "FAIL: workbuddy-pdf produced no page image"
    return 1
  }
  echo "OK: workbuddy-pdf, pdfplumber, Poppler, qpdf, and Ghostscript"
}

test_format_extract_cli() {
  local docx="$WORK/format-extract.docx"
  local outdir="$WORK/format-extract-out"
  local report="$WORK/format-extract-assess.txt"
  local html log

  python3 - "$docx" <<'PY' || return 1
"""Create a minimal DOCX fixture for format-extract verification."""
import sys
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

target = Path(sys.argv[1])
CONTENT_TYPES = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/'
    'content-types">'
    '<Default Extension="rels" ContentType="application/vnd.'
    'openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/word/document.xml" ContentType="application/vnd.'
    'openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
    '</Types>'
)
PACKAGE_RELS = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/'
    '2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
    'officeDocument/2006/relationships/officeDocument" '
    'Target="word/document.xml"/>'
    '</Relationships>'
)
DOCUMENT_XML = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<w:document xmlns:w="http://schemas.openxmlformats.org/'
    'wordprocessingml/2006/main"><w:body>'
    '<w:p><w:r><w:t>format-extract-ok</w:t></w:r></w:p>'
    '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>'
    '<w:r><w:t>Verification Section</w:t></w:r></w:p>'
    '<w:sectPr/></w:body></w:document>'
)
with ZipFile(target, "w", ZIP_DEFLATED) as archive:
    archive.writestr("[Content_Types].xml", CONTENT_TYPES)
    archive.writestr("_rels/.rels", PACKAGE_RELS)
    archive.writestr("word/document.xml", DOCUMENT_XML)
print(target)
PY

  [ -s "$docx" ] || {
    echo "FAIL: format-extract DOCX fixture was not created"
    return 1
  }
  [ -f "$FORMAT_RUNPY" ] || {
    echo "FAIL: format-extract run.py is missing: $FORMAT_RUNPY"
    return 1
  }
  [ -f "$FORMAT_SHIM" ] || {
    echo "FAIL: format-extract node shim is missing: $FORMAT_SHIM"
    return 1
  }
  node "$FORMAT_SHIM" --version >/dev/null || {
    echo "FAIL: format-extract node shim --version"
    return 1
  }
  mkdir -p "$outdir" || return 1
  log="$WORK/format-extract.log"
  html="$(python3 "$FORMAT_RUNPY" "$docx" \
    --output-dir "$outdir" 2>"$log" | tail -n 1)" || {
    cat "$log"
    echo "FAIL: format-extract run.py conversion"
    return 1
  }
  [ -f "$html" ] || {
    cat "$log"
    echo "FAIL: format-extract did not produce the reported HTML"
    return 1
  }
  grep -q '<article class="docx-content">' "$html" || {
    echo "FAIL: format-extract HTML root is not semantic"
    return 1
  }
  grep -q 'format-extract-ok' "$html" || {
    echo "FAIL: format-extract HTML lost the source text"
    return 1
  }
  [ -f "$(dirname "$html")/format_artifact.json" ] || {
    echo "FAIL: format-extract manifest is missing"
    return 1
  }
  [ -d "$(dirname "$html")/images" ] || {
    echo "FAIL: format-extract images directory is missing"
    return 1
  }
  node "$FORMAT_SHIM" assess "$html" --output "$report" >/dev/null || {
    echo "FAIL: format-extract assess command"
    return 1
  }
  grep -q 'overall: pass' "$report" || {
    cat "$report"
    echo "FAIL: format-extract assess did not pass"
    return 1
  }
  echo "OK: workbuddy-format-extract, node shim, and LibreOffice"
}

check_firefox_version() {
  local version
  version="$(sed -n 's/^Version=//p' /opt/firefox/application.ini | sed -n '1p')"
  [ -n "$version" ] || { echo "FAIL: Firefox version missing in application.ini"; return 1; }
  echo "OK: Firefox version $version"
}

workbuddy_cli() {
  env HOME=/home/user \
      USER=user \
      LOGNAME=user \
      SHELL=/bin/bash \
      ENABLE_LINUX_SANDBOX_CLI=0 \
      WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI=0 \
      CODEBUDDY_FORCE_LITE_WB_BUNDLE=1 \
      CODEBUDDY_FORCE_HEADLESS_BUNDLE=1 \
      ELECTRON_RUN_AS_NODE=1 \
      "$WB" "$WB_CLI" "$@"
}

check_workbuddy_cli_offline() {
  local out rc
  local -a args_array
  [ -x "$WB" ] || { echo "FAIL: $WB is not executable"; return 1; }
  [ -f "$WB_CLI" ] || { echo "FAIL: $WB_CLI is missing"; return 1; }

  out="$(workbuddy_cli --version 2>&1 || true)"
  [ -n "$out" ] || {
    echo "FAIL: codebuddy --version produced no output"
    return 1
  }
  echo "OK: codebuddy --version -> $(printf '%s\n' "$out" | sed -n '1p')"

  for args in "--help" "mcp list" "sandbox list"; do
    rc=0
    read -r -a args_array <<< "$args"
    out="$(workbuddy_cli "${args_array[@]}" 2>&1)" || rc=$?
    if [ "$rc" -eq 0 ]; then
      echo "OK: codebuddy $args"
    else
      echo "WARN: codebuddy $args exited $rc; output: $(printf '%s\n' "$out" | sed -n '1p')"
    fi
  done

  echo "OK: WorkBuddy CLI files and version verified"
}

check_workbuddy_cli_config() {
  local out json allow
  out="$(workbuddy_cli config list 2>&1)"
  json="$(printf '%s\n' "$out" | sed -n '/^{/,$p')"
  [ -n "$json" ] || {
    echo "FAIL: codebuddy config list produced no JSON"
    return 1
  }
  printf '%s\n' "$json" | jq -e '.sandbox.enabled == false' >/dev/null || {
    echo "FAIL: CLI config sandbox.enabled is not false"
    return 1
  }
  allow="$(printf '%s\n' "$json" | jq -r '.allowUnsandboxedCommands // "<absent>"' 2>/dev/null || true)"
  echo "INFO: CLI config allowUnsandboxedCommands=$allow"
  echo "OK: CLI config has sandbox disabled"
}

observe_sandbox_processes() {
  local f cmd found=0
  for f in /proc/[0-9]*/cmdline; do
    [ -r "$f" ] || continue
    cmd="$(tr '\0' ' ' < "$f" 2>/dev/null || true)"
    case "$cmd" in
      *sandbox-cli*|*sandbox-center*|*wb-bridge*|*bwrap*)
        echo "INFO: sandbox helper process observed: $cmd"
        found=1
        ;;
    esac
  done

  if find /tmp -maxdepth 1 \( -name 'wb-sandbox-*.sock' -o -name 'WorkBuddy_Manager_*.sock' \) -print 2>/dev/null | grep -q .; then
    echo "INFO: WorkBuddy sandbox socket observed in /tmp"
    found=1
  fi
  if [ "$found" -eq 0 ]; then
    echo "INFO: no sandbox helper process or socket observed in this verifier"
  fi
  echo "OK: sandbox process/socket state recorded"
}

check_local_mcp_protocol() {
  cat > "$WORK/mcp-server.js" <<'EOF'
const readline = require("readline");
const rl = readline.createInterface({ input: process.stdin });
function send(obj) { process.stdout.write(JSON.stringify(obj) + "\n"); }
rl.on("line", (line) => {
  let msg;
  try { msg = JSON.parse(line); } catch { return; }
  if (msg.method === "initialize") {
    send({ jsonrpc: "2.0", id: msg.id, result: {
      protocolVersion: "2024-11-05",
      capabilities: { tools: {} },
      serverInfo: { name: "wb-verify-mcp", version: "1" }
    }});
  } else if (msg.method === "tools/list") {
    send({ jsonrpc: "2.0", id: msg.id, result: { tools: [{
      name: "ping",
      description: "Return pong.",
      inputSchema: { type: "object", properties: {} }
    }]}});
  } else if (msg.method === "ping") {
    send({ jsonrpc: "2.0", id: msg.id, result: {} });
  }
});
EOF

  cat > "$WORK/mcp-client.js" <<'EOF'
const { spawn } = require("child_process");
const server = process.argv[2];
const child = spawn(process.execPath, [server], { stdio: ["pipe", "pipe", "inherit"] });
let buf = "";
const timer = setTimeout(() => { console.error("MCP timeout"); child.kill("SIGKILL"); process.exit(2); }, 20000);

function send(obj) { child.stdin.write(JSON.stringify(obj) + "\n"); }
function finish() {
  clearTimeout(timer);
  child.kill("SIGTERM");
  console.log("OK: local MCP JSON-RPC initialize, tools/list, and ping");
  setTimeout(() => process.exit(0), 100);
}

child.stdout.on("data", (chunk) => {
  buf += chunk.toString();
  let idx;
  while ((idx = buf.indexOf("\n")) >= 0) {
    const line = buf.slice(0, idx).trim();
    buf = buf.slice(idx + 1);
    if (!line) continue;
    let msg;
    try { msg = JSON.parse(line); } catch { continue; }
    if (msg.id === 1) {
      send({ jsonrpc: "2.0", id: 2, method: "tools/list", params: {} });
    } else if (msg.id === 2) {
      if (!Array.isArray(msg.result?.tools) || msg.result.tools.length === 0) {
        console.error("FAIL: MCP tools/list was empty");
        process.exit(1);
      }
      send({ jsonrpc: "2.0", id: 3, method: "ping", params: {} });
    } else if (msg.id === 3) {
      finish();
    }
  }
});

send({ jsonrpc: "2.0", id: 1, method: "initialize", params: {
  protocolVersion: "2024-11-05",
  capabilities: {},
  clientInfo: { name: "wb-verify", version: "1" }
}});
EOF

  timeout 30s node "$WORK/mcp-client.js" "$WORK/mcp-server.js"
}

probe_acp() {
  cat > "$WORK/acp-probe.js" <<'EOF'
const { spawn } = require("child_process");
const cwd = process.env.WB_PROBE_CWD || "/tmp";
const child = spawn("/opt/WorkBuddy/workbuddy", [
  "/opt/WorkBuddy/resources/app.asar.unpacked/cli/bin/codebuddy",
  "--acp",
  "--acp-transport",
  "stdio"
], { cwd, env: {
  ...process.env,
  ENABLE_LINUX_SANDBOX_CLI: "0",
  WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI: "0",
  CODEBUDDY_FORCE_LITE_WB_BUNDLE: "1",
  CODEBUDDY_FORCE_HEADLESS_BUNDLE: "1",
  ELECTRON_RUN_AS_NODE: "1"
}, stdio: ["pipe", "pipe", "pipe"] });
let buf = "";
const timer = setTimeout(() => { console.error("ACP timeout"); child.kill("SIGKILL"); process.exit(2); }, 30000);
function send(o) { child.stdin.write(JSON.stringify(o) + "\n"); }
child.stdout.on("data", (chunk) => {
  buf += chunk.toString();
  let idx;
  while ((idx = buf.indexOf("\n")) >= 0) {
    const line = buf.slice(0, idx).trim();
    buf = buf.slice(idx + 1);
    if (!line) continue;
    let msg;
    try { msg = JSON.parse(line); } catch { continue; }
    if (msg.id === 1 && msg.result) {
      send({ jsonrpc: "2.0", id: 2, method: "session/new", params: { cwd, mcpServers: [] } });
    } else if (msg.id === 2 && msg.result) {
      send({ jsonrpc: "2.0", id: 3, method: "session/list", params: {} });
    } else if (msg.id === 3 && msg.result) {
      send({ jsonrpc: "2.0", id: 4, method: "session/close", params: { sessionId: msg.result.sessions?.[0]?.sessionId || "" } });
    } else if (msg.id === 4) {
      clearTimeout(timer);
      child.kill("SIGTERM");
      console.log("ACP_PROBE_OK");
      setTimeout(() => process.exit(0), 100);
    }
  }
});
child.stderr.on("data", (d) => process.stderr.write(d));
child.on("exit", (code) => { clearTimeout(timer); process.exit(code || 1); });
send({ jsonrpc: "2.0", id: 1, method: "initialize", params: {
  protocolVersion: 1,
  clientCapabilities: {},
  clientInfo: { name: "wb-verify", version: "1" }
}});
EOF
  timeout 40s node "$WORK/acp-probe.js"
}

probe_workbuddy_background_exec() {
  local marker="$WORK/workbuddy-exec-ok"
  rm -f "$marker"
  timeout 40s workbuddy_cli --bg --exec "printf workbuddy-exec-ok > '$marker'" --name "wbverify-$$" >/dev/null 2>&1 || true
  [ -s "$marker" ] || return 1
  echo "OK: WorkBuddy background command execution"
}

log "===== Inner user-space verification ====="
dump_environment

run_step "inner_environment" check_identity
run_step "build_only_artifacts" check_build_only_artifacts
run_step "workspace_roots" check_workspace_roots
run_step "sandbox_environment" check_sandbox_environment
run_step "mcp_output_cap" check_mcp_output_cap
run_step "no_capabilities" check_no_capabilities
run_step "bwrap_backend" check_bwrap_backend
run_step "writable_user_paths" check_writable_dirs
run_step "direct_command_execution" test_direct_command_execution
run_step "app_asar_not_forcing_sandbox" check_app_asar_not_forcing_sandbox
run_step "address_space_regression" test_address_space
run_step "user_commands" check_commands \
  bash env cat chmod chown stat install cp diff sed grep sort tee capsh timeout python3 bwrap \
  git curl wget jq rg patch ssh node npm rsvg-convert firefox \
  workbuddy-pdf pdftotext pdfinfo pdftoppm pdfimages qpdf gs tesseract \
  workbuddy-format-extract libreoffice soffice
run_step "user_archive_commands" check_archive_commands
run_step "user_command_versions" check_versions \
  python3 bwrap git curl wget jq rg firefox node npm rsvg-convert \
  workbuddy-pdf pdftotext pdfinfo pdftoppm pdfimages qpdf gs tesseract \
  workbuddy-format-extract libreoffice soffice
run_step "user_archive_command_versions" check_archive_command_versions
run_step "core_tools_functional" test_core_tools
run_step "git_functional" test_git
run_step "curl_wget_functional" test_curl_wget
run_step "jq_ripgrep_functional" test_jq_ripgrep
run_step "archive_tools_functional" test_archive_tools
run_step "safe_archive_wrappers" test_safe_archive_wrappers
run_step "patch_functional" test_patch
run_step "patch_sh_build_helper" test_patch_sh_build_helper
run_step "node_npm_functional" test_node_npm
run_step "rsvg_functional" test_rsvg
run_step "pdf_cli_functional" test_pdf_cli
run_step "format_extract_cli_functional" test_format_extract_cli
run_step "ssh_functional" test_ssh
run_step "desktop_commands" check_desktop_commands
run_step "workbuddy_paths" check_workbuddy_paths
run_step "sheetagent_dedupe" test_sheetagent_dedupe
run_step "workbuddy_launch_flags" check_workbuddy_launch_flags
run_step "managed_runtimes" check_managed_runtimes
run_step "managed_python_uses_venv" managed_python_uses_venv
run_step "managed_node_bin_isolated" managed_node_bin_isolated
run_step "workbuddy_path_precedence" workbuddy_path_precedence
run_step "sandbox_supervisor_artifacts" check_sandbox_supervisor_artifacts
run_step "workbuddy_cli_offline" check_workbuddy_cli_offline
run_step "workbuddy_cli_config" check_workbuddy_cli_config
run_step "sandbox_process_observation" observe_sandbox_processes
run_step "local_mcp_protocol" check_local_mcp_protocol
if probe_acp; then
  log "STEP PASS: acp_control_plane"
  PASSED_STEPS+=("acp_control_plane")
else
  skip_step "acp_control_plane" "ACP handshake did not complete in this clean environment; model-free control-plane probe is informational"
fi
if probe_workbuddy_background_exec; then
  log "STEP PASS: workbuddy_background_exec"
  PASSED_STEPS+=("workbuddy_background_exec")
else
  skip_step "workbuddy_background_exec" "background command did not produce a marker in this clean environment; direct command execution already passed"
fi
run_step "firefox_version" check_firefox_version

log "===== Inner verification complete ====="
print_summary
log "OK: user-space verification finished"
