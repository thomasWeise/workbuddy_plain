#!/usr/bin/env bash

# Step state is consumed by common.sh print_summary, on_err and run_step.
# shellcheck disable=SC2034

# Build-time verification orchestrator for workbuddy_plain.
# Runs as root at the very end of the plain Dockerfile, after version dumps.
# The WorkBuddy Linux CLI sandbox uses the bwrap backend; in this container
# bwrap user namespaces are unavailable, so WorkBuddy degrades to seccomp-only.
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

# Verifiers keep their own failure handling; do not inherit common.sh's fail().
unset -f fail

INNER="/tmp/verify_plain_inner.sh"
VERSION_REPORT="/home/user/workbuddy_plain_versions.md"
CURRENT_STEP="startup"
PASSED_STEPS=()
SKIPPED_STEPS=()

trap on_err ERR

check_commands() {
  local cmd path
  for cmd in "$@"; do
    if path="$(command -v "$cmd" 2>/dev/null)"; then
      log "  COMMAND OK: $cmd -> $path"
    else
      log "  COMMAND FAIL: $cmd not found"
      return 1
    fi
  done
}

check_packages() {
  local pkg version
  for pkg in "$@"; do
    version="$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || true)"
    if [ -n "$version" ]; then
      log "  PACKAGE OK: $pkg $version"
    else
      log "  PACKAGE FAIL: $pkg not installed"
      return 1
    fi
  done
}

check_paths() {
  local path
  for path in "$@"; do
    if [ -e "$path" ]; then
      log "  PATH OK: $path"
    else
      log "  PATH FAIL: $path missing"
      return 1
    fi
  done
}

check_modes() {
  local path expected actual
  while [ "$#" -ge 2 ]; do
    path="$1"
    expected="$2"
    shift 2
    actual="$(stat -c '%a' "$path" 2>/dev/null || true)"
    if [ "$actual" = "$expected" ]; then
      log "  MODE OK: $path = $actual"
    else
      log "  MODE FAIL: $path = '${actual:-missing}', expected '$expected'"
      return 1
    fi
  done
}

check_no_bundled_pdf_cli() {
  local skill_dir path
  skill_dir=/opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/skills/workbuddy-pdf
  for path in \
      "$skill_dir/bin/linux-x86_64/workbuddy-pdf" \
      "$skill_dir/bin/linux-arm64/workbuddy-pdf" \
      "$skill_dir/bin/workbuddy-pdf"; do
    if [ -e "$path" ] || [ -L "$path" ]; then
      log "  REPLACEMENT CONFLICT FAIL: bundled PDF CLI found at $path"
      return 1
    fi
    log "  REPLACEMENT CONFLICT OK: no bundled PDF CLI at $path"
  done
}

check_workspace_roots() {
  local roots="${WORKBUDDY_WORKSPACE_ROOTS:-}"
  local root
  [ -n "$roots" ] || { log "  WORKSPACE ROOTS FAIL: WORKBUDDY_WORKSPACE_ROOTS is unset"; return 1; }
  case "$roots" in
    *"\${"*) log "  WORKSPACE ROOTS FAIL: unexpanded variable in '$roots'"; return 1 ;;
  esac
  local old_ifs="$IFS"
  IFS=':'
  for root in $roots; do
    [ -n "$root" ] || { log "  WORKSPACE ROOTS FAIL: empty root in '$roots'"; IFS="$old_ifs"; return 1; }
    [ -d "$root" ] || {
      log "  WORKSPACE ROOTS FAIL: '$root' is not a directory"
      IFS="$old_ifs"
      return 1
    }
    log "  WORKSPACE ROOTS OK: $root"
  done
  IFS="$old_ifs"
}

check_build_helpers() {
  local dir=/usr/local/libexec/workbuddy-build
  [ -x "${dir}/patch.sh" ] || {
    log "  BUILD HELPER FAIL: ${dir}/patch.sh is not executable"
    return 1
  }
  [ -r "${dir}/common.sh" ] || {
    log "  BUILD HELPER FAIL: ${dir}/common.sh is not readable"
    return 1
  }
  [ ! -e "${dir}/patches" ] && [ ! -L "${dir}/patches" ] || {
    log "  BUILD HELPER FAIL: patch assets were baked into the image at ${dir}/patches"
    return 1
  }
  [ -n "${WORKBUDDY_PATCH_SH:-}" ] || {
    log "  BUILD HELPER FAIL: WORKBUDDY_PATCH_SH is unset"
    return 1
  }
  [ -n "${WORKBUDDY_COMMON_SH:-}" ] || {
    log "  BUILD HELPER FAIL: WORKBUDDY_COMMON_SH is unset"
    return 1
  }
  log "  BUILD HELPER OK: only patch.sh and common.sh are baked; patch assets are build-time only"
}

dump_file() {
  local label="$1"
  local path="$2"
  log "FILE DUMP START: $label ($path)"
  if [ -r "$path" ]; then
    sed -n '1,400p' "$path"
    log "FILE DUMP END: $label"
  else
    log "FILE DUMP FAIL: $label is not readable"
    return 1
  fi
}

check_system_python_integrity() {
  local path
  /usr/bin/python3 -c 'import sys; sys.exit(0 if sys.prefix == "/usr" and sys.base_prefix == "/usr" else 1)' || {
    log "  SYSTEM PYTHON FAIL: /usr/bin/python3 is not the system interpreter"
    return 1
  }
  [ "$(readlink -f /usr/bin/python)" = "$(readlink -f /usr/bin/python3)" ] || {
    log "  SYSTEM PYTHON FAIL: /usr/bin/python does not resolve to /usr/bin/python3"
    return 1
  }
  for pkg in python3 python-is-python3 python3-venv python3-pip; do
    [ -n "$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || true)" ] || {
      log "  SYSTEM PYTHON FAIL: Debian package $pkg is missing"
      return 1
    }
  done
  for line in 'home = /usr/bin' 'include-system-site-packages = false'; do
    grep -Fqx -- "$line" /home/user/venv/pyvenv.cfg || {
      log "  SYSTEM PYTHON FAIL: missing '$line' in /home/user/venv/pyvenv.cfg"
      return 1
    }
  done
  # Ubuntu package scripts use dpkg's sanitised PATH, not WorkBuddy's aliases.
  for cmd in apt-get dpkg; do
    path="$(env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      sh -c "command -v $cmd" 2>/dev/null || true)"
    case "$path" in
      /usr/bin/*) log "  SANITISED PATH OK: $cmd -> $path" ;;
      *) log "  SANITISED PATH FAIL: $cmd resolves to '${path:-missing}'"; return 1 ;;
    esac
  done
  log "  SYSTEM PYTHON OK: /usr/bin/python3 remains the system interpreter"
}

[ "$(id -u)" -eq 0 ] || { log "FAIL: verify_plain_build.sh must run as root"; exit 1; }
[ -f "$INNER" ] || { log "FAIL: inner verification script not found at $INNER"; exit 1; }

log "===== Build-time verification of workbuddy_plain ====="
log "User: $(id)"
log "Inner script: $INNER"
log "Version report: $VERSION_REPORT"

run_step "static_commands" check_commands \
  bash env cat chmod chown stat install cp diff sed grep sort tee \
  setpriv su dbus-daemon dbus-run-session capsh bwrap python3 \
  git curl wget jq rg patch ssh node npm \
  rsvg-convert firefox \
  workbuddy-pdf pdftotext pdfinfo pdftoppm pdfimages qpdf gs tesseract \
  workbuddy-format-extract libreoffice soffice

run_step "required_packages" check_packages \
  python3 bubblewrap git curl wget jq ripgrep patch openssh-client \
  librsvg2-2 librsvg2-common librsvg2-bin dbus dbus-x11 \
  poppler-utils qpdf ghostscript tesseract-ocr \
  tesseract-ocr-eng tesseract-ocr-chi-sim tesseract-ocr-deu \
  libreoffice-writer

run_step "static_archive_commands" check_commands \
  tar xz gzip 7z 7za 7zr zip unzip zipinfo funzip zipgrep \
  zipcloak zipnote zipsplit unzipsfx

run_step "required_archive_packages" check_packages \
  tar gzip xz-utils 7zip zip unzip

run_step "system_python_integrity" check_system_python_integrity

run_step "workbuddy_package" check_packages workbuddy

run_step "required_paths" check_paths \
  /opt/WorkBuddy/workbuddy \
  /opt/firefox/firefox \
  /usr/local/bin/start_session.sh \
  /usr/local/bin/start_workbuddy.sh \
  /usr/local/bin/workbuddy-pdf \
  /home/user/.workbuddy/external-packages/pdf-cli/workbuddy-pdf \
  /usr/local/bin/workbuddy-format-extract \
  /usr/local/libexec/wb-tests/sheetagent.sh \
  /opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-docx/skills/format-extract/dist/cli.cjs \
  /home/user/.local/bin/tar \
  /home/user/.local/bin/gzip \
  /home/user/.local/libexec/wb-sandbox-tools/sandbox_tar_wrapper.py \
  /home/user/.local/libexec/wb-sandbox-tools/sandbox_gzip_wrapper.py \
  "$VERSION_REPORT"

run_step "replacement_conflicts" check_no_bundled_pdf_cli

run_step "build_helpers" check_build_helpers

run_step "patch_sh_all_paths" /bin/bash /tmp/patch_sh_tests.sh

run_step "privilege_modes" check_modes \
  /opt/WorkBuddy/chrome-sandbox 755

# shellcheck disable=SC2016
run_step "bubblewrap_unprivileged_backend" bash -c '
  if [ ! -e /usr/bin/bwrap ]; then
    echo "FAIL: /usr/bin/bwrap is missing"
    exit 1
  fi
  mode="$(stat -c "%a" /usr/bin/bwrap 2>/dev/null || true)"
  echo "Bubblewrap binary present as sandbox backend probe, mode $mode"
  [ "$mode" != "4755" ] || {
    echo "FAIL: /usr/bin/bwrap is setuid root"
    exit 1
  }
  bwrap --version || {
    echo "FAIL: bwrap --version"
    exit 1
  }
  echo "OK: /usr/bin/bwrap is unprivileged and selectable as sandbox backend"
'

check_version_report() {
  local path="$1"
  [ -s "$path" ] || {
    log "  VERSION REPORT FAIL: $path is missing or empty"
    return 1
  }
  local heading
  for heading in \
      "# System" \
      "# Archive Tools" \
      "# Python Venv Packages" \
      "# Network, Text, and Repository Tools" \
      "# JavaScript" \
      "# Node.js Global Packages" \
      "# Graphics" \
      "# PDF CLI" \
      "# Format Extract CLI" \
      "# WorkBuddy CLI Sandbox" \
      "# WorkBuddy and Browser" \
      "# Desktop Session and X11" \
      "# Installed Debian Packages"; do
    grep -Fqx -- "$heading" "$path" || {
      log "  VERSION REPORT FAIL: missing section '$heading'"
      return 1
    }
  done
  log "  VERSION REPORT OK: $path has $(wc -l < "$path") lines"
}

run_step "version_report" check_version_report "$VERSION_REPORT"
run_step "version_report_dump" dump_file "plain version report" "$VERSION_REPORT"

CURRENT_STEP="user_runtime_preparation"
log "STEP START: $CURRENT_STEP"
USER_ID="$(id -u user)"
install -d -o user -g user -m 0700 "/run/user/$USER_ID"
log "OK: /run/user/$USER_ID prepared"
install -d -o user -g user -m 0755 /home/user/.workbuddy /home/user/WorkBuddy
log "OK: /home/user/.workbuddy and /home/user/WorkBuddy prepared"
rm -f /run/dbus/pid
if dbus-daemon --system --fork; then
  log "OK: system D-Bus daemon started"
else
  log "WARN: system D-Bus daemon could not be started; session D-Bus will still be tested"
fi
log "STEP PASS: $CURRENT_STEP"
PASSED_STEPS+=("$CURRENT_STEP")

run_step "workspace_roots" check_workspace_roots

CURRENT_STEP="capability_diagnostic"
log "STEP START: $CURRENT_STEP"
capsh --print 2>&1 || true
log "OK: capability diagnostic recorded"
log "STEP PASS: $CURRENT_STEP"
PASSED_STEPS+=("$CURRENT_STEP")

run_step "full_start_session" /usr/local/bin/start_session.sh "$INNER"

log "===== Verification complete ====="
print_summary
log "OK: workbuddy_plain build-time verification finished"
