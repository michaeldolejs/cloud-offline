#!/bin/zsh
# Installs or updates Cloud Offline from this folder (app/build in Dropbox) into ~/Applications and starts it.
# Double-click it once on each Mac; after that the app updates itself when a newer build lands here.
SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/Applications/Cloud Offline.app"

pkill -x CloudOffline 2>/dev/null; sleep 0.5
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
ditto --norsrc --noextattr "$SRC/Cloud Offline.app" "$DEST"
xattr -cr "$DEST"                                  # strip Dropbox / download attributes
codesign --force --sign - "$DEST" 2>/dev/null
open "$DEST"
echo "Cloud Offline is installed: $DEST"
