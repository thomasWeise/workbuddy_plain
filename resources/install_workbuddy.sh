#!/bin/bash -

# Turn on strict error handling, so that the script fails as soon as something goes wrong.
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

log "Now installing WorkBuddy."

dpkg -i /tmp/WorkBuddy.deb

log "Making sure the Chromium sandbox helper is not setuid root."
if [ -e /opt/WorkBuddy/chrome-sandbox ]; then
  chown root:root /opt/WorkBuddy/chrome-sandbox
  chmod 0755 /opt/WorkBuddy/chrome-sandbox
fi

log "Deduplicating identical bundled WorkBuddy files with hardlinks to save some space."
/bin/bash /tmp/dedupe_hardlink.sh \
/opt/WorkBuddy/resources/app.asar.unpacked/cli/vendor/ripgrep/x64-linux/rg \
/opt/WorkBuddy/resources/app.asar.unpacked/node_modules/@genie/agent-harness/cli/vendor/ripgrep/x64-linux/rg

/bin/bash /tmp/dedupe_hardlink.sh \
/opt/WorkBuddy/resources/app.asar.unpacked/cli/vendor/ripgrep/x64-linux/ripgrep.node \
/opt/WorkBuddy/resources/app.asar.unpacked/node_modules/@genie/agent-harness/cli/vendor/ripgrep/x64-linux/ripgrep.node

/bin/bash /tmp/dedupe_hardlink.sh \
/opt/WorkBuddy/resources/app.asar.unpacked/resources/extensions/workbuddy-baas-v2/node_modules/esbuild/bin/esbuild \
/opt/WorkBuddy/resources/app.asar.unpacked/resources/extensions/workbuddy-baas-v2/node_modules/esbuild/node_modules/@esbuild/linux-x64/bin/esbuild

/bin/bash /tmp/dedupe_hardlink.sh \
/opt/WorkBuddy/resources/app.asar.unpacked/cli/vendor/genie-trash/linux-x64 \
/opt/WorkBuddy/resources/app.asar.unpacked/node_modules/@genie/agent-harness/cli/vendor/genie-trash/linux-x64

/bin/bash /tmp/dedupe_hardlink.sh \
/opt/WorkBuddy/resources/app.asar.unpacked/cli/bin/native/win32-arm64/job-object.node \
/opt/WorkBuddy/resources/app.asar.unpacked/node_modules/@genie/agent-harness/cli/bin/native/win32-arm64/job-object.node

/bin/bash /tmp/dedupe_hardlink.sh \
/opt/WorkBuddy/resources/app.asar.unpacked/cli/bin/native/win32-x64/job-object.node \
/opt/WorkBuddy/resources/app.asar.unpacked/node_modules/@genie/agent-harness/cli/bin/native/win32-x64/job-object.node
log "Done de-duplicating files."

log "Done installing WorkBuddy."
