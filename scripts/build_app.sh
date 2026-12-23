#!/bin/bash
# Builds MessagesDiet.app, signs it, and makes a zip + DMG in dist/.
#
#   ./scripts/build_app.sh              # release build, ad-hoc signed
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   NOTARY_PROFILE="notary-profile" ./scripts/build_app.sh   # signed + notarised
#
# The app reads ~/Library/Messages/chat.db. It is not sandboxed, so it must be
# distributed directly (not through the Mac App Store).
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP_NAME="Messages Diet"
EXECUTABLE="MessagesDiet"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
BUILD_DIR="$ROOT/.build"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

mkdir -p "$BUILD_DIR/tmp" "$BUILD_DIR/module-cache"
export TMPDIR="$BUILD_DIR/tmp"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_DIR/module-cache"

swift build -c release --disable-sandbox --scratch-path "$BUILD_DIR"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/release/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"
chmod +x "$APP/Contents/MacOS/$EXECUTABLE"
chmod -R a+rX "$APP"

if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
    codesign --verify --deep --strict --verbose=2 "$APP"
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        echo "Notarising (this needs the app-specific password in the keychain profile)…"
        rm -f "$DIST/MessagesDiet-notarize.zip"
        ditto -c -k --keepParent "$APP" "$DIST/MessagesDiet-notarize.zip"
        xcrun notarytool submit "$DIST/MessagesDiet-notarize.zip" \
            --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$APP"
        rm -f "$DIST/MessagesDiet-notarize.zip"
    fi
else
    echo "Building with an ad-hoc signature (runs on this Mac; other Macs need a Developer ID build)."
    codesign --force --deep --sign - "$APP"
    codesign --verify --deep --strict "$APP"
fi

# Download staging: the app plus the first-launch guide, helper and Applications shortcut.
STAGE="$DIST/MessagesDiet-$VERSION"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
cp "$ROOT/Resources/READ ME FIRST.txt" "$STAGE/"
cp "$ROOT/Resources/Install Messages Diet.command" "$STAGE/"
chmod +x "$STAGE/Install Messages Diet.command"
ln -s /Applications "$STAGE/Applications"
chmod -R a+rX "$STAGE"

rm -f "$DIST/MessagesDiet-$VERSION.zip" "$DIST/MessagesDiet-$VERSION.dmg"
ditto -c -k --keepParent "$STAGE" "$DIST/MessagesDiet-$VERSION.zip"

# Styled DMG: arrow background + icon positions (needs dmgbuild; see scripts/build_dmg.py).
# Eject any mounted "Messages Diet" volume first.
DMG_WRITTEN=0
PYBIN="${DMGBUILD_PYTHON:-}"
if [ -z "$PYBIN" ]; then
    if [ -x "/Users/carterscott/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/bin/python3" ]; then
        PYBIN="/Users/carterscott/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/bin/python3"
    else
        PYBIN="$(command -v python3 || true)"
    fi
fi

if [ -n "$PYBIN" ] && "$PYBIN" "$ROOT/scripts/build_dmg.py" "$STAGE" "$DIST/MessagesDiet-$VERSION.dmg" >/dev/null 2>&1; then
    DMG_WRITTEN=1
    echo "DMG written (styled)."
elif diskutil image create from --format UDZO --volumeName "Messages Diet" "$STAGE" "$DIST/MessagesDiet-$VERSION.dmg" >/dev/null 2>&1; then
    DMG_WRITTEN=1
    echo "DMG written (plain — styled layout unavailable)."
else
    echo "DMG step skipped (disk image creation not available in this environment); the ZIP is still there."
    rm -f "$DIST/MessagesDiet-$VERSION.dmg"
fi
rm -rf "$STAGE"

echo
echo "App:  $APP"
echo "Zip:  $DIST/MessagesDiet-$VERSION.zip"
if [ "$DMG_WRITTEN" = "1" ]; then
    echo "DMG:  $DIST/MessagesDiet-$VERSION.dmg"
fi

if [ -z "${SIGN_IDENTITY:-}" ]; then
    echo
    echo "NOTE: this build is ad-hoc signed. It runs here, but for a public download"
    echo "you need a Developer ID Application certificate and notarisation:"
    echo "  SIGN_IDENTITY=\"Developer ID Application: …\" NOTARY_PROFILE=… ./scripts/build_app.sh"
fi
