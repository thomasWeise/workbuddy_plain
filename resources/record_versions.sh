#!/bin/bash -

# Turn on strict error handling, so that the script fails as soon as something goes wrong.
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

log "Now recording plain-image tool versions."

if [ "$(id -un)" != "user" ]; then
  log "ERROR: record_versions.sh must run as user 'user'." >&2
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
      log "ERROR: missing critical tool '$label' ($cmd)." >&2
      exit 1
    fi
  fi
}

# Some Info-ZIP commands print a copyright line before the useful version
# line.
# Record the first matching line instead of blindly taking line one.
# Usage: record_cmd_match LABEL CRITICAL CMD PATTERN [ARGS...]
record_cmd_match() {
  local label="$1"
  local critical="$2"
  local cmd="$3"
  local pattern="$4"
  shift 4
  local path version
  if path="$(command -v "$cmd" 2>/dev/null)"; then
    version="$("$cmd" "$@" 2>&1 | grep -m1 -E -- "$pattern" | tr -d '\r' | sed -E 's/\x1B\[[0-9;]*[A-Za-z]//g' | cut -c1-240 || true)"
    if [ -z "$version" ]; then
      version="version unavailable"
    fi
    printf -- '- %s, %s, %s\n' "$label" "$version" "$path" >> "$TMP"
  else
    printf -- '- %s, not installed\n' "$label" >> "$TMP"
    if [ "$critical" = "yes" ]; then
      log "ERROR: missing critical tool '$label' ($cmd)." >&2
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

record_pip_freeze() {
  local pip="$1"
  local line name version
  if [ ! -x "$pip" ]; then
    printf -- '- venv package listing, unavailable\n' >> "$TMP"
    return 0
  fi
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      *==*)
        name="${line%%==*}"
        version="${line#*==}"
        printf -- '- %s, %s\n' "$name" "$version" >> "$TMP"
        ;;
      *)
        printf -- '- %s, raw requirement\n' "$line" >> "$TMP"
        ;;
    esac
  done < <("$pip" freeze 2>/dev/null || true)
}

record_npm_globals() {
  local raw entries
  if raw="$(npm list -g --depth=0 --json 2>/dev/null)"; then
    entries="$(printf '%s\n' "$raw" | jq -r '.dependencies // {} | to_entries[] | "- \(.key), \(.value.version // "unknown")"' 2>/dev/null || true)"
  else
    entries=""
  fi
  if [ -z "$entries" ]; then
    printf -- '- npm global package, none\n' >> "$TMP"
  else
    printf '%s\n' "$entries" >> "$TMP"
  fi
}

# ---------------------------------------------------------------------------
# Functionality checks: presence of all critical tools
# ---------------------------------------------------------------------------
for cmd in bash env cat chmod chown stat install cp diff sed grep sort tee \
           dpkg-query setpriv python3 bwrap \
           git curl wget jq rg tar xz gzip patch ssh node npm \
           libreoffice soffice workbuddy-format-extract \
           7z 7za 7zr zip unzip zipinfo funzip zipgrep zipcloak zipnote \
           zipsplit unzipsfx \
           dbus-daemon dbus-run-session rsvg-convert firefox; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    log "ERROR: critical command '$cmd' is missing." >&2
    exit 1
  fi
done

for pkg in python3 bubblewrap git curl wget jq ripgrep xz-utils patch openssh-client \
           libreoffice-writer \
           7zip zip unzip \
           librsvg2-2 librsvg2-common librsvg2-bin dbus dbus-x11; do
  if [ -z "$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || true)" ]; then
    log "ERROR: critical package '$pkg' is missing." >&2
    exit 1
  fi
done

for path in /opt/WorkBuddy/workbuddy /usr/local/bin/start_session.sh \
            /usr/local/bin/start_workbuddy.sh; do
  if [ ! -x "$path" ]; then
    log "ERROR: critical executable '$path' is missing." >&2
    exit 1
  fi
done

BWRAP_MODE="not installed"
if [ -e /usr/bin/bwrap ]; then
  BWRAP_MODE="$(stat -c '%a' /usr/bin/bwrap 2>/dev/null || true)"
  if [ "$BWRAP_MODE" = "4755" ]; then
    echo "... ERROR: /usr/bin/bwrap is setuid root." >&2
    exit 1
  fi
fi

if [ -e /opt/WorkBuddy/chrome-sandbox ] && \
   [ "$(stat -c '%a' /opt/WorkBuddy/chrome-sandbox 2>/dev/null || true)" != "755" ]; then
  log "ERROR: /opt/WorkBuddy/chrome-sandbox is not mode 0755." >&2
  exit 1
fi

# The shared build helpers stay in the image; patch assets are build-time only.
for helper in /usr/local/libexec/workbuddy-build/patch.sh \
              /usr/local/libexec/workbuddy-build/common.sh; do
  if [ ! -r "$helper" ]; then
    log "ERROR: critical build helper '$helper' is missing or unreadable." >&2
    exit 1
  fi
done
if [ -e /usr/local/libexec/workbuddy-build/patches ] || \
   [ -L /usr/local/libexec/workbuddy-build/patches ]; then
  log "ERROR: patch assets must not be baked into the image." >&2
  exit 1
fi
if [ -z "${WORKBUDDY_WORKSPACE_ROOTS:-}" ]; then
  log "ERROR: WORKBUDDY_WORKSPACE_ROOTS is not set." >&2
  exit 1
fi
case "$WORKBUDDY_WORKSPACE_ROOTS" in
  *"\${"*)
    log "ERROR: WORKBUDDY_WORKSPACE_ROOTS contains an unexpanded variable." >&2
    exit 1
    ;;
esac

# ---------------------------------------------------------------------------
# System
# ---------------------------------------------------------------------------
section "System"
PRETTY_NAME="unknown"
if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  PRETTY_NAME="$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-unknown}")"
fi
printf -- '- Linux distribution, %s, /etc/os-release\n' "$PRETTY_NAME" >> "$TMP"
printf -- '- MCP output display cap, %s tokens, MAX_MCP_OUTPUT_TOKENS\n' \
  "${MAX_MCP_OUTPUT_TOKENS:-20000}" >> "$TMP"
record_cmd "shell" yes bash --version
record_cmd "coreutils/env" yes /usr/bin/env --version
record_cmd "coreutils/install" yes install --version
record_cmd "coreutils/stat" yes stat --version
record_cmd "diffutils" yes diff --version
record_cmd "patch" yes patch --version
record_dpkg "coreutils" "coreutils"
record_dpkg "diffutils" "diffutils"
record_path "shared patch.sh build helper" \
  /usr/local/libexec/workbuddy-build/patch.sh
record_path "shared common.sh build helper" \
  /usr/local/libexec/workbuddy-build/common.sh
printf -- '- Workspace roots, %s, WORKBUDDY_WORKSPACE_ROOTS\n' \
  "$WORKBUDDY_WORKSPACE_ROOTS" >> "$TMP"

# ---------------------------------------------------------------------------
# Archive tools
# ---------------------------------------------------------------------------
section "Archive Tools"
record_cmd "tar" yes tar --version
record_cmd "xz" yes xz --version
record_cmd "gzip" yes gzip --version
record_dpkg "tar" "tar"
record_dpkg "xz-utils" "xz-utils"
record_dpkg "gzip" "gzip"
record_dpkg "7zip" "7zip"
record_cmd "7z" yes 7z i
record_cmd "7za" yes 7za i
record_cmd "7zr" yes 7zr i
record_dpkg "zip" "zip"
record_cmd_match "zip" yes zip 'This is Zip|Zip [0-9]' -v
record_cmd_match "zipcloak" yes zipcloak 'This is Zip|zipcloak|Info-ZIP' -v
record_cmd_match "zipnote" yes zipnote 'This is Zip|zipnote|Info-ZIP' -v
record_cmd_match "zipsplit" yes zipsplit 'This is Zip|zipsplit|Info-ZIP' -v
record_dpkg "unzip" "unzip"
record_cmd "unzip" yes unzip -v
# zipinfo, funzip, zipgrep and unzipsfx do not expose a standalone version
# flag; their version is the dpkg version of the unzip package recorded above.
record_path "zipinfo" /usr/bin/zipinfo
record_path "funzip" /usr/bin/funzip
record_path "zipgrep" /usr/bin/zipgrep
record_path "unzipsfx" /usr/bin/unzipsfx
record_path "sandbox tar wrapper" /home/user/.local/bin/tar
record_path "sandbox gzip wrapper" /home/user/.local/bin/gzip

record_cmd "Python 3" yes python3 --version
record_dpkg "python3" "python3"
managed_python="/home/user/.workbuddy/binaries/python/versions/$(cat /home/user/.workbuddy/binaries/python/versions/current 2>/dev/null || true)/bin/python3"
if [ -x "$managed_python" ]; then
  record_cmd "WorkBuddy managed Python" yes "$managed_python" --version
  managed_prefix="$("$managed_python" -c 'import sys; print(sys.prefix)' 2>/dev/null || true)"
  printf -- '- WorkBuddy managed Python prefix, %s, %s\n' "${managed_prefix:-unavailable}" "$managed_python" >> "$TMP"
else
  printf -- '- WorkBuddy managed Python, not configured\n' >> "$TMP"
fi
venv_pip="${VIRTUAL_ENV:-/home/user/venv}/bin/pip"
if [ -x "$venv_pip" ]; then
  record_cmd "WorkBuddy managed venv pip" yes "$venv_pip" --version
else
  printf -- '- WorkBuddy managed venv pip, not configured\n' >> "$TMP"
fi

# ---------------------------------------------------------------------------
# Python virtual environment packages
# ---------------------------------------------------------------------------
section "Python Venv Packages"
record_pip_freeze "$venv_pip"

# ---------------------------------------------------------------------------
# Network, text, and repository tools
# ---------------------------------------------------------------------------
section "Network, Text, and Repository Tools"
record_cmd "git" yes git --version
record_cmd "curl" yes curl --version
record_cmd "wget" yes wget --version
record_cmd "jq" yes jq --version
record_cmd "ripgrep" yes rg --version
record_cmd "OpenSSH" yes ssh -V
record_dpkg "git" "git"
record_dpkg "curl" "curl"
record_dpkg "wget" "wget"
record_dpkg "jq" "jq"
record_dpkg "ripgrep" "ripgrep"
record_dpkg "openssh-client" "openssh-client"

# ---------------------------------------------------------------------------
# JavaScript
# ---------------------------------------------------------------------------
section "JavaScript"
record_cmd "Node.js" yes node --version
record_cmd "npm" yes npm --version
managed_node="/home/user/.workbuddy/binaries/node/versions/$(cat /home/user/.workbuddy/binaries/node/versions/current 2>/dev/null || true)/bin/node"
if [ -x "$managed_node" ]; then
  record_cmd "WorkBuddy managed Node.js" yes "$managed_node" --version
else
  printf -- '- WorkBuddy managed Node.js, not configured\n' >> "$TMP"
fi
record_dpkg "nodejs" "nodejs"
record_dpkg "npm" "npm"

# ---------------------------------------------------------------------------
# Node.js global packages
# ---------------------------------------------------------------------------
section "Node.js Global Packages"
record_npm_globals

# ---------------------------------------------------------------------------
# Graphics
# ---------------------------------------------------------------------------
section "Graphics"
record_cmd "librsvg converter" yes rsvg-convert --version
record_dpkg "librsvg2-2" "librsvg2-2"
record_dpkg "librsvg2-common" "librsvg2-common"
record_dpkg "librsvg2-bin" "librsvg2-bin"

# ---------------------------------------------------------------------------
# PDF CLI
# ---------------------------------------------------------------------------
section "PDF CLI"
record_cmd "workbuddy-pdf" yes workbuddy-pdf --version
record_path "workbuddy-pdf executable" /usr/local/bin/workbuddy-pdf
venv_python="${VIRTUAL_ENV:-/home/user/venv}/bin/python3"
pdfplumber_version="$("$venv_python" -c 'import importlib.metadata; print(importlib.metadata.version("pdfplumber"))' 2>/dev/null || true)"
if [ -n "$pdfplumber_version" ]; then
  printf -- '- pdfplumber, %s, %s\n' "$pdfplumber_version" "$venv_python" >> "$TMP"
else
  log "ERROR: pdfplumber is missing in the Python venv." >&2
  exit 1
fi
record_dpkg "poppler-utils" "poppler-utils"
record_dpkg "qpdf" "qpdf"
record_dpkg "ghostscript" "ghostscript"
record_dpkg "tesseract-ocr" "tesseract-ocr"
record_dpkg "tesseract-ocr-eng" "tesseract-ocr-eng"
record_dpkg "tesseract-ocr-chi-sim" "tesseract-ocr-chi-sim"
record_dpkg "tesseract-ocr-deu" "tesseract-ocr-deu"

# ---------------------------------------------------------------------------
# Format Extract CLI
# ---------------------------------------------------------------------------
section "Format Extract CLI"
record_cmd "workbuddy-format-extract" yes workbuddy-format-extract --version
record_path "workbuddy-format-extract executable" \
  /usr/local/bin/workbuddy-format-extract
record_path "format-extract node shim" \
  /opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-docx/skills/format-extract/dist/cli.cjs
record_cmd "LibreOffice" yes libreoffice --version
record_cmd "LibreOffice headless launcher" yes soffice --version
record_dpkg "libreoffice-writer" "libreoffice-writer"

# ---------------------------------------------------------------------------
# WorkBuddy CLI sandbox
# ---------------------------------------------------------------------------
section "WorkBuddy CLI Sandbox"
printf -- '- Bubblewrap backend probe, installed but namespace-inactive, mode %s, /usr/bin/bwrap\n' "$BWRAP_MODE" >> "$TMP"
record_cmd "Bubblewrap" yes bwrap --version
record_dpkg "bubblewrap" "bubblewrap"
{
  printf -- '- CLI sandbox backend, bwrap probe with seccomp-only fallback\n'
  printf -- '- WB_SANDBOX_BACKEND, %s\n' "${WB_SANDBOX_BACKEND:-<unset>}"
  printf -- '- ENABLE_LINUX_SANDBOX_CLI, %s\n' "${ENABLE_LINUX_SANDBOX_CLI:-<unset>}"
  printf -- '- WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI, %s\n' "${WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI:-<unset>}"
  printf -- '- app.asar SHA256, %s\n' "$(sha256sum /opt/WorkBuddy/resources/app.asar 2>/dev/null | awk '{print $1}' || true)"
} >> "$TMP"
record_mode "Chromium sandbox helper mode" /opt/WorkBuddy/chrome-sandbox

# ---------------------------------------------------------------------------
# WorkBuddy and browser
# ---------------------------------------------------------------------------
section "WorkBuddy and Browser"
record_dpkg "WorkBuddy package" "workbuddy"
record_path "WorkBuddy executable" "/opt/WorkBuddy/workbuddy"
record_path "start_session.sh" /usr/local/bin/start_session.sh
record_path "start_workbuddy.sh" /usr/local/bin/start_workbuddy.sh
sheetagent_server=/opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-sheetagent/mcp/server.mjs
if grep -Fq 'WORKBUDDY_SHEETAGENT_DEDUPE' "$sheetagent_server"; then
  printf -- '- SheetAgent dedupe patch, applied, %s\n' "$sheetagent_server" >> "$TMP"
else
  log "ERROR: SheetAgent dedupe patch marker is missing from '$sheetagent_server'." >&2
  exit 1
fi
record_path "SheetAgent dedupe regression test" \
  /usr/local/libexec/wb-tests/sheetagent.sh
record_cmd "Firefox" yes firefox --version
record_path "Firefox installation" /opt/firefox/firefox

# ---------------------------------------------------------------------------
# Desktop session and X11
# ---------------------------------------------------------------------------
section "Desktop Session and X11"
record_cmd "D-Bus daemon" yes dbus-daemon --version
record_cmd "D-Bus session launcher" yes dbus-run-session --version
record_path "xauth" /usr/bin/xauth
record_path "xrandr" /usr/bin/xrandr
record_path "xset" /usr/bin/xset
record_path "xdg-open" /usr/bin/xdg-open
record_path "xdg-desktop-portal" /usr/libexec/xdg-desktop-portal
record_path "xdg-desktop-portal-gtk" /usr/libexec/xdg-desktop-portal-gtk
record_path "dunst" /usr/bin/dunst
record_dpkg "dbus" "dbus"
record_dpkg "dbus-x11" "dbus-x11"
record_dpkg "x11-utils" "x11-utils"
record_dpkg "x11-xserver-utils" "x11-xserver-utils"
record_dpkg "xdg-utils" "xdg-utils"

# ---------------------------------------------------------------------------
# Complete Debian package inventory
# ---------------------------------------------------------------------------
section "Installed Debian Packages"
dpkg-query -W -f='- ${binary:Package}, ${Version}\n' 2>/dev/null | sort >> "$TMP" || true

mv "$TMP" "$OUT"
chmod 0644 "$OUT"
trap - EXIT

log "Wrote '$OUT'."
