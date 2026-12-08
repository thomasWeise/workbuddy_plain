#!/bin/bash -

# strict error handling
set -o pipefail  # trace ERR through pipes
set -o errtrace  # trace ERR through 'time command' and other functions
set -o nounset   # set -u : exit the script if you try to use an uninitialized variable
set -o errexit   # set -e : exit the script if any statement returns a non-true return value

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Printing some diagnostics."
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): The current user is '$(id -un)', which should be 'user'."

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): ENABLE_LINUX_SANDBOX_CLI='${ENABLE_LINUX_SANDBOX_CLI:-<unset>}'."
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI='${WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI:-<unset>}'."

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): The PATH='$PATH'."

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): XDG_RUNTIME_DIR is '$XDG_RUNTIME_DIR'.
It should be '/run/user/1001'."

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Launching dunst in parallel."
nohup dunst > /dev/null 2>&1 &

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Making desktop sessions (1)."
ping_portal_desktop() {
  dbus-send --session \
    --dest=org.freedesktop.portal.Desktop \
    --type=method_call --print-reply \
    /org/freedesktop/portal/desktop \
    org.freedesktop.DBus.Peer.Ping
}

if ping_portal_desktop; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Portal ping succeeded."
else
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Portal ping failed, retrying once."
  sleep 1
  if ping_portal_desktop; then
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Portal ping succeeded on retry."
  else
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Warning: org.freedesktop.portal.Desktop is not available."
  fi
fi

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Making desktop sessions (2)."
ping_gtk_portal() {
  dbus-send --session \
    --dest=org.freedesktop.impl.portal.desktop.gtk \
    --type=method_call --print-reply \
    /org/freedesktop/impl/portal/desktop/gtk \
    org.freedesktop.DBus.Peer.Ping
}

if ping_gtk_portal; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): GTK portal ping succeeded."
else
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): GTK portal ping failed, retrying once."
  sleep 1
  if ping_gtk_portal; then
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): GTK portal ping succeeded on retry."
  else
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Warning: org.freedesktop.impl.portal.desktop.gtk is not available."
  fi
fi

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Launching WorkBuddy."
"/opt/WorkBuddy/workbuddy" --no-sandbox --disable-gpu --ozone-platform=x11 --disable-dev-shm-usage --disable-crash-reporter

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WorkBuddy has terminated."
