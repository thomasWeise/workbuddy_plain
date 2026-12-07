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

BW_VERSION="v0.11.2"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Cloning the Bubblewrap GitHub repository at version '$BW_VERSION'."
git clone --depth 1 --branch "$BW_VERSION" \
  "${GITHUB_PROXY:-}https://github.com/containers/bubblewrap.git" "$SRC"
TAG="$(git -C "$SRC" describe --tags --exact-match 2>/dev/null || true)"
[ "$TAG" = "$BW_VERSION" ] || fail "unexpected bubblewrap source tag '$TAG'"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Starting the meson build."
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

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Cleaning up."
rm -rf "$SRC"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done installing setuid-capable Bubblewrap."
