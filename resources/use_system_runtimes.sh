#!/usr/bin/env bash

# Build-time helper: make WorkBuddy's "managed" Python and Node runtimes use
# the versions installed by apt instead of the ~596 MB runtimes bundled in the
# WorkBuddy deb. WorkBuddy itself stores version aliases as symlinks below
# /home/user/.workbuddy/binaries, so we only have to retarget those aliases and
# the bundled runtime roots they point at.
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

[ "$(id -u)" -eq 0 ] || {
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): ERROR: use_system_runtimes.sh must run as root." >&2
  exit 1
}

ensure_link() {
  local target="$1" link="$2"
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$target" ]; then
    return 0
  fi
  rm -rf "$link"
  ln -s "$target" "$link"
}

PYTHON_VERSION="$(python3 -c 'import sys; print(".".join(str(x) for x in sys.version_info[:3]))')"
NODE_VERSION="$(node --version | sed 's/^v//')"
BUNDLED="/opt/WorkBuddy/resources/runtime"
PY_ROOT="/opt/workbuddy-system-runtime/python"
NODE_ROOT="/opt/workbuddy-system-runtime/node"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Using system Python $PYTHON_VERSION and Node $NODE_VERSION for WorkBuddy."

# Build synthetic runtime roots with the layout WorkBuddy expects:
# <root>/bin, <root>/lib, <root>/include, and <root>/share.
mkdir -p "$PY_ROOT" "$NODE_ROOT/lib"
ensure_link /usr/bin "$PY_ROOT/bin"
ensure_link /usr/lib "$PY_ROOT/lib"
ensure_link /usr/include "$PY_ROOT/include"
ensure_link /usr/share "$PY_ROOT/share"
ensure_link /usr/bin "$NODE_ROOT/bin"
ensure_link /usr/share/nodejs "$NODE_ROOT/lib/node_modules"
ensure_link /usr/include/node "$NODE_ROOT/include"
ensure_link /usr/share/nodejs "$NODE_ROOT/share"

# Retarget the bundled runtime roots. They used to be real directories holding
# older Python and Node versions; they are now symlinks to the system runtimes.
mkdir -p "$BUNDLED"
ensure_link "$PY_ROOT" "$BUNDLED/python"
ensure_link "$NODE_ROOT" "$BUNDLED/node"

# Correct the version aliases. A persisted config volume otherwise keeps the
# stale version labels, which makes WorkBuddy inject wrong PATH entries.
for entry in "python:$PYTHON_VERSION" "node:$NODE_VERSION"; do
  kind="${entry%%:*}"
  version="${entry##*:}"
  dir="/home/user/.workbuddy/binaries/$kind/versions"
  install -d -o user -g user -m 0755 "$dir"
  ensure_link "$BUNDLED/$kind" "$dir/$version"
  for old in "$dir"/*; do
    [ -L "$old" ] || continue
    ensure_link "$BUNDLED/$kind" "$old"
  done
  printf '%s' "$version" > "$dir/current"
  chown user:user "$dir/current"
  chmod 0644 "$dir/current"
done

# WorkBuddy expects a managed default venv with python, python3, and pip.
# Keep the real environment at $VIRTUAL_ENV so downstream images can add
# packages there, and make WorkBuddy's managed path a symlink to it.
VENV="${VIRTUAL_ENV:-/home/user/venv}"
if [ ! -x "$VENV/bin/python3" ] || ! "$VENV/bin/python3" -c 'import pip' >/dev/null 2>&1; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Creating $VENV."
  rm -rf "$VENV"
  python3 -m venv "$VENV"
fi
chown -R user:user "$VENV"
install -d -o user -g user -m 0755 "/home/user/.workbuddy/binaries/python/envs"
MANAGED_VENV="/home/user/.workbuddy/binaries/python/envs/default"
ensure_link "$VENV" "$MANAGED_VENV"
chown -h user:user "$MANAGED_VENV"

# WorkBuddy injects these directories into PATH; create them so the entries
# are not dead. They are allowed to stay empty.
install -d -o user -g user -m 0755 "/home/user/.workbuddy/binaries/node/cli-connector-packages/bin"
install -d -o user -g user -m 0755 /home/user/.workbuddy/external-packages/pdf-cli

# The active Node shim is missing two broker files that exist in the bundled
# agent-harness copy. Copy them so brokered filesystem policy can load.
SHIM_ACTIVE="/opt/WorkBuddy/resources/app.asar.unpacked/cli/vendor/sandbox-center-runtime-kit/shim"
SHIM_HARNESS="/opt/WorkBuddy/resources/app.asar.unpacked/node_modules/@genie/agent-harness/cli/vendor/sandbox-center-runtime-kit/shim"
for file in node-brokered-fs-shim.cjs broker-ipc-client.cjs; do
  if [ -f "$SHIM_HARNESS/$file" ] && [ ! -f "$SHIM_ACTIVE/$file" ]; then
    install -m 0644 "$SHIM_HARNESS/$file" "$SHIM_ACTIVE/$file"
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Installed missing broker shim file $file."
  fi
done

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WorkBuddy runtime preparation complete."
