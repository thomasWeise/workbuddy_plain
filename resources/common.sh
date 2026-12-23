#!/usr/bin/env bash
# Shared helpers for workbuddy_plain and derived images.
# Source this file at the top of a build, runtime, or verification script.
# It enables strict mode and provides standard logging, fail-fast errors, and
# verifier step-reporting helpers.
# New sentences in comments start on new lines.

set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

ts() {
  date +'%0Y-%0m-%0d %0R:%0S'
}

log() {
  echo "$(ts): $*"
}

fail() {
  echo "$(ts): FAIL: $*" >&2
  exit 1
}

venv_site() {
  [ -n "${VIRTUAL_ENV:-}" ] || fail "VIRTUAL_ENV is not set"
  [ -x "${VIRTUAL_ENV}/bin/python3" ] \
    || fail "venv python3 not found at ${VIRTUAL_ENV}/bin/python3"
  "${VIRTUAL_ENV}/bin/python3" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])'
}

require_writable() {
  local path="$1"
  [ -f "$path" ] || fail "target file does not exist: '$path'"
  [ -w "$path" ] \
    || fail "target file is not writable with current permissions: '$path'"
}

assert_missing() {
  local path
  for path in "$@"; do
    [ ! -e "$path" ] && [ ! -L "$path" ] || \
      fail "replacement target already exists: $path"
  done
}

github_proxy_url() {
  local url="$1"
  printf '%s%s\n' "${GITHUB_PROXY:-}" "$url"
}

# Step-reporting helpers shared by the build and inner verifier scripts.
# Callers initialize CURRENT_STEP, PASSED_STEPS and SKIPPED_STEPS.
CURRENT_STEP="startup"
PASSED_STEPS=()
SKIPPED_STEPS=()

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

run_step() {
  local name="$1"
  shift
  CURRENT_STEP="$name"
  log "STEP START: $name"
  local rc=0
  if "$@" 2>&1; then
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
