#!/bin/bash -

# strict error handling
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

has_all_permissions() {
  local mode="$1"
  local mode_num

  case "$mode" in
    *[!0-7]*) return 1 ;;
  esac

  mode_num=$((8#$mode))
  (( (mode_num & 8#777) == 8#777 ))
}

fix_permissions() {
  local p="$1"
  local before after

  case "$p" in
    "$WS"|"$WS"/*) ;;
    *) return 0 ;;
  esac

  # Do not follow symlinks: chmod on a symlink can affect its target outside WS.
  [ -e "$p" ] || return 0
  [ -L "$p" ] && return 0

  before="$(stat -c '%a' -- "$p" 2>/dev/null)" || return 0
  if has_all_permissions "$before"; then
    return 0
  fi

  if ! chmod a+rwx -- "$p" 2>/dev/null; then
    log "Failed to change permissions on '$p' (mode was $before)."
    return 0
  fi

  after="$(stat -c '%a' -- "$p" 2>/dev/null)" || return 0
  if [ "$before" != "$after" ]; then
    log "Changed permissions on '$p': $before -> $after."
  fi
}

fix_tree() {
  local root="$1"

  case "$root" in
    "$WS"|"$WS"/*) ;;
    *) return 0 ;;
  esac

  [ -e "$root" ] || return 0
  [ -L "$root" ] && return 0

  if [ -d "$root" ]; then
    find -P "$root" -print0 2>/dev/null | while IFS= read -r -d '' p; do
      fix_permissions "$p"
    done || true
  else
    fix_permissions "$root"
  fi
}

log "Welcome to the filesystem watchdog script."

WS="${WORKSPACE_DIR:-/workspace}"
log "All files created by WorkBuddy in '$WS' will be readable, writable, and executable by anyone outside of the container as well."

if [ ! -d "$WS" ] || [ -L "$WS" ]; then
  log "Workspace '$WS' is missing or is a symlink. Exiting."
  exit 1
fi

if ! command -v inotifywait >/dev/null 2>&1; then
  log "inotifywait is not installed; only the initial permission pass will be performed."
  fix_tree "$WS"
  exit 0
fi

log "Initial permission pass on '$WS'."
fix_tree "$WS"

log "Watching '$WS' for new files, moved-in files, writes, and permission changes."
inotify_help="$(inotifywait --help 2>&1 || true)"
case "$inotify_help" in
  *--null*)
    inotifywait -m -r -0 \
      -e create -e moved_to -e close_write -e attrib \
      --format '%w%f' "$WS" |
    while IFS= read -r -d '' p; do
      fix_tree "$p"
    done
    ;;
  *)
    inotifywait -m -r \
      -e create -e moved_to -e close_write -e attrib \
      --format '%w%f' "$WS" |
    while IFS= read -r p; do
      fix_tree "$p"
    done
    ;;
esac

log "The watchdog script was started successfully."
