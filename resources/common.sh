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

# Resolve the purelib directory of the active Python virtual environment.
# An optional argument overrides the interpreter path ${VIRTUAL_ENV}/bin/python3.
venv_site() {
  local python_bin="${1:-${VIRTUAL_ENV:-}/bin/python3}"
  [ -n "${VIRTUAL_ENV:-}" ] || fail "VIRTUAL_ENV is not set"
  [ -x "$python_bin" ] || fail "venv python3 not found at $python_bin"
  "$python_bin" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])'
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

# Clone a GitHub repository with shallow depth, proxy fallback and verification.
# The first positional argument is the bare upstream URL.
# The optional second positional argument is the target directory.
# If the target is omitted, it is derived from the last path segment of the URL.
# Options are --branch BRANCH, --expect REL_PATH (repeatable) and --label LABEL.
# When GITHUB_PROXY is non-empty and the URL points at github.com, try the
# proxied URL first and fall back to the direct URL on failure.
# Non-GitHub URLs are cloned directly without applying GITHUB_PROXY.
# Verification checks that TARGET/.git exists and every expected file is non-empty.
# Only a target created by this helper is removed between attempts.
git_clone() {
  local url="${1:-}"
  if [ -z "$url" ]; then
    fail "git_clone requires a repository URL"
  fi
  shift

  local target=""
  local branch=""
  local label=""
  local expected=()
  local opt
  while [ "$#" -gt 0 ]; do
    opt="$1"
    shift
    case "$opt" in
      --branch)
        [ "$#" -gt 0 ] || fail "git_clone: --branch requires a value"
        branch="$1"
        shift
        ;;
      --expect)
        [ "$#" -gt 0 ] || fail "git_clone: --expect requires a value"
        expected+=("$1")
        shift
        ;;
      --label)
        [ "$#" -gt 0 ] || fail "git_clone: --label requires a value"
        label="$1"
        shift
        ;;
      --*)
        fail "git_clone: unknown option '$opt'"
        ;;
      *)
        [ -z "$target" ] || fail "git_clone: unexpected positional argument '$opt'"
        target="$opt"
        ;;
    esac
  done

  if [ -z "$target" ]; then
    local derived="$url"
    while [ "${derived%/}" != "$derived" ]; do
      derived="${derived%/}"
    done
    derived="${derived%.git}"
    target="${derived##*/}"
  fi
  [ -n "$target" ] && [ "$target" != "." ] && [ "$target" != "/" ] \
    || fail "git_clone: cannot determine a safe target directory from '$url'"
  [ ! -e "$target" ] && [ ! -L "$target" ] \
    || fail "git_clone: target already exists: '$target'"
  label="${label:-$target}"

  local candidates=()
  if [ -n "${GITHUB_PROXY:-}" ]; then
    case "$url" in
      *github.com*)
        case "$url" in
          "${GITHUB_PROXY}"*) ;;
          *) candidates+=("$(github_proxy_url "$url")") ;;
        esac
        ;;
    esac
  fi
  candidates+=("$url")

  local clone_args=(--depth 1)
  if [ -n "$branch" ]; then
    clone_args+=(--branch "$branch")
  fi

  local ok=0
  local candidate
  local attempt=0
  local created=no
  local missing=""
  local expected_path
  for candidate in "${candidates[@]}"; do
    attempt=$((attempt + 1))
    log "git_clone ($label): attempt ${attempt}/${#candidates[@]} from '$candidate' into '$target'."
    if GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1000 \
        -c http.lowSpeedTime=30 clone "${clone_args[@]}" "$candidate" "$target"; then
      created=yes
      if [ -d "${target}/.git" ]; then
        missing=""
        if [ "${#expected[@]}" -gt 0 ]; then
          for expected_path in "${expected[@]}"; do
            if [ ! -s "${target}/${expected_path}" ]; then
              missing="$expected_path"
              break
            fi
          done
        fi
        if [ -z "$missing" ]; then
          ok=1
          break
        fi
        log "git_clone ($label): clone succeeded but expected file '$missing' is missing in '$target'."
      else
        log "git_clone ($label): clone succeeded but '${target}/.git' is missing."
      fi
    else
      log "git_clone ($label): clone failed from '$candidate'."
    fi
    if [ "$created" = "yes" ]; then
      rm -rf -- "$target" || fail "git_clone: cannot remove incomplete target '$target'"
      created=no
    fi
  done
  [ "$ok" -eq 1 ] || fail "git_clone ($label): could not clone '$url' into '$target'"
  log "git_clone ($label): cloned '$url' into '$target'."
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
