#!/bin/bash -

# strict error handling
set -o pipefail  # trace ERR through pipes
set -o errtrace  # trace ERR through 'time command' and other functions
set -o nounset   # set -u : exit the script if you try to use an uninitialized variable
set -o errexit   # set -e : exit the script if any statement returns a non-true return value

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Printing some diagnostics."
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): The current user is '$(id -un)', which should be 'user'."

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Current capabilities (capsh 'Current:'; the process effective set) are '$(/usr/sbin/capsh --print | grep -m1 '^Current:' || true)'.
Expected: cap_sys_admin, cap_sys_chroot, cap_net_admin, cap_setuid, cap_setgid, cap_sys_ptrace plus cap_chown, cap_dac_override, cap_fowner, cap_fsetid, cap_kill, cap_setpcap, cap_net_bind_service, cap_net_raw, cap_mknod, cap_audit_write and cap_setfcap."

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Ambient capabilities (capsh 'Ambient set') are '$(/usr/sbin/capsh --print | grep -m1 '^Ambient set' || true)'.
Expected: the same list, including cap_sys_admin, cap_sys_chroot, cap_net_admin, cap_setuid, cap_setgid and cap_sys_ptrace; an empty 'Ambient set =' means the setpriv --ambient-caps handoff in start_session.sh failed."

/usr/sbin/capsh --has-a=cap_sys_admin || echo "WARNING: cap_sys_admin not ambient."

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): The PATH='$PATH'."

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): XDG_RUNTIME_DIR is '$XDG_RUNTIME_DIR'.
It should be '/run/user/1001'."

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WB_SANDBOX_BACKEND='$WB_SANDBOX_BACKEND'."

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
"/opt/WorkBuddy/workbuddy" --disable-gpu --ozone-platform=x11 --disable-dev-shm-usage --disable-crash-reporter

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WorkBuddy has terminated."
