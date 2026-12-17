#!/bin/bash -

# strict error handling
set -o pipefail  # trace ERR through pipes
set -o errtrace  # trace ERR through 'time command' and other functions
set -o nounset   # set -u : exit the script if you try to use an uninitialized variable
set -o errexit   # set -e : exit the script if any statement returns a non-true return value


inner="${1:-}"
if [ -n "$inner" ]; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): '$inner' provided as inner script to execute inside dbus session."
else
  inner="/usr/local/bin/start_workbuddy.sh"
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): We will use '$inner' as the default script for dbus sessions."
fi

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Getting user ID for user 'user'."
USER_ID="$(id -u user)"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): User ID for user 'user' is $USER_ID, now setting XDG_RUNTIME_DIR."
export XDG_RUNTIME_DIR=/run/user/$USER_ID
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Set XDG_RUNTIME_DIR to $XDG_RUNTIME_DIR."

# Do not pin the gdk-pixbuf loader directory to a package-versioned path.
GDK_PIXBUF_MODULEDIR="$(find /usr/lib -type d -path '*/gdk-pixbuf-2.0/*/loaders' -print 2>/dev/null | sed -n '1p')"
if [ -n "$GDK_PIXBUF_MODULEDIR" ]; then
  export GDK_PIXBUF_MODULEDIR
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Detected GDK Pixbuf loaders at $GDK_PIXBUF_MODULEDIR."
fi

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Making sure that the dbus-daemon can be started."
rm -f /run/dbus/pid

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Launching dbus-daemon."
dbus-daemon --system --fork

# Each directory must be created and chowned separately: mkdir -p would also
# create the parent directories as root, leaving /home/user/.workbuddy/app
# unwritable for 'user' (WorkBuddy needs it for SingletonLock).
for dir in "/home/user/.workbuddy" "/home/user/.workbuddy/app" \
           "/home/user/.workbuddy/app/Crashpad" \
           "/home/user/.workbuddy/app/Crashpad/attachments"; do
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Making sure that '$dir' exists and is owned by user."
  mkdir -p "$dir"
  chown user:user "$dir"
done
chmod -R 777 "/home/user/.workbuddy/app/Crashpad"

# Re-assert the runtime aliases at every start.
# A persisted config volume or a previous WorkBuddy run can otherwise leave
# stale aliases pointing at the bundled runtimes instead of /home/user/venv
# and /home/user/nodeenv.
if [ -r /usr/local/bin/use_system_runtimes.sh ]; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Re-applying WorkBuddy runtime preparation."
  /bin/bash /usr/local/bin/use_system_runtimes.sh
fi

if [ -x /usr/local/bin/filesystem_watchdog.sh ]; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Starting filesystem watchdog."
  WORKSPACE_DIR="${WORKSPACE_DIR:-/workspace}" \
    /usr/local/bin/filesystem_watchdog.sh &
else
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Filesystem watchdog not found or not executable."
fi

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Launching capability-free session with bwrap sandbox backend probe and executing '$inner'."
exec setpriv \
  --reuid=user --regid=user --init-groups \
  --inh-caps=-all --ambient-caps=-all \
  env ENABLE_LINUX_SANDBOX_CLI="${ENABLE_LINUX_SANDBOX_CLI:-1}" \
      WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI="${WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI:-1}" \
      WB_SANDBOX_BACKEND="${WB_SANDBOX_BACKEND:-bwrap}" \
      HOME=/home/user \
      USER=user \
      LOGNAME=user \
      SHELL=/bin/bash \
      XDG_RUNTIME_DIR="/run/user/$USER_ID" \
      GDK_PIXBUF_MODULEDIR="${GDK_PIXBUF_MODULEDIR:-}" \
      VIRTUAL_ENV="${VIRTUAL_ENV:-/home/user/venv}" \
      NPM_CONFIG_PREFIX="${NPM_CONFIG_PREFIX:-/home/user/nodeenv}" \
      NODE_PATH="${NODE_PATH:-/home/user/nodeenv/lib/node_modules}" \
      NO_PROXY="${NO_PROXY:-localhost,127.0.0.1,::1}" \
      no_proxy="${no_proxy:-localhost,127.0.0.1,::1}" \
      GLYCIN_DISABLE_SANDBOX="${GLYCIN_DISABLE_SANDBOX:-i-know-the-risks}" \
      LIBGL_ALWAYS_SOFTWARE="${LIBGL_ALWAYS_SOFTWARE:-1}" \
      GALLIUM_DRIVER="${GALLIUM_DRIVER:-llvmpipe}" \
      MESA_LOADER_DRIVER_OVERRIDE="${MESA_LOADER_DRIVER_OVERRIDE:-swrast}" \
      dbus-run-session -- "$inner"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Session has terminated."
