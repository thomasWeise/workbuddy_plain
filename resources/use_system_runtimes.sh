#!/usr/bin/env bash

# Build-time and session-time helper: make WorkBuddy's "managed" Python and
# Node runtimes use the system installations and the shared virtual environment
# instead of the ~596 MB runtimes bundled in the WorkBuddy deb.
#
# WorkBuddy prepends <config>/binaries/<kind>/versions/<version>/bin to PATH.
# Therefore every alias must resolve to the intended environment:
#   python -> /home/user/venv (the whole runtime root is a symlink; linking
#             only bin loses pyvenv.cfg and CPython falls back to /usr)
#   node   -> a curated bin directory with node/npm/npx/corepack only
#             (linking it to /usr/bin would also expose /usr/bin/python)
# The script is idempotent and is also called from start_session.sh.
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
VENV="${VIRTUAL_ENV:-/home/user/venv}"
NODE_GLOBAL="${NPM_CONFIG_PREFIX:-/home/user/nodeenv}"
# Manifest defaults from the installed WorkBuddy bundle.
# Aliases for these versions are kept so WorkBuddy never falls back to a
# downloaded runtime.
RECOMMENDED_PYTHON="3.13.12"
RECOMMENDED_NODE="22.12.0"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Using system Python $PYTHON_VERSION and Node $NODE_VERSION for WorkBuddy."

# Python: the *whole* runtime root must be the venv.
# Linking only its bin directory would hide pyvenv.cfg from CPython.
# CPython would then report /usr as sys.prefix and cannot see any venv
# packages.
# The parent does not exist in a fresh image because this script no longer
# creates a synthetic runtime directory there; create it before linking.
install -d -m 0755 "$(dirname "$PY_ROOT")"
ensure_link "$VENV" "$PY_ROOT"

# Node: WorkBuddy prepends this bin directory to PATH.
# It must contain only Node-related executables.
# Linking it to /usr/bin would shadow the venv's python/python3/pip with the
# system interpreters.
mkdir -p "$NODE_ROOT/bin" "$NODE_ROOT/lib"
for exe in node npm npx corepack; do
  src="/usr/bin/$exe"
  [ -x "$src" ] || continue
  ensure_link "$src" "$NODE_ROOT/bin/$exe"
done
# Expose any npm global command shims installed into the shared nodeenv.
if [ -d "$NODE_GLOBAL/bin" ]; then
  for src in "$NODE_GLOBAL/bin"/*; do
    [ -e "$src" ] || continue
    ensure_link "$src" "$NODE_ROOT/bin/$(basename "$src")"
  done
fi
ensure_link "$NODE_GLOBAL/lib/node_modules" "$NODE_ROOT/lib/node_modules"
ensure_link /usr/include/node "$NODE_ROOT/include"
ensure_link /usr/share/nodejs "$NODE_ROOT/share"

# Retarget the bundled runtime roots.
# They used to be real directories holding older Python and Node versions.
# They are now symlinks to the prepared roots.
mkdir -p "$BUNDLED"
ensure_link "$PY_ROOT" "$BUNDLED/python"
ensure_link "$NODE_ROOT" "$BUNDLED/node"

# Correct the version aliases.
# A persisted config volume otherwise keeps the stale version labels.
# WorkBuddy would then inject wrong PATH entries.
for entry in "python:$PYTHON_VERSION:$RECOMMENDED_PYTHON" "node:$NODE_VERSION:$RECOMMENDED_NODE"; do
  kind="${entry%%:*}"
  rest="${entry#*:}"
  version="${rest%%:*}"
  recommended="${rest##*:}"
  dir="/home/user/.workbuddy/binaries/$kind/versions"
  install -d -o user -g user -m 0755 "$dir"
  # Retarget every existing alias, then make sure both the system version and
  # WorkBuddy's manifest default are present and point at the prepared root.
  for old in "$dir"/*; do
    [ -L "$old" ] || continue
    ensure_link "$BUNDLED/$kind" "$old"
    chown -h user:user "$old"
  done
  for alias in "$version" "$recommended"; do
    [ -n "$alias" ] || continue
    ensure_link "$BUNDLED/$kind" "$dir/$alias"
    chown -h user:user "$dir/$alias"
  done
  printf '%s' "$version" > "$dir/current"
  chown user:user "$dir/current"
  chmod 0644 "$dir/current"
done

# WorkBuddy expects a managed default venv with python, python3, and pip.
# Keep the real environment at $VENV so downstream images can add packages
# there, and make WorkBuddy's managed path a symlink to it.
if [ ! -x "$VENV/bin/python3" ] || ! "$VENV/bin/python3" -c 'import pip' >/dev/null 2>&1; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Creating $VENV."
  rm -rf "$VENV"
  python3 -m venv "$VENV"
fi
# Recursive chown is only needed when the environment was just created by root.
if [ "$(stat -c '%u' "$VENV")" != "$(id -u user)" ]; then
  chown -R user:user "$VENV"
fi
install -d -o user -g user -m 0755 "/home/user/.workbuddy/binaries/python/envs"
MANAGED_VENV="/home/user/.workbuddy/binaries/python/envs/default"
ensure_link "$VENV" "$MANAGED_VENV"
chown -h user:user "$MANAGED_VENV"

# WorkBuddy injects these directories into PATH.
# Create them so the entries are not dead.
# They are allowed to stay empty.
# WorkBuddy keeps its own npm prefix at cli-connector-packages.
# The image's nodeenv is populated by the Dockerfile and is not merged with it.
install -d -o user -g user -m 0755 /home/user/.workbuddy/binaries/node/cli-connector-packages/bin
install -d -o user -g user -m 0755 /home/user/.workbuddy/external-packages/pdf-cli

# The active Node shim is missing two broker files that exist in the bundled
# agent-harness copy.
# Copy them so brokered filesystem policy can load.
SHIM_ACTIVE="/opt/WorkBuddy/resources/app.asar.unpacked/cli/vendor/sandbox-center-runtime-kit/shim"
SHIM_HARNESS="/opt/WorkBuddy/resources/app.asar.unpacked/node_modules/@genie/agent-harness/cli/vendor/sandbox-center-runtime-kit/shim"
for file in node-brokered-fs-shim.cjs broker-ipc-client.cjs; do
  if [ -f "$SHIM_HARNESS/$file" ] && [ ! -f "$SHIM_ACTIVE/$file" ]; then
    install -m 0644 "$SHIM_HARNESS/$file" "$SHIM_ACTIVE/$file"
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Installed missing broker shim file $file."
  fi
done

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WorkBuddy runtime preparation complete."
