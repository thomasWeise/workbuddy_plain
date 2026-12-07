#!/bin/bash -

# Turn on strict error handling, so that the script fails as soon as something goes wrong.
set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Now installing WorkBuddy."

dpkg -i /tmp/WorkBuddy.deb

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Configuring the Chromium SUID sandbox helper for Electron."
if [ -e /opt/WorkBuddy/chrome-sandbox ]; then
  chown root:root /opt/WorkBuddy/chrome-sandbox
  chmod 4755 /opt/WorkBuddy/chrome-sandbox
fi

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done installing WorkBuddy."
