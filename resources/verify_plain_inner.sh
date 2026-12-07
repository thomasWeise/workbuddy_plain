#!/usr/bin/env bash

# Inner user-space functional verification for workbuddy_plain.
# Invoked by verify_plain_build.sh through dbus-run-session or start_session.sh.
# Every test runs as user 'user'. No build arguments are required.
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

LOG_FILE="/tmp/workbuddy_plain_inner_verification.log"
CURRENT_STEP="startup"
PASSED_STEPS=()
SKIPPED_STEPS=()
REQUIRED_CAPS=(cap_sys_admin cap_sys_chroot cap_setuid cap_setgid cap_net_admin cap_sys_ptrace)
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
  echo "WB_SANDBOX_BACKEND: ${WB_SANDBOX_BACKEND:-<unset>}"
  if command -v capsh >/dev/null 2>&1; then
    for cap in "${REQUIRED_CAPS[@]}"; do
      if capsh --has-b="$cap" >/dev/null 2>&1; then
        echo "$cap in bounding set: yes"
      else
        echo "$cap in bounding set: no"
      fi
    done
    capsh --print 2>&1 | sed -n '1,12p'
  else
    echo "capsh not available; cannot enumerate capability set"
  fi
  echo "WORK directory: $WORK"
}

check_identity() {
  [ "$(id -un)" = "user" ] || { echo "FAIL: inner checks must run as user 'user'"; return 1; }
  [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || { echo "FAIL: D-Bus session address is not set"; return 1; }
  [ "$HOME" = "/home/user" ] || { echo "FAIL: HOME is not /home/user"; return 1; }
  [ "$WB_SANDBOX_BACKEND" = "bwrap" ] || { echo "FAIL: WB_SANDBOX_BACKEND is not bwrap"; return 1; }
  echo "OK: identity and required environment variables"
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

check_sandbox_components() {
  local cli mode
  cli="$(find /opt/WorkBuddy/resources/app.asar.unpacked/cli/vendor/sandbox -type f -name sandbox-cli -print -quit 2>/dev/null || true)"
  [ -n "$cli" ] || { echo "FAIL: sandbox-cli not found"; return 1; }
  echo "OK: sandbox-cli $cli"
  "$cli" --version 2>&1 | sed -n '1p' || true
  mode="$(stat -c '%a' /usr/bin/bwrap 2>/dev/null || true)"
  [ "$mode" = "4755" ] || { echo "FAIL: /usr/bin/bwrap mode '$mode', expected 4755"; return 1; }
  echo "OK: /usr/bin/bwrap mode 4755"
}

run_bwrap_attempt() {
  local rc=0
  if bwrap --ro-bind / / -- /bin/echo BUBBLEWRAP_INNER_SMOKE_OK 2>&1 | tee -a "$LOG_FILE"; then
    rc=0
  else
    rc=$?
  fi
  echo "RESULT: inner bubblewrap exit code = $rc"
  if [ "$rc" -eq 0 ]; then
    echo "OK: inner bubblewrap sandbox launched"
    return 0
  fi
  local caps_available=1
  local cap
  if command -v capsh >/dev/null 2>&1; then
    for cap in "${REQUIRED_CAPS[@]}"; do
      capsh --has-b="$cap" >/dev/null 2>&1 || caps_available=0
    done
  else
    caps_available=0
  fi
  if [ "$caps_available" -eq 1 ]; then
    echo "FAIL: inner bubblewrap launch failed although all required capabilities are available"
    return 1
  fi
  echo "WARN: inner bubblewrap launch failed; capability context is classified by the root verifier"
  return 2
}

log "===== Inner user-space verification ====="
dump_environment | tee -a "$LOG_FILE"

run_step "inner_environment" check_identity
run_step "writable_user_paths" check_writable_dirs
run_step "user_commands" check_commands \
  bash env cat chmod chown stat install cp diff sed grep sort tee capsh \
  gcc g++ make meson ninja pkg-config \
  git curl wget jq rg tar xz gzip patch ssh node npm rsvg-convert bwrap firefox
run_step "user_command_versions" check_versions \
  gcc g++ make meson ninja pkg-config \
  git curl wget jq rg tar xz gzip bwrap firefox node npm rsvg-convert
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
run_step "firefox_version" check_firefox_version
run_step "sandbox_components" check_sandbox_components

CURRENT_STEP="inner_bubblewrap_attempt"
log "STEP START: $CURRENT_STEP"
if run_bwrap_attempt; then
  log "STEP PASS: $CURRENT_STEP"
  PASSED_STEPS+=("$CURRENT_STEP")
else
  rc=$?
  if [ "$rc" -eq 2 ]; then
    skip_step "$CURRENT_STEP" "runtime capability limitation; authoritative check is the post-build docker run --cap-add SYS_ADMIN"
  else
    log "STEP FAIL: $CURRENT_STEP (exit=$rc)"
    print_summary
    exit "$rc"
  fi
fi

log "===== Inner verification complete ====="
print_summary
log "OK: user-space verification finished"
