#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
DRIVER_BUNDLE="$BUILD_DIR/ScuttlebuttAudioFX4ch.driver"
APP_BUNDLE="$BUILD_DIR/Scuttlebutt FX.app"

mkdir -p "$BUILD_DIR"

echo "==> Building ScuttlebuttAudioFX4ch.driver (4ch CoreAudio HAL virtual loopback)..."
rm -rf "$BUILD_DIR/SimpleAUHost2ch.driver" "$BUILD_DIR/SimpleAUHost4ch.driver" "$BUILD_DIR/SimpleAUHost.app" "$BUILD_DIR/Scuttlebutt Audio FX.app" "$DRIVER_BUNDLE"
mkdir -p "$DRIVER_BUNDLE/Contents/MacOS"
cp "$ROOT_DIR/Driver/Info.plist" "$DRIVER_BUNDLE/Contents/Info.plist"

clang -bundle -O2 -std=c11 -Wall -Wextra -Werror \
    -framework CoreAudio \
    -framework CoreFoundation \
    "$ROOT_DIR/Driver/SimpleAUHost4ch.c" \
    -o "$DRIVER_BUNDLE/Contents/MacOS/ScuttlebuttAudioFX4ch"

codesign --force --sign - "$DRIVER_BUNDLE"
plutil -lint "$DRIVER_BUNDLE/Contents/Info.plist"

echo "==> Compiling & running HAL driver verification harness..."
clang -O2 -std=c11 -Wall -Wextra -Werror \
    -framework CoreAudio \
    -framework CoreFoundation \
    "$ROOT_DIR/Driver/test_driver.c" \
    -o "$BUILD_DIR/test_driver"

"$BUILD_DIR/test_driver" "$DRIVER_BUNDLE/Contents/MacOS/ScuttlebuttAudioFX4ch"

echo "==> Building Scuttlebutt FX SwiftPM release binary..."
cd "$ROOT_DIR"
swift build -c release ${SWIFT_BUILD_FLAGS:-}

BIN_DIR="$(swift build -c release ${SWIFT_BUILD_FLAGS:-} --show-bin-path)"
SWIFT_BIN="$BIN_DIR/SimpleAUHost"

echo "==> Assembling Scuttlebutt FX.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$SWIFT_BIN" "$APP_BUNDLE/Contents/MacOS/ScuttlebuttFX"
chmod +x "$APP_BUNDLE/Contents/MacOS/ScuttlebuttFX"

if [[ ! -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    echo "==> Generating AppIcon.icns..."
    swift "$ROOT_DIR/scripts/generate-icon.swift"
fi
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>ScuttlebuttFX</string>
	<key>CFBundleIdentifier</key>
	<string>com.scuttlebuttaudio.fx</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Scuttlebutt FX</string>
	<key>CFBundleDisplayName</key>
	<string>Scuttlebutt FX</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSMicrophoneUsageDescription</key>
	<string>Scuttlebutt FX needs audio input access to receive audio from virtual audio devices and audio interfaces.</string>
</dict>
</plist>
EOF

plutil -lint "$APP_BUNDLE/Contents/Info.plist"

cp -R "$DRIVER_BUNDLE" "$APP_BUNDLE/Contents/Resources/ScuttlebuttAudioFX4ch.driver"
cp "$ROOT_DIR/scripts/install-driver.sh" "$APP_BUNDLE/Contents/Resources/install-driver.sh"
cp "$ROOT_DIR/scripts/uninstall-driver.sh" "$APP_BUNDLE/Contents/Resources/uninstall-driver.sh"
chmod +x "$APP_BUNDLE/Contents/Resources/install-driver.sh" "$APP_BUNDLE/Contents/Resources/uninstall-driver.sh"

codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Build complete:"
echo "    App:    $APP_BUNDLE"
echo "    Driver: $DRIVER_BUNDLE"
