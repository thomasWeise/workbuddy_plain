#!/bin/bash -

# strict error handling
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"


inner="${1:-}"
if [ -n "$inner" ]; then
  log "'$inner' provided as inner script to execute inside dbus session."
else
  inner="/usr/local/bin/start_workbuddy.sh"
  log "We will use '$inner' as the default script for dbus sessions."
fi

log "Getting user ID for user 'user'."
USER_ID="$(id -u user)"
log "User ID for user 'user' is $USER_ID, now setting XDG_RUNTIME_DIR."
export XDG_RUNTIME_DIR=/run/user/$USER_ID
log "Set XDG_RUNTIME_DIR to $XDG_RUNTIME_DIR."

# Do not pin the gdk-pixbuf loader directory to a package-versioned path.
GDK_PIXBUF_MODULEDIR="$(find /usr/lib -type d -path '*/gdk-pixbuf-2.0/*/loaders' -print 2>/dev/null | sed -n '1p')"
if [ -n "$GDK_PIXBUF_MODULEDIR" ]; then
  export GDK_PIXBUF_MODULEDIR
  log "Detected GDK Pixbuf loaders at $GDK_PIXBUF_MODULEDIR."
fi

log "Making sure that the dbus-daemon can be started."
rm -f /run/dbus/pid

log "Launching dbus-daemon."
dbus-daemon --system --fork

# Each directory must be created and chowned separately: mkdir -p would also
# create the parent directories as root, leaving /home/user/.workbuddy/app
# unwritable for 'user' (WorkBuddy needs it for SingletonLock).
for dir in "/home/user/.workbuddy" "/home/user/.workbuddy/app" \
           "/home/user/.workbuddy/app/Crashpad" \
           "/home/user/.workbuddy/app/Crashpad/attachments"; do
  log "Making sure that '$dir' exists and is owned by user."
  mkdir -p "$dir"
  chown user:user "$dir"
done
chmod -R 777 "/home/user/.workbuddy/app/Crashpad"

# Re-assert the runtime aliases at every start.
# A persisted config volume or a previous WorkBuddy run can otherwise leave
# stale aliases pointing at the bundled runtimes instead of /home/user/venv
# and /home/user/nodeenv.
if [ -r /usr/local/bin/use_system_runtimes.sh ]; then
  log "Re-applying WorkBuddy runtime preparation."
  /bin/bash /usr/local/bin/use_system_runtimes.sh
fi

if [ -x /usr/local/bin/filesystem_watchdog.sh ]; then
  log "Starting filesystem watchdog."
  WORKSPACE_DIR="${WORKSPACE_DIR:-/workspace}" \
    /usr/local/bin/filesystem_watchdog.sh &
else
  log "Filesystem watchdog not found or not executable."
fi

# Patching is build-time only, so only the shared runtime helper is forwarded.
# BuildKit exports ARG values into the environment of every RUN step, so a
# build-time verification of this session would otherwise see the build-only
# patch directory.
# Drop it explicitly to keep build-only values out of the dbus session, no
# matter how the image or the build was configured.
log "Launching capability-free session with bwrap sandbox backend probe and executing '$inner'."
exec setpriv \
  --reuid=user --regid=user --init-groups \
  --inh-caps=-all --ambient-caps=-all \
  env -u WORKBUDDY_PATCHES_DIR \
      ENABLE_LINUX_SANDBOX_CLI="${ENABLE_LINUX_SANDBOX_CLI:-1}" \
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
      MAX_MCP_OUTPUT_TOKENS="${MAX_MCP_OUTPUT_TOKENS:-100000}" \
      WORKBUDDY_COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}" \
      GLYCIN_DISABLE_SANDBOX="${GLYCIN_DISABLE_SANDBOX:-i-know-the-risks}" \
      LIBGL_ALWAYS_SOFTWARE="${LIBGL_ALWAYS_SOFTWARE:-1}" \
      GALLIUM_DRIVER="${GALLIUM_DRIVER:-llvmpipe}" \
      MESA_LOADER_DRIVER_OVERRIDE="${MESA_LOADER_DRIVER_OVERRIDE:-swrast}" \
      dbus-run-session -- "$inner"
