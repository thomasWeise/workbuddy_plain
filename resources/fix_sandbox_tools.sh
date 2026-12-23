#!/usr/bin/env bash
# Install safe tar and gzip wrappers into the user's private bin directory.
# The canonical /usr/bin paths are denied by the host workspace mount.
# The real binaries are copied to a neutral path and never patched.
# The wrappers reject out-of-scope tar -C targets before exec.
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

MARKER="fix_sandbox_tools.sh: safe archive wrapper"
USER_ACCOUNT="user"
SYSTEM_TAR="/usr/bin/tar"
SYSTEM_GZIP="/usr/bin/gzip"

if [ "$(id -u)" -eq 0 ]; then
  USER_HOME="$(getent passwd "$USER_ACCOUNT" | cut -d: -f6 || true)"
  [ -n "$USER_HOME" ] || fail "home directory of user '$USER_ACCOUNT' is unknown"
  [ -d "$USER_HOME" ] || fail "home directory '$USER_HOME' does not exist"
else
  USER_ACCOUNT="$(id -un)"
  USER_HOME="${HOME:-}"
  [ -n "$USER_HOME" ] || fail "HOME is not set for user '$USER_ACCOUNT'"
  [ -d "$USER_HOME" ] || fail "HOME directory '$USER_HOME' does not exist"
fi

BINDIR="${WB_SANDBOX_TOOLS_BINDIR:-${USER_HOME}/.local/bin}"
LIBEXEC="${WB_SANDBOX_TOOLS_LIBEXEC:-${USER_HOME}/.local/libexec/wb-sandbox-tools}"
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"

command -v python3 >/dev/null 2>&1 \
  || fail "python3 is required to run the archive wrappers"
[ -x "$SYSTEM_TAR" ] || fail "expected tar binary '$SYSTEM_TAR' is missing"
[ -x "$SYSTEM_GZIP" ] || fail "expected gzip binary '$SYSTEM_GZIP' is missing"

find_source() {
  local name="$1"
  local candidate
  for candidate in "$SCRIPT_DIR/$name" "/tmp/$name"; do
    if [ -f "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

TAR_SOURCE="$(find_source sandbox_tar_wrapper.py)" \
  || fail "sandbox_tar_wrapper.py was not found next to the installer or in /tmp"
GZIP_SOURCE="$(find_source sandbox_gzip_wrapper.py)" \
  || fail "sandbox_gzip_wrapper.py was not found next to the installer or in /tmp"

log "Installing safe archive wrappers in $BINDIR."
install -d -m 0755 "$BINDIR" "$LIBEXEC"

cp -f "$SYSTEM_TAR" "$LIBEXEC/tar"
cp -f "$SYSTEM_GZIP" "$LIBEXEC/gzip"
chmod 0755 "$LIBEXEC/tar" "$LIBEXEC/gzip"
cmp -s "$SYSTEM_TAR" "$LIBEXEC/tar" \
  || fail "neutral tar copy does not match $SYSTEM_TAR"
cmp -s "$SYSTEM_GZIP" "$LIBEXEC/gzip" \
  || fail "neutral gzip copy does not match $SYSTEM_GZIP"

cp -f "$TAR_SOURCE" "$LIBEXEC/sandbox_tar_wrapper.py"
cp -f "$GZIP_SOURCE" "$LIBEXEC/sandbox_gzip_wrapper.py"
chmod 0755 "$LIBEXEC/sandbox_tar_wrapper.py" "$LIBEXEC/sandbox_gzip_wrapper.py"
grep -Fqx '#!/usr/bin/env python3' "$LIBEXEC/sandbox_tar_wrapper.py" \
  || fail "installed tar wrapper lost its python3 shebang"
grep -Fqx '#!/usr/bin/env python3' "$LIBEXEC/sandbox_gzip_wrapper.py" \
  || fail "installed gzip wrapper lost its python3 shebang"

cat > "$BINDIR/tar" <<EOF
#!/bin/sh
# $MARKER
WB_REAL_TAR="\${WB_REAL_TAR:-$LIBEXEC/tar}"
export WB_REAL_TAR
exec "$LIBEXEC/sandbox_tar_wrapper.py" "\$@"
EOF
cat > "$BINDIR/gzip" <<EOF
#!/bin/sh
# $MARKER
WB_REAL_GZIP="\${WB_REAL_GZIP:-$LIBEXEC/gzip}"
export WB_REAL_GZIP
exec "$LIBEXEC/sandbox_gzip_wrapper.py" "\$@"
EOF
chmod 0755 "$BINDIR/tar" "$BINDIR/gzip"

if [ "$(id -u)" -eq 0 ]; then
  chown "$USER_ACCOUNT:$USER_ACCOUNT" \
    "$BINDIR" "$LIBEXEC" \
    "$BINDIR/tar" "$BINDIR/gzip" \
    "$LIBEXEC/tar" "$LIBEXEC/gzip" \
    "$LIBEXEC/sandbox_tar_wrapper.py" \
    "$LIBEXEC/sandbox_gzip_wrapper.py"
fi

grep -Fq "$MARKER" "$BINDIR/tar" || fail "tar launcher marker is missing"
grep -Fq "$MARKER" "$BINDIR/gzip" || fail "gzip launcher marker is missing"

TAR_DEFAULT="WB_REAL_TAR=\"\${WB_REAL_TAR:-$LIBEXEC/tar}\""
GZIP_DEFAULT="WB_REAL_GZIP=\"\${WB_REAL_GZIP:-$LIBEXEC/gzip}\""
grep -Fq "$TAR_DEFAULT" "$BINDIR/tar" \
  || fail "tar launcher does not select the neutral tar binary"
grep -Fq "$GZIP_DEFAULT" "$BINDIR/gzip" \
  || fail "gzip launcher does not select the neutral gzip binary"
grep -Fq "exec \"$LIBEXEC/sandbox_tar_wrapper.py\"" "$BINDIR/tar" \
  || fail "tar launcher does not target the installed tar wrapper"
grep -Fq "exec \"$LIBEXEC/sandbox_gzip_wrapper.py\"" "$BINDIR/gzip" \
  || fail "gzip launcher does not target the installed gzip wrapper"

PATH="$BINDIR:$PATH" tar --version >/dev/null 2>&1 \
  || fail "tar launcher failed its version smoke test"
PATH="$BINDIR:$PATH" gzip --version >/dev/null 2>&1 \
  || fail "gzip launcher failed its version smoke test"

TAR_SMOKE="$(mktemp -d /tmp/wb-sandbox-tools.XXXXXX)"
cleanup() {
  rm -rf "$TAR_SMOKE"
}
trap cleanup EXIT

printf 'wb-sandbox-tar-ok\n' > "$TAR_SMOKE/src.txt"
(
  cd "$TAR_SMOKE" || exit 1
  PATH="$BINDIR:$PATH" tar -cf archive.tar src.txt
) || fail "tar launcher failed archive creation"
install -d -m 0755 "$TAR_SMOKE/out"
if ! PATH="$BINDIR:$PATH" tar -xf "$TAR_SMOKE/archive.tar" -C "$TAR_SMOKE/out"; then
  PATH="$BINDIR:$PATH" tar -xOf "$TAR_SMOKE/archive.tar" src.txt \
    > "$TAR_SMOKE/out/src.txt" \
    || fail "tar launcher failed both extraction forms"
fi
cmp -s "$TAR_SMOKE/src.txt" "$TAR_SMOKE/out/src.txt" \
  || fail "tar launcher round-trip content mismatch"

cp -f "$TAR_SMOKE/src.txt" "$TAR_SMOKE/v.txt"
PATH="$BINDIR:$PATH" gzip -v "$TAR_SMOKE/v.txt" >/dev/null 2>&1 \
  || fail "gzip launcher failed verbose compression"
[ -s "$TAR_SMOKE/v.txt.gz" ] \
  || fail "gzip launcher did not produce a non-empty archive"
PATH="$BINDIR:$PATH" gzip -dc "$TAR_SMOKE/v.txt.gz" \
  | cmp -s - "$TAR_SMOKE/src.txt" \
  || fail "gzip launcher round-trip content mismatch"

cat > "$TAR_SMOKE/fake-tar" <<'EOF'
#!/bin/sh
touch "$WB_TAR_SENTINEL"
EOF
chmod 0755 "$TAR_SMOKE/fake-tar"
if WB_REAL_TAR="$TAR_SMOKE/fake-tar" \
     WB_TAR_SENTINEL="$TAR_SMOKE/tar-was-invoked" \
     PATH="$BINDIR:$PATH" \
     tar -xf "$TAR_SMOKE/archive.tar" -C /etc \
     > "$TAR_SMOKE/reject.out" 2> "$TAR_SMOKE/reject.err"; then
  fail "tar launcher accepted an out-of-scope -C /etc target"
else
  REJECT_RC=$?
fi
[ "$REJECT_RC" -eq 2 ] \
  || fail "tar launcher returned '$REJECT_RC' instead of 2 for -C /etc"
[ ! -e "$TAR_SMOKE/tar-was-invoked" ] \
  || fail "the real tar was invoked for an out-of-scope -C /etc target"
grep -Fq "rejecting" "$TAR_SMOKE/reject.err" \
  || fail "tar launcher gave no rejection message for -C /etc"

log "OK: safe archive wrappers installed in $BINDIR."
