#!/bin/bash
# Builds build/ScreenOff.app from source.
#
#   ./build.sh              build only
#   ./build.sh --install    build, then replace /Applications/ScreenOff.app
#
# The app uses private CoreGraphics APIs, so it cannot be sandboxed or shipped
# on the App Store. It is signed ad-hoc, which is all a local build needs — no
# Apple Developer account required. No TCC permissions are requested.

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="ScreenOff"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

echo "==> Compiling (release)"
swift build -c release 2>&1 | grep -v "^warning: .*: Source files" || true
BIN_DIR="$(swift build -c release --show-bin-path)"

for binary in ScreenOff ScreenOffWatchdog ScreenOffFix; do
    if [ ! -x "$BIN_DIR/$binary" ]; then
        echo "error: $BIN_DIR/$binary was not produced" >&2
        exit 1
    fi
done

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/ScreenOff"         "$MACOS_DIR/$APP_NAME"
cp "$BIN_DIR/ScreenOffWatchdog" "$MACOS_DIR/screenoff-watchdog"
cp "$BIN_DIR/ScreenOffFix"      "$MACOS_DIR/screenoff-fix"
cp Resources/Info.plist         "$CONTENTS/Info.plist"

echo "==> Generating icon"
ICON_WORK="$BUILD_DIR/iconwork"
rm -rf "$ICON_WORK"
mkdir -p "$ICON_WORK"
if swiftc -O Tools/MakeIcon/main.swift -o "$ICON_WORK/makeicon" 2>/dev/null \
   && "$ICON_WORK/makeicon" "$ICON_WORK/$APP_NAME.iconset" >/dev/null 2>&1 \
   && iconutil -c icns "$ICON_WORK/$APP_NAME.iconset" -o "$RESOURCES_DIR/AppIcon.icns" 2>/dev/null; then
    echo "    icon ok"
else
    echo "    icon generation skipped (app works fine without one)"
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$CONTENTS/Info.plist" 2>/dev/null || true
fi
rm -rf "$ICON_WORK"

echo "==> Signing (ad-hoc)"
# Nested executables first, then the bundle, or the outer signature is invalid.
codesign --force --sign - --timestamp=none "$MACOS_DIR/screenoff-watchdog"
codesign --force --sign - --timestamp=none "$MACOS_DIR/screenoff-fix"
codesign --force --sign - --timestamp=none "$MACOS_DIR/$APP_NAME"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP" && echo "    signature ok"

if [ "${1:-}" = "--install" ]; then
    echo "==> Installing to /Applications"
    # Quit a running copy politely first. It restores the built-in display and
    # stops its watchdog on the way out. A plain SIGTERM skips all of that: an
    # NSApplication killed by signal never runs applicationWillTerminate, and
    # killing the watchdog at the same moment could interrupt its rescue.
    if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        echo "    asking the running copy to quit"
        osascript -e 'tell application id "io.github.akshat9910.screenoff" to quit' >/dev/null 2>&1 || true
        for _ in $(seq 1 20); do
            pgrep -x "$APP_NAME" >/dev/null 2>&1 || break
            sleep 0.5
        done
    fi
    if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        echo "    it did not quit; forcing, then waiting for the watchdog"
        pkill -x "$APP_NAME" 2>/dev/null || true
        sleep 3
    fi
    pkill -f "screenoff-watchdog" 2>/dev/null || true
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP" "/Applications/$APP_NAME.app"
    echo "    installed: /Applications/$APP_NAME.app"
    echo ""
    echo "Launch with:  open -a $APP_NAME"
else
    echo ""
    echo "Built: $APP"
    echo "Run with:      open $APP"
    echo "Install with:  ./build.sh --install"
fi

echo ""
echo "Rescue command (if the screen is ever stuck off):"
echo "  $PWD/$MACOS_DIR/screenoff-fix"
