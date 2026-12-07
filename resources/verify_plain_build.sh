#!/usr/bin/env bash

# Build-time verification orchestrator for workbuddy_plain.
# Runs as root at the very end of the plain Dockerfile, after version dumps.
# The WorkBuddy Linux CLI sandbox uses the bwrap backend; in this container
# bwrap user namespaces are unavailable, so WorkBuddy degrades to seccomp-only.
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

LOG_FILE="/tmp/workbuddy_plain_verification.log"
FINAL_LOG="/home/user/workbuddy_plain_verification.log"
INNER="/tmp/verify_plain_inner.sh"
VERSION_REPORT="/home/user/workbuddy_plain_versions.md"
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

finalize_log() {
  local rc=$?
  cp "$LOG_FILE" "$FINAL_LOG" >/dev/null 2>&1 || true
  chown user:user "$FINAL_LOG" >/dev/null 2>&1 || true
  chmod 0644 "$FINAL_LOG" >/dev/null 2>&1 || true
  return "$rc"
}

on_err() {
  local rc=$?
  log "FAIL: unexpected error in step '$CURRENT_STEP' (exit=$rc, line=$LINENO, command=$BASH_COMMAND)"
  print_summary
  return "$rc"
}

trap on_err ERR
trap finalize_log EXIT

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

check_commands() {
  local cmd path
  for cmd in "$@"; do
    if path="$(command -v "$cmd" 2>/dev/null)"; then
      log "  COMMAND OK: $cmd -> $path"
    else
      log "  COMMAND FAIL: $cmd not found"
      return 1
    fi
  done
}

check_packages() {
  local pkg version
  for pkg in "$@"; do
    version="$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || true)"
    if [ -n "$version" ]; then
      log "  PACKAGE OK: $pkg $version"
    else
      log "  PACKAGE FAIL: $pkg not installed"
      return 1
    fi
  done
}

check_paths() {
  local path
  for path in "$@"; do
    if [ -e "$path" ]; then
      log "  PATH OK: $path"
    else
      log "  PATH FAIL: $path missing"
      return 1
    fi
  done
}

check_modes() {
  local path expected actual
  while [ "$#" -ge 2 ]; do
    path="$1"
    expected="$2"
    shift 2
    actual="$(stat -c '%a' "$path" 2>/dev/null || true)"
    if [ "$actual" = "$expected" ]; then
      log "  MODE OK: $path = $actual"
    else
      log "  MODE FAIL: $path = '${actual:-missing}', expected '$expected'"
      return 1
    fi
  done
}

dump_file() {
  local label="$1"
  local path="$2"
  log "FILE DUMP START: $label ($path)"
  if [ -r "$path" ]; then
    sed -n '1,400p' "$path" | tee -a "$LOG_FILE"
    log "FILE DUMP END: $label"
  else
    log "FILE DUMP FAIL: $label is not readable"
    return 1
  fi
}

[ "$(id -u)" -eq 0 ] || { log "FAIL: verify_plain_build.sh must run as root"; exit 1; }
[ -f "$INNER" ] || { log "FAIL: inner verification script not found at $INNER"; exit 1; }

log "===== Build-time verification of workbuddy_plain ====="
log "User: $(id)"
log "Inner script: $INNER"
log "Log file: $LOG_FILE"
log "Final log: $FINAL_LOG"
log "Version report: $VERSION_REPORT"

run_step "static_commands" check_commands \
  bash env cat chmod chown stat install cp diff sed grep sort tee \
  setpriv su dbus-daemon dbus-run-session capsh bwrap python3 \
  git curl wget jq rg tar xz gzip patch ssh node npm \
  rsvg-convert firefox

run_step "required_packages" check_packages \
  python3 bubblewrap git curl wget jq ripgrep xz-utils patch openssh-client \
  librsvg2-2 librsvg2-common librsvg2-bin dbus dbus-x11

run_step "workbuddy_package" check_packages workbuddy

run_step "required_paths" check_paths \
  /opt/WorkBuddy/workbuddy \
  /opt/firefox/firefox \
  /usr/local/bin/start_session.sh \
  /usr/local/bin/start_workbuddy.sh \
  "$VERSION_REPORT"

run_step "privilege_modes" check_modes \
  /opt/WorkBuddy/chrome-sandbox 4755

run_step "bubblewrap_unprivileged_backend" bash -c '
  if [ ! -e /usr/bin/bwrap ]; then
    echo "FAIL: /usr/bin/bwrap is missing"
    exit 1
  fi
  mode="$(stat -c "%a" /usr/bin/bwrap 2>/dev/null || true)"
  echo "Bubblewrap binary present as sandbox backend probe, mode $mode"
  [ "$mode" != "4755" ] || {
    echo "FAIL: /usr/bin/bwrap is setuid root"
    exit 1
  }
  bwrap --version || {
    echo "FAIL: bwrap --version"
    exit 1
  }
  echo "OK: /usr/bin/bwrap is unprivileged and selectable as sandbox backend"
'

run_step "version_report" bash -c '
  report="/home/user/workbuddy_plain_versions.txt"
  if [ ! -s "$report" ]; then
    report="/home/user/workbuddy_plain_versions.md"
  fi
  if [ ! -s "$report" ]; then
    echo "FAIL: version report missing or empty"
    exit 1
  fi
  echo "OK: version report has $(wc -l < "$report") lines"
'

run_step "version_report_dump" dump_file "plain version report" "$VERSION_REPORT"

CURRENT_STEP="user_runtime_preparation"
log "STEP START: $CURRENT_STEP"
USER_ID="$(id -u user)"
install -d -o user -g user -m 0700 "/run/user/$USER_ID"
log "OK: /run/user/$USER_ID prepared"
install -d -o user -g user -m 0755 /home/user/.workbuddy /home/user/WorkBuddy
log "OK: /home/user/.workbuddy and /home/user/WorkBuddy prepared"
rm -f /run/dbus/pid
if dbus-daemon --system --fork; then
  log "OK: system D-Bus daemon started"
else
  log "WARN: system D-Bus daemon could not be started; session D-Bus will still be tested"
fi
log "STEP PASS: $CURRENT_STEP"
PASSED_STEPS+=("$CURRENT_STEP")

CURRENT_STEP="capability_diagnostic"
log "STEP START: $CURRENT_STEP"
capsh --print 2>&1 | tee -a "$LOG_FILE" || true
log "OK: capability diagnostic recorded"
log "STEP PASS: $CURRENT_STEP"
PASSED_STEPS+=("$CURRENT_STEP")

run_step "full_start_session" /usr/local/bin/start_session.sh "$INNER"

log "===== Verification complete ====="
print_summary
log "OK: workbuddy_plain build-time verification finished"
