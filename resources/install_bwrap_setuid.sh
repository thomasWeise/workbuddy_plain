#!/bin/bash -
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

fail() {
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): FAIL: $*" >&2
  exit 1
}

[ "$(id -u)" -eq 0 ] || fail "install_bwrap_setuid.sh must run as root"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Building Bubblewrap with setuid support."
SRC="/tmp/bubblewrap-build"
rm -rf "$SRC"
git clone --depth 1 "${GITHUB_PROXY:-}https://github.com/containers/bubblewrap.git" "$SRC"
meson setup "$SRC/build" "$SRC" --prefix=/usr -Dsupport_setuid=true
ninja -C "$SRC/build"
ninja -C "$SRC/build" install

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Setting file owner and permissions."
chown root:root /usr/bin/bwrap
chmod 4755 /usr/bin/bwrap

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Printing the version."
/usr/bin/bwrap --version
[ "$(stat -c '%a' /usr/bin/bwrap)" = "4755" ] \
  || fail "bwrap mode is not 4755"
rm -rf "$SRC"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done installing setuid-capable Bubblewrap."
