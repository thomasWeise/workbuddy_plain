#!/bin/bash -

# strict error handling
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

log "Printing some diagnostics."
log "The current user is '$(id -un)', which should be 'user'."

log "ENABLE_LINUX_SANDBOX_CLI='${ENABLE_LINUX_SANDBOX_CLI:-<unset>}'."
log "WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI='${WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI:-<unset>}'."

log "The PATH='$PATH'."

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
log "XDG_RUNTIME_DIR is '$XDG_RUNTIME_DIR'.
It should be '/run/user/1001'."

log "Launching dunst in parallel."
nohup dunst > /dev/null 2>&1 &

log "Making desktop sessions (1)."
ping_portal_desktop() {
  dbus-send --session \
    --dest=org.freedesktop.portal.Desktop \
    --type=method_call --print-reply \
    /org/freedesktop/portal/desktop \
    org.freedesktop.DBus.Peer.Ping
}

if ping_portal_desktop; then
  log "Portal ping succeeded."
else
  log "Portal ping failed, retrying once."
  sleep 1
  if ping_portal_desktop; then
    log "Portal ping succeeded on retry."
  else
    log "Warning: org.freedesktop.portal.Desktop is not available."
  fi
fi

log "Making desktop sessions (2)."
ping_gtk_portal() {
  dbus-send --session \
    --dest=org.freedesktop.impl.portal.desktop.gtk \
    --type=method_call --print-reply \
    /org/freedesktop/impl/portal/desktop/gtk \
    org.freedesktop.DBus.Peer.Ping
}

if ping_gtk_portal; then
  log "GTK portal ping succeeded."
else
  log "GTK portal ping failed, retrying once."
  sleep 1
  if ping_gtk_portal; then
    log "GTK portal ping succeeded on retry."
  else
    log "Warning: org.freedesktop.impl.portal.desktop.gtk is not available."
  fi
fi

log "Launching WorkBuddy."
"/opt/WorkBuddy/workbuddy" --no-sandbox --disable-gpu --ozone-platform=x11 --disable-dev-shm-usage --disable-crash-reporter

log "WorkBuddy has terminated."
