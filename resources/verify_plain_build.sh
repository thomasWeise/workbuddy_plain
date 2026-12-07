#!/usr/bin/env bash

# Build-time verification orchestrator for workbuddy_plain.
# Runs as root at the very end of the plain Dockerfile, after version dumps.
# No build arguments are required; the script auto-detects its environment.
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

skip_step() {
  local name="$1"
  shift
  log "STEP SKIP: $name -- $*"
  SKIPPED_STEPS+=("$name")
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
  setpriv su dbus-daemon dbus-run-session capsh \
  gcc g++ make meson ninja pkg-config \
  git curl wget jq rg tar xz gzip patch ssh node npm \
  rsvg-convert firefox bwrap

run_step "required_packages" check_packages \
  build-essential gcc g++ make libc6-dev meson ninja-build pkg-config libcap-dev \
  git curl wget jq ripgrep xz-utils patch openssh-client \
  librsvg2-2 librsvg2-common librsvg2-bin dbus dbus-x11

run_step "workbuddy_package" check_packages workbuddy

run_step "required_paths" check_paths \
  /opt/WorkBuddy/workbuddy \
  /opt/firefox/firefox \
  /usr/local/bin/start_session.sh \
  /usr/local/bin/start_workbuddy.sh \
  "$VERSION_REPORT"

run_step "setuid_modes" check_modes \
  /usr/bin/bwrap 4755 \
  /opt/WorkBuddy/chrome-sandbox 4755

run_step "version_report" bash -c '
  report="/home/user/workbuddy_plain_versions.md"
  if [ ! -s "$report" ]; then
    echo "FAIL: version report missing or empty: $report"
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

CURRENT_STEP="capability_detection"
log "STEP START: $CURRENT_STEP"
capsh --print 2>&1 | tee -a "$LOG_FILE" || true
REQUIRED_CAPS=(cap_sys_admin cap_sys_chroot cap_setuid cap_setgid cap_net_admin cap_sys_ptrace)
BWRAP_CAPS_AVAILABLE=1
for cap in "${REQUIRED_CAPS[@]}"; do
  if capsh --has-b="$cap" >/dev/null 2>&1; then
    log "OK: $cap in bounding set"
  else
    log "WARN: $cap missing from bounding set"
    BWRAP_CAPS_AVAILABLE=0
  fi
done
log "OK: Bubblewrap-required capabilities available = $BWRAP_CAPS_AVAILABLE"
log "STEP PASS: $CURRENT_STEP"
PASSED_STEPS+=("$CURRENT_STEP")

CURRENT_STEP="direct_bubblewrap_attempt"
log "STEP START: $CURRENT_STEP"
BWRAP_RC=0
if setpriv --reuid=user --regid=user --init-groups \
  env HOME=/home/user USER=user LOGNAME=user SHELL=/bin/bash \
      WB_SANDBOX_BACKEND=bwrap \
  bwrap --ro-bind / / -- /bin/echo BUBBLEWRAP_BUILD_SMOKE_OK 2>&1 | tee -a "$LOG_FILE"; then
  BWRAP_RC=0
else
  BWRAP_RC=$?
fi
log "RESULT: direct bubblewrap exit code = $BWRAP_RC"
if [ "$BWRAP_RC" -eq 0 ]; then
  log "STEP PASS: $CURRENT_STEP"
  PASSED_STEPS+=("$CURRENT_STEP")
elif [ "$BWRAP_CAPS_AVAILABLE" -eq 0 ]; then
  skip_step "$CURRENT_STEP" "Bubblewrap-required capabilities are absent in this build environment; full runtime sandbox verification requires docker run --cap-add SYS_ADMIN --cap-add NET_ADMIN --cap-add SYS_PTRACE"
else
  log "STEP FAIL: $CURRENT_STEP (bubblewrap failed although all required capabilities are available)"
  print_summary
  exit "$BWRAP_RC"
fi

if [ "$BWRAP_CAPS_AVAILABLE" -eq 1 ]; then
  run_step "full_start_session" /usr/local/bin/start_session.sh "$INNER"
else
  skip_step "full_start_session" "Bubblewrap-required capabilities are absent; start_session.sh requires the runtime capability handoff"
fi

run_step "build_safe_session" \
  setpriv --reuid=user --regid=user --init-groups \
  env HOME=/home/user \
      USER=user \
      LOGNAME=user \
      SHELL=/bin/bash \
      PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      XDG_RUNTIME_DIR="/run/user/$USER_ID" \
      DISPLAY=:99 \
      XAUTHORITY=/dev/null \
      GLYCIN_DISABLE_SANDBOX=i-know-the-risks \
      LIBGL_ALWAYS_SOFTWARE=1 \
      GALLIUM_DRIVER=llvmpipe \
      MESA_LOADER_DRIVER_OVERRIDE=swrast \
      WB_SANDBOX_BACKEND=bwrap \
      dbus-run-session -- /bin/bash "$INNER"

log "===== Verification complete ====="
print_summary
log "OK: workbuddy_plain build-time verification finished"
