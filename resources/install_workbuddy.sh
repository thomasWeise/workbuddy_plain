#!/bin/bash -

# Turn on strict error handling, so that the script fails as soon as something goes wrong.
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Now installing WorkBuddy."

dpkg -i /tmp/WorkBuddy.deb

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Making sure the Chromium sandbox helper is not setuid root."
if [ -e /opt/WorkBuddy/chrome-sandbox ]; then
  chown root:root /opt/WorkBuddy/chrome-sandbox
  chmod 0755 /opt/WorkBuddy/chrome-sandbox
fi

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Deduplicating identical bundled WorkBuddy files with hardlinks to save some space."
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
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done de-duplicating files."

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done installing WorkBuddy."
