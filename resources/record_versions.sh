#!/bin/bash -

# Turn on strict error handling, so that the script fails as soon as something goes wrong.
set -o pipefail  # trace ERR through pipes
set -o errtrace  # trace ERR through 'time command' and other functions
set -o nounset   # set -u : exit the script if an uninitialized variable is used
set -o errexit   # set -e : exit the script if any statement returns a non-true value

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Now recording plain-image tool versions."

if [ "$(id -un)" != "user" ]; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): ERROR: record_versions.sh must run as user 'user'." >&2
  exit 1
fi

export HOME="/home/user"
OUT="/home/user/workbuddy_plain_versions.md"
TMP="${OUT}.tmp.$$"
trap 'rm -f "$TMP"' EXIT
: > "$TMP"

section() {
  printf '\n# %s\n\n' "$1" >> "$TMP"
}

subsection() {
  printf '\n## %s\n\n' "$1" >> "$TMP"
}

record_cmd() {
  local label="$1"
  local critical="$2"
  local cmd="$3"
  shift 3
  local path version
  if path="$(command -v "$cmd" 2>/dev/null)"; then
    version="$("$cmd" "$@" 2>&1 | sed -n '1p' | tr -d '\r' | sed -E 's/\x1B\[[0-9;]*[A-Za-z]//g' | cut -c1-240 || true)"
    if [ -z "$version" ]; then
      version="version unavailable"
    fi
    printf -- '- %s, %s, %s\n' "$label" "$version" "$path" >> "$TMP"
  else
    printf -- '- %s, not installed\n' "$label" >> "$TMP"
    if [ "$critical" = "yes" ]; then
      echo "$(date +'%0Y-%0m-%0d %0R:%0S'): ERROR: missing critical tool '$label' ($cmd)." >&2
      exit 1
    fi
  fi
}

record_dpkg() {
  local label="$1"
  local pkg="$2"
  local version
  version="$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || true)"
  if [ -n "$version" ]; then
    printf -- '- %s, %s\n' "$label" "$version" >> "$TMP"
  else
    printf -- '- %s, not installed\n' "$label" >> "$TMP"
  fi
}

record_path() {
  local label="$1"
  local path="$2"
  if [ -e "$path" ] || [ -L "$path" ]; then
    printf -- '- %s, installed, %s\n' "$label" "$path" >> "$TMP"
  else
    printf -- '- %s, not installed\n' "$label" >> "$TMP"
  fi
}

record_mode() {
  local label="$1"
  local path="$2"
  local mode
  if mode="$(stat -c '%a' "$path" 2>/dev/null)"; then
    printf -- '- %s, %s, %s\n' "$label" "$mode" "$path" >> "$TMP"
  else
    printf -- '- %s, not installed\n' "$label" >> "$TMP"
  fi
}

# ---------------------------------------------------------------------------
# Functionality checks
# ---------------------------------------------------------------------------
for cmd in bash env curl wget git jq rg bwrap tar xz gzip node npm dbus-daemon firefox; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): ERROR: critical command '$cmd' is missing." >&2
    exit 1
  fi
done

for path in /opt/WorkBuddy/workbuddy /usr/local/bin/start_session.sh /usr/local/bin/start_workbuddy.sh; do
  if [ ! -x "$path" ]; then
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): ERROR: critical executable '$path' is missing." >&2
    exit 1
  fi
done

if [ "$(stat -c '%a' /usr/bin/bwrap 2>/dev/null || true)" != "4755" ]; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): ERROR: /usr/bin/bwrap is not setuid root (mode 4755)." >&2
  exit 1
fi

if [ "$(stat -c '%a' /opt/WorkBuddy/chrome-sandbox 2>/dev/null || true)" != "4755" ]; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): ERROR: /opt/WorkBuddy/chrome-sandbox is not setuid root (mode 4755)." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# System
# ---------------------------------------------------------------------------
section "System"
PRETTY_NAME="unknown"
if [ -r /etc/os-release ]; then
  PRETTY_NAME="$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-unknown}")"
fi
printf -- '- Linux distribution, %s, /etc/os-release\n' "$PRETTY_NAME" >> "$TMP"
record_cmd "shell" yes bash --version
record_cmd "coreutils/env" yes /usr/bin/env --version
record_cmd "curl" yes curl --version
record_cmd "wget" yes wget --version
record_cmd "git" yes git --version
record_cmd "jq" yes jq --version
record_cmd "ripgrep" yes rg --version
record_cmd "bubblewrap" yes bwrap --version
record_mode "bubblewrap mode" /usr/bin/bwrap
record_cmd "Node.js" yes node --version
record_cmd "npm" yes npm --version
record_cmd "tar" yes tar --version
record_cmd "xz" yes xz --version
record_cmd "gzip" yes gzip --version
record_cmd "patch" no patch --version
record_cmd "OpenSSH" no ssh -V

# ---------------------------------------------------------------------------
# WorkBuddy and browser
# ---------------------------------------------------------------------------
section "WorkBuddy and Browser"
record_dpkg "WorkBuddy package" "workbuddy"
record_path "WorkBuddy executable" "/opt/WorkBuddy/workbuddy"
record_mode "Chromium sandbox helper mode" /opt/WorkBuddy/chrome-sandbox
record_path "start_session.sh" /usr/local/bin/start_session.sh
record_path "start_workbuddy.sh" /usr/local/bin/start_workbuddy.sh
record_cmd "Firefox" yes firefox --version
record_path "Firefox installation" /opt/firefox/firefox

# ---------------------------------------------------------------------------
# Desktop session and X11
# ---------------------------------------------------------------------------
section "Desktop Session and X11"
record_cmd "D-Bus daemon" yes dbus-daemon --version
record_cmd "D-Bus session launcher" no dbus-run-session --version
record_path "xauth" /usr/bin/xauth
record_path "xrandr" /usr/bin/xrandr
record_path "xset" /usr/bin/xset
record_path "xdg-open" /usr/bin/xdg-open
record_path "xdg-desktop-portal" /usr/libexec/xdg-desktop-portal
record_path "xdg-desktop-portal-gtk" /usr/libexec/xdg-desktop-portal-gtk
record_path "dunst" /usr/bin/dunst

# ---------------------------------------------------------------------------
# Installed Debian packages
# ---------------------------------------------------------------------------
section "Installed Debian Packages"
dpkg-query -W -f='- ${binary:Package}, ${Version}\n' 2>/dev/null | sort >> "$TMP" || true

mv "$TMP" "$OUT"
chmod 0644 "$OUT"
trap - EXIT

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Wrote '$OUT'."
