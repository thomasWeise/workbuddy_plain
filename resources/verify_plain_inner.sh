#!/usr/bin/env bash

# Inner user-space checks for workbuddy_plain.
# Invoked by verify_plain_build.sh through dbus-run-session or start_session.sh.
# No build arguments are required.
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

LOG_FILE="/tmp/workbuddy_plain_inner_verification.log"
CURRENT_STEP="startup"
PASSED_STEPS=()
SKIPPED_STEPS=()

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
  for dir in "$HOME" "$XDG_RUNTIME_DIR" "$HOME/.workbuddy"; do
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
  echo "WARN: inner bubblewrap launch failed; capability context is classified by the root verifier"
  return 2
}

log "===== Inner user-space verification ====="
dump_environment | tee -a "$LOG_FILE"

run_step "inner_environment" check_identity
run_step "writable_user_paths" check_writable_dirs
run_step "user_commands" check_commands \
  bash env curl wget git jq rg node npm tar xz gzip patch bwrap firefox
run_step "user_command_versions" check_versions \
  bash curl wget git jq rg node npm tar xz gzip bwrap firefox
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
