#!/bin/bash -

# Turn on strict error handling, so that the script fails as soon as something goes wrong.
set -o pipefail  # trace ERR through pipes
set -o errtrace  # trace ERR through 'time command' and other functions
set -o nounset   # set -u : exit the script if you try to use an uninitialized variable
set -o errexit   # set -e : exit the script if any statement returns a non-true return value

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Now installing WorkBuddy."

dpkg -i /tmp/WorkBuddy.deb

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Enabling the Chrome Sandbox used by WorkBuddy (1)."
chown root:root /opt/WorkBuddy/chrome-sandbox

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Enabling the Chrome Sandbox used by WorkBuddy (2)."
chmod 4755 /opt/WorkBuddy/chrome-sandbox

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Enabling the Chrome Sandbox used by WorkBuddy (3)."
echo "kernel.unprivileged_userns_clone=1" | tee /etc/sysctl.d/99-userns.conf

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done installing WorkBuddy."
