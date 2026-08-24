#!/bin/bash
#
# Build AudioCap.app (SwiftUI GUI), ad-hoc code-sign it, and produce a .dmg you
# can hand to a friend.
#
# Because this is ad-hoc signed (not notarized by Apple), on first launch your
# friend must right-click the app → Open (once) to get past Gatekeeper. After
# that it launches normally. See the README section "Sending it to a friend".
#
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="AudioCap"
BUNDLE_ID="com.local.audiocap"
VERSION="1.0"
BUILD="1"
MIN_OS="14.2"
USAGE_DESC="AudioCap records the audio your Mac is playing so it can be saved to a file. Audio is written only to the file you choose; nothing is sent anywhere."

export LAME_PREFIX="${LAME_PREFIX:-$(brew --prefix lame 2>/dev/null || echo /opt/homebrew/opt/lame)}"
export MPG123_PREFIX="${MPG123_PREFIX:-$(brew --prefix mpg123 2>/dev/null || echo /opt/homebrew/opt/mpg123)}"

missing=0
[ -f "$LAME_PREFIX/lib/libmp3lame.a" ]   || { echo "error: libmp3lame.a not found under $LAME_PREFIX (brew install lame)"   >&2; missing=1; }
[ -f "$MPG123_PREFIX/lib/libmpg123.a" ]  || { echo "error: libmpg123.a not found under $MPG123_PREFIX (brew install mpg123)" >&2; missing=1; }
[ "$missing" -eq 0 ] || exit 1

echo "Building release (GUI)…"
swift build -c release --product AudioCapApp 2>&1 | grep -v 'was built for newer' || true
BIN="$(swift build -c release --show-bin-path)/AudioCapApp"

DIST="dist"
APP="$DIST/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/AudioCapApp"

# Icon (regenerate if missing).
if [ ! -f "Resources/AppIcon.icns" ]; then
    ./scripts/make_icon.sh || true
fi
ICON_KEYS=""
if [ -f "Resources/AppIcon.icns" ]; then
    cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    ICON_KEYS="	<key>CFBundleIconFile</key><string>AppIcon</string>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>$APP_NAME</string>
	<key>CFBundleDisplayName</key><string>$APP_NAME</string>
	<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
	<key>CFBundleExecutable</key><string>AudioCapApp</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundleVersion</key><string>$BUILD</string>
	<key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSPrincipalClass</key><string>NSApplication</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
	<key>NSAudioCaptureUsageDescription</key><string>$USAGE_DESC</string>
$ICON_KEYS
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "Code-signing (ad-hoc)…"
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP"
codesign --verify --deep --strict "$APP" && echo "  signature verified"

# Build a drag-to-install DMG (app + Applications shortcut).
echo "Building DMG…"
STAGE="$DIST/.dmg-stage"
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DIST/$APP_NAME.dmg"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DIST/$APP_NAME.dmg" >/dev/null
rm -rf "$STAGE"

echo
echo "Done:"
echo "  App:  $APP"
echo "  DMG:  $DIST/$APP_NAME.dmg   ← send this to your friend"
