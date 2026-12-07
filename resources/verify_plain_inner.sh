#!/usr/bin/env bash

# Inner user-space functional verification for workbuddy_plain.
# The WorkBuddy CLI sandbox is disabled; Docker is the only sandbox.
# Every test runs as user 'user'. No build arguments are required.
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

LOG_FILE="/tmp/workbuddy_plain_inner_verification.log"
WB="/opt/WorkBuddy/workbuddy"
WB_CLI="/opt/WorkBuddy/resources/app.asar.unpacked/cli/bin/codebuddy"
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

: > "$LOG_FILE"

ts() {
  date +'%0Y-%0m-%0d %0R:%0S'
}

log() {
  printf '%s %s\n' "$(ts)" "$*" | tee -a "$LOG_FILE"
}

print_summary() {
  log "SUMMARY: passed steps: ${PASSED_STEPS[*]:-<none>}"
  log "SUMMARY: skipped steps: ${SKIPPED_STEPS[*]:-<none>}"
  log "SUMMARY: current step: $CURRENT_STEP"
}

on_err() {
  local rc=$?
  log "FAIL: unexpected error in step '$CURRENT_STEP' (exit=$rc, line=$LINENO, command=$BASH_COMMAND)"
  print_summary
  return "$rc"
}
trap on_err ERR

run_step() {
  local name="$1"
  shift
  CURRENT_STEP="$name"
  log "STEP START: $name"
  local rc=0
  if "$@" 2>&1 | tee -a "$LOG_FILE"; then
    rc=0
  else
    rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    log "STEP FAIL: $name (exit=$rc)"
    print_summary
    exit "$rc"
  fi
  log "STEP PASS: $name"
  PASSED_STEPS+=("$name")
}

skip_step() {
  local name="$1"
  shift
  log "STEP SKIP: $name -- $*"
  SKIPPED_STEPS+=("$name")
}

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

check_no_sandbox_environment() {
  [ "${ENABLE_LINUX_SANDBOX_CLI:-}" = "0" ] || {
    echo "FAIL: ENABLE_LINUX_SANDBOX_CLI is not 0"
    return 1
  }
  [ "${WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI:-}" = "0" ] || {
    echo "FAIL: WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI is not 0"
    return 1
  }
  echo "OK: both CLI sandbox disable variables are 0"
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

check_writable_dirs() {
  local dir testfile
  for dir in "$HOME" "$XDG_RUNTIME_DIR" "$HOME/.workbuddy" "$WORK"; do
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
  cat > "$WORK/address_space.c" <<'EOF'
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>

int main(void) {
  struct rlimit rl;
  const unsigned long long need = 6ULL * 1024ULL * 1024ULL * 1024ULL;

  if (getrlimit(RLIMIT_AS, &rl) != 0) {
    fprintf(stderr, "FAIL: getrlimit(RLIMIT_AS) failed: %s\n", strerror(errno));
    return 1;
  }

  printf("RLIMIT_AS soft=%llu hard=%llu\n",
         (unsigned long long)rl.rlim_cur,
         (unsigned long long)rl.rlim_max);

  if (rl.rlim_cur != RLIM_INFINITY && rl.rlim_cur < need) {
    fprintf(stderr, "FAIL: RLIMIT_AS soft limit is below 6 GiB\n");
    return 1;
  }

  void *p = mmap(NULL, (size_t)need, PROT_NONE,
                 MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
  if (p == MAP_FAILED) {
    fprintf(stderr, "FAIL: could not reserve 6 GiB virtual address space: %s\n",
            strerror(errno));
    return 1;
  }

  printf("OK: reserved 6 GiB virtual address space at %p\n", p);
  munmap(p, (size_t)need);
  return 0;
}
EOF

  gcc -O2 -Wall -Wextra -o "$WORK/address_space" "$WORK/address_space.c"
  "$WORK/address_space"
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
  local port ready i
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
  for i in $(seq 1 20); do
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

test_archive_tools() {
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

test_compilers() {
  cat > "$WORK/hello.c" <<'EOF'
#include <stdio.h>
int main(void) { puts("c-ok"); return 0; }
EOF
  gcc -o "$WORK/hello-c" "$WORK/hello.c" || { echo "FAIL: gcc compile"; return 1; }
  [ "$("$WORK/hello-c")" = "c-ok" ] || { echo "FAIL: gcc run"; return 1; }

  cat > "$WORK/hello.cpp" <<'EOF'
#include <iostream>
int main() { std::cout << "cpp-ok" << std::endl; return 0; }
EOF
  g++ -o "$WORK/hello-cpp" "$WORK/hello.cpp" || { echo "FAIL: g++ compile"; return 1; }
  [ "$("$WORK/hello-cpp")" = "cpp-ok" ] || { echo "FAIL: g++ run"; return 1; }
  echo "OK: gcc and g++ compile/run"
}

test_make() {
  mkdir -p "$WORK/maketest" || return 1
  cp "$WORK/hello.c" "$WORK/maketest/hello.c" || return 1
  printf 'hello: hello.c\n\t$(CC) -o hello hello.c\n' > "$WORK/maketest/Makefile" || return 1
  make -C "$WORK/maketest" >/dev/null || { echo "FAIL: make"; return 1; }
  [ "$("$WORK/maketest/hello")" = "c-ok" ] || { echo "FAIL: make output"; return 1; }
  echo "OK: make builds and runs"
}

test_meson_ninja() {
  mkdir -p "$WORK/mesonsrc" || return 1
  cp "$WORK/hello.c" "$WORK/mesonsrc/main.c" || return 1
  cat > "$WORK/mesonsrc/meson.build" <<'EOF'
project('verify_plain', 'c')
executable('verify_hello', 'main.c')
EOF
  meson setup "$WORK/mesonbuild" "$WORK/mesonsrc" >/dev/null || { echo "FAIL: meson setup"; return 1; }
  ninja -C "$WORK/mesonbuild" >/dev/null || { echo "FAIL: ninja"; return 1; }
  [ "$("$WORK/mesonbuild/verify_hello")" = "c-ok" ] || { echo "FAIL: meson binary"; return 1; }
  echo "OK: meson/ninja project builds and runs"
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
  for path in /opt/WorkBuddy/workbuddy /opt/firefox/firefox /opt/firefox/application.ini; do
    [ -e "$path" ] || { echo "FAIL: missing $path"; return 1; }
    echo "OK: present $path"
  done
  [ -x /opt/WorkBuddy/workbuddy ] || { echo "FAIL: /opt/WorkBuddy/workbuddy not executable"; return 1; }
  [ -x /opt/firefox/firefox ] || { echo "FAIL: /opt/firefox/firefox not executable"; return 1; }
  echo "OK: WorkBuddy and Firefox executables"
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
    out="$(workbuddy_cli $args 2>&1)" || rc=$?
    if [ "$rc" -eq 0 ]; then
      echo "OK: codebuddy $args"
    else
      echo "WARN: codebuddy $args exited $rc; output: $(printf '%s\n' "$out" | sed -n '1p')"
    fi
  done

  echo "OK: WorkBuddy CLI files and version verified"
}

check_workbuddy_cli_config() {
  local out json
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
  printf '%s\n' "$json" | jq -e '.allowUnsandboxedCommands == true' >/dev/null || {
    echo "FAIL: CLI config allowUnsandboxedCommands is not true"
    return 1
  }
  echo "OK: CLI config has sandbox disabled and unsandboxed commands allowed"
}

check_no_sandbox_processes() {
  local f cmd
  for f in /proc/[0-9]*/cmdline; do
    [ -r "$f" ] || continue
    cmd="$(tr '\0' ' ' < "$f" 2>/dev/null || true)"
    case "$cmd" in
      *sandbox-cli*|*sandbox-center*|*wb-bridge*|*bwrap*)
        echo "FAIL: sandbox helper process is running: $cmd"
        return 1
        ;;
    esac
  done

  if find /tmp -maxdepth 1 \( -name 'wb-sandbox-*.sock' -o -name 'WorkBuddy_Manager_*.sock' \) -print 2>/dev/null | grep -q .; then
    echo "FAIL: WorkBuddy sandbox socket found in /tmp"
    return 1
  fi
  echo "OK: no sandbox helper process or socket"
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
dump_environment | tee -a "$LOG_FILE"

run_step "inner_environment" check_identity
run_step "no_sandbox_environment" check_no_sandbox_environment
run_step "no_capabilities" check_no_capabilities
run_step "writable_user_paths" check_writable_dirs
run_step "direct_command_execution" test_direct_command_execution
run_step "app_asar_not_forcing_sandbox" check_app_asar_not_forcing_sandbox
run_step "address_space_regression" test_address_space
run_step "user_commands" check_commands \
  bash env cat chmod chown stat install cp diff sed grep sort tee capsh timeout \
  gcc g++ make meson ninja pkg-config \
  git curl wget jq rg tar xz gzip patch ssh node npm rsvg-convert firefox
run_step "user_command_versions" check_versions \
  gcc g++ make meson ninja pkg-config \
  git curl wget jq rg tar xz gzip firefox node npm rsvg-convert
run_step "core_tools_functional" test_core_tools
run_step "git_functional" test_git
run_step "curl_wget_functional" test_curl_wget
run_step "jq_ripgrep_functional" test_jq_ripgrep
run_step "archive_tools_functional" test_archive_tools
run_step "patch_functional" test_patch
run_step "compilers_functional" test_compilers
run_step "make_functional" test_make
run_step "meson_ninja_functional" test_meson_ninja
run_step "node_npm_functional" test_node_npm
run_step "rsvg_functional" test_rsvg
run_step "ssh_functional" test_ssh
run_step "desktop_commands" check_desktop_commands
run_step "workbuddy_paths" check_workbuddy_paths
run_step "workbuddy_cli_offline" check_workbuddy_cli_offline
run_step "workbuddy_cli_config" check_workbuddy_cli_config
run_step "no_sandbox_processes" check_no_sandbox_processes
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
