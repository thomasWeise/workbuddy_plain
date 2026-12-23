#!/bin/bash -

# Turn on strict error handling, so that the script fails as soon as something goes wrong.
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

log "Now installing Firefox."

log "Unpacking Firefox browser."
tar xf /tmp/firefox.tar.xz -C /opt/

log "Setting up links."
export __browser="/usr/local/bin/firefox"
ln -s /opt/firefox/firefox "${__browser}"

log "Now making '${__browser}' the default browser."
update-alternatives --install /usr/bin/x-www-browser x-www-browser "${__browser}" 100
update-alternatives --set x-www-browser "${__browser}"
update-alternatives --install /usr/bin/www-browser www-browser "${__browser}" 100
update-alternatives --set www-browser "${__browser}"
update-alternatives --install /usr/bin/gnome-www-browser gnome-www-browser "${__browser}" 100
update-alternatives --set gnome-www-browser "${__browser}"

log "Creating desktop entry."
echo '[Desktop Entry]' > /usr/share/applications/firefox.desktop
echo 'Name=Firefox' >> /usr/share/applications/firefox.desktop
echo "Exec=${__browser} %u" >> /usr/share/applications/firefox.desktop
echo 'Type=Application' >> /usr/share/applications/firefox.desktop
echo 'MimeType=text/html;text/xml;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;' >> /usr/share/applications/firefox.desktop

log "Updating MIME database (1)."
update-desktop-database

log "Updating MIME database (2)."
update-mime-database /usr/share/mime

log "Disabling firefox update as policy."
install -d -m 0755 /opt/firefox/distribution
cat > /opt/firefox/distribution/policies.json <<'EOF'
{
  "policies": {
    "DisableAppUpdate": true
  }
}
EOF

log "Done installing Firefox."
