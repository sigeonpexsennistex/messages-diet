#!/bin/bash
# Messages Diet — one-double-click installer.
#
# Keep this file next to "Messages Diet.app" (inside the DMG or the unzipped folder)
# and double-click it.
#
# What it does:
#   1. copies Messages Diet.app into /Applications
#   2. removes the "downloaded from the internet" flag from that copy
#   3. opens the app
#
# It makes no network requests. It only touches /Applications/Messages Diet.app.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/Messages Diet.app"
DEST="/Applications/Messages Diet.app"

if [ ! -d "$SRC" ]; then
  echo "I can't find Messages Diet.app next to this installer."
  echo "Keep this file in the same window as Messages Diet.app (in the DMG) and try again."
  echo
  read -n 1 -s -r -p "Press any key to close this window."
  echo
  exit 1
fi

# If an open copy of Messages Diet exists, close it and continue with the install.
if pgrep -x MessagesDiet >/dev/null 2>&1; then
  echo "Closing the open Messages Diet…"
  /usr/bin/pkill -x MessagesDiet 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    pgrep -x MessagesDiet >/dev/null 2>&1 || break
    sleep 0.2
  done
  if pgrep -x MessagesDiet >/dev/null 2>&1; then
    /usr/bin/pkill -9 -x MessagesDiet 2>/dev/null || true
    sleep 0.5
  fi
  if pgrep -x MessagesDiet >/dev/null 2>&1; then
    echo "Messages Diet did not close."
    echo "Quit it from its menu (⌘Q), then run this installer."
    echo
    read -n 1 -s -r -p "Press any key to close this window."
    echo
    exit 1
  fi
fi

# Copy to /Applications. ditto preserves the app bundle (including its signature).
# If /Applications isn't writable (rare), fall back to ~/Applications.
if [ -w /Applications ]; then
  TARGET_DIR="/Applications"
else
  TARGET_DIR="$HOME/Applications"
  mkdir -p "$TARGET_DIR"
  DEST="$TARGET_DIR/Messages Diet.app"
fi

if ! /usr/bin/ditto "$SRC" "$DEST"; then
  echo "Couldn't copy Messages Diet into Applications."
  echo "If an old Messages Diet is already there, delete it in Finder and try again."
  echo
  read -n 1 -s -r -p "Press any key to close this window."
  echo
  exit 1
fi

# Trust this one copy by removing the download-quarantine flag from Messages Diet only.
/usr/bin/xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

echo "Messages Diet is installed. Opening it…"
open "$DEST"
