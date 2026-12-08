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

PYTHON_VERSION="$(python3 -c 'import sys; print(".".join(str(x) for x in sys.version_info[:3]))')"
NODE_VERSION="$(node --version | sed 's/^v//')"
BUNDLED="/opt/WorkBuddy/resources/runtime"
PY_ROOT="/opt/workbuddy-system-runtime/python"
NODE_ROOT="/opt/workbuddy-system-runtime/node"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Using system Python $PYTHON_VERSION and Node $NODE_VERSION for WorkBuddy."

# Build synthetic runtime roots with the layout WorkBuddy expects:
# <root>/bin, <root>/lib, <root>/include, and <root>/share.
rm -rf "$PY_ROOT" "$NODE_ROOT"
mkdir -p "$PY_ROOT" "$NODE_ROOT/lib"
ln -s /usr/bin "$PY_ROOT/bin"
ln -s /usr/lib "$PY_ROOT/lib"
ln -s /usr/include "$PY_ROOT/include"
ln -s /usr/share "$PY_ROOT/share"
ln -s /usr/bin "$NODE_ROOT/bin"
ln -s /usr/share/nodejs "$NODE_ROOT/lib/node_modules"
ln -s /usr/include/node "$NODE_ROOT/include"
ln -s /usr/share/nodejs "$NODE_ROOT/share"

# Retarget the bundled runtime roots. They used to be real directories holding
# Python 3.13.12 and Node 22.22.2; they are now symlinks to the system runtimes.
mkdir -p "$BUNDLED"
rm -rf "$BUNDLED/python" "$BUNDLED/node"
ln -s "$PY_ROOT" "$BUNDLED/python"
ln -s "$NODE_ROOT" "$BUNDLED/node"

# Pre-seed the version aliases that WorkBuddy reads from the config volume.
# Fresh named volumes inherit these paths from the image on first use.
for entry in "python:$PYTHON_VERSION:python3" "node:$NODE_VERSION:node"; do
  kind="${entry%%:*}"
  rest="${entry#*:}"
  version="${rest%%:*}"
  exe="${rest##*:}"
  dir="/home/user/.workbuddy/binaries/$kind/versions"
  install -d -o user -g user -m 0755 "$dir"
  ln -sfn "$BUNDLED/$kind" "$dir/$version"
  printf '%s' "$version" > "$dir/current"
  chown user:user "$dir/current"
  chmod 0644 "$dir/current"
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WorkBuddy $kind version alias '$version' -> $BUNDLED/$kind/bin/$exe"
done

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WorkBuddy now uses the system Python and Node runtimes."
