#!/bin/bash -

# Turn on strict error handling, so that the script fails as soon as something goes wrong.
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
[ -f "$COMMON_SH" ] || { echo "FAIL: shared common.sh not found at $COMMON_SH" >&2; exit 1; }
# shellcheck source=/dev/null
source "$COMMON_SH"

log "Now installing dbus et al."

log "Creating dbus directory."
mkdir -p /var/run/dbus

USER_ID="$(id -u user)"
export USER_ID
log "User has user ID $USER_ID."

log "Creating the dbus directories."
mkdir -p "/run/user/$USER_ID"
mkdir -p "/run/user/$USER_ID/dconf"

log "Setting directory owner."
chown -R user:user "/run/user/$USER_ID"

log "Setting appropriate permissions."
chmod -R 700 "/run/user/$USER_ID"

log "Setting access rights for mime folder."
chmod -R uga-x /usr/share/mime
chmod -R ugo+X /usr/share/mime

log "Making gdk-pixbuf-query-loaders available."
ln -s "/usr/lib/x86_64-linux-gnu/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders" "/usr/local/bin/gdk-pixbuf-query-loaders"

log "Update the GDK Pixbuf loader cache."
gdk-pixbuf-query-loaders --update-cache

log "Setting access rights for mime folder again, just in case."
chmod -R uga-x /usr/share/mime
chmod -R ugo+X /usr/share/mime

log "Updating icon cache."
gtk-update-icon-cache -f -t /usr/share/icons/Adwaita
gtk-update-icon-cache -f -t /usr/share/icons/hicolor


log "Done installing dbus et al."
