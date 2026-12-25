#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
INSTALLER_RES_DIR="$ROOT_DIR/installer"
STAGE_DIR="$BUILD_DIR/.pkg-stage"
VERSION="1.0.0"
ARCH="$(uname -m)"

APP_BUNDLE="$BUILD_DIR/Scuttlebutt FX.app"
DRIVER_BUNDLE="$BUILD_DIR/ScuttlebuttAudioFX4ch.driver"
OUT_PKG="$BUILD_DIR/Scuttlebutt-FX-Installer.pkg"
OUT_DMG="$BUILD_DIR/Scuttlebutt-FX-${VERSION}.dmg"

if [[ "${SKIP_APP_BUILD:-0}" != "1" ]]; then
    "$ROOT_DIR/scripts/build.sh"
fi

if [[ ! -d "$APP_BUNDLE" || ! -d "$DRIVER_BUNDLE" ]]; then
    echo "Error: Expected built bundles not found in $BUILD_DIR" >&2
    exit 1
fi

# Optional Developer ID signing for notarized public distribution
if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
    echo "==> Signing driver and app with Developer ID: $DEVELOPER_ID_APP"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" "$DRIVER_BUNDLE"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" "$APP_BUNDLE/Contents/Resources/ScuttlebuttAudioFX4ch.driver"
    codesign --force --deep --options runtime --timestamp --sign "$DEVELOPER_ID_APP" "$APP_BUNDLE"
    codesign --verify --deep --strict "$APP_BUNDLE"
fi

cleanup() {
    rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

rm -rf "$STAGE_DIR" "$OUT_PKG" "$OUT_DMG"
mkdir -p "$STAGE_DIR/app-root/Applications" \
         "$STAGE_DIR/app-scripts" \
         "$STAGE_DIR/driver-root/Library/Audio/Plug-Ins/HAL" \
         "$STAGE_DIR/driver-scripts" \
         "$STAGE_DIR/dmg-root"

echo "==> Staging Scuttlebutt FX.app component..."
cp -R "$APP_BUNDLE" "$STAGE_DIR/app-root/Applications/Scuttlebutt FX.app"

cat > "$STAGE_DIR/app-scripts/preinstall" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

pkill -x "ScuttlebuttFX" 2>/dev/null || true
pkill -x "ScuttlebuttAudioFX" 2>/dev/null || true

if [[ -d "/Applications/Scuttlebutt Audio FX.app" ]]; then
    rm -rf "/Applications/Scuttlebutt Audio FX.app"
fi
exit 0
EOF
chmod 755 "$STAGE_DIR/app-scripts/preinstall"

APP_PLIST="$STAGE_DIR/app-components.plist"
pkgbuild --analyze --root "$STAGE_DIR/app-root" "$APP_PLIST" >/dev/null
python3 - "$APP_PLIST" <<'PY'
import plistlib, sys
path = sys.argv[1]
with open(path, "rb") as f:
    data = plistlib.load(f)
for entry in data:
    entry["BundleIsRelocatable"] = False
with open(path, "wb") as f:
    plistlib.dump(data, f)
PY

pkgbuild \
    --root "$STAGE_DIR/app-root" \
    --component-plist "$APP_PLIST" \
    --scripts "$STAGE_DIR/app-scripts" \
    --identifier "com.scuttlebuttaudio.fx.app" \
    --version "$VERSION" \
    --install-location "/" \
    "$STAGE_DIR/ScuttlebuttFX-App.pkg"

echo "==> Staging ScuttlebuttAudioFX4ch.driver component..."
cp -R "$DRIVER_BUNDLE" "$STAGE_DIR/driver-root/Library/Audio/Plug-Ins/HAL/ScuttlebuttAudioFX4ch.driver"

cat > "$STAGE_DIR/driver-scripts/preinstall" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

HAL_DIR="/Library/Audio/Plug-Ins/HAL"
for LEGACY in "SimpleAUHost2ch.driver" "SimpleAUHost4ch.driver" "ScuttlebuttAudioFX4ch.driver"; do
    if [[ -d "$HAL_DIR/$LEGACY" ]]; then
        rm -rf "$HAL_DIR/$LEGACY"
    fi
done
exit 0
EOF
chmod 755 "$STAGE_DIR/driver-scripts/preinstall"

cat > "$STAGE_DIR/driver-scripts/postinstall" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

DST_DRIVER="/Library/Audio/Plug-Ins/HAL/ScuttlebuttAudioFX4ch.driver"
if [[ -d "$DST_DRIVER" ]]; then
    chown -R root:wheel "$DST_DRIVER"
    chmod -R 755 "$DST_DRIVER"
fi

killall -9 coreaudiod 2>/dev/null || killall coreaudiod 2>/dev/null || true
exit 0
EOF
chmod 755 "$STAGE_DIR/driver-scripts/postinstall"

DRIVER_PLIST="$STAGE_DIR/driver-components.plist"
pkgbuild --analyze --root "$STAGE_DIR/driver-root" "$DRIVER_PLIST" >/dev/null
python3 - "$DRIVER_PLIST" <<'PY'
import plistlib, sys
path = sys.argv[1]
with open(path, "rb") as f:
    data = plistlib.load(f)
for entry in data:
    entry["BundleIsRelocatable"] = False
with open(path, "wb") as f:
    plistlib.dump(data, f)
PY

pkgbuild \
    --root "$STAGE_DIR/driver-root" \
    --component-plist "$DRIVER_PLIST" \
    --scripts "$STAGE_DIR/driver-scripts" \
    --identifier "com.scuttlebuttaudio.fx.driver" \
    --version "$VERSION" \
    --install-location "/" \
    "$STAGE_DIR/ScuttlebuttFX-Driver.pkg"

echo "==> Writing installer distribution XML..."
cat > "$STAGE_DIR/distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>Scuttlebutt FX</title>
    <options customize="allow" require-scripts="false" hostArchitectures="${ARCH}"/>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <volume-check>
        <allowed-os-versions>
            <os-version min="14.0"/>
        </allowed-os-versions>
    </volume-check>
    <welcome file="welcome.html"/>
    <conclusion file="conclusion.html"/>
    <choices-outline>
        <line choice="choice_app"/>
        <line choice="choice_driver"/>
    </choices-outline>
    <choice id="choice_app"
            title="Scuttlebutt FX Application"
            description="Installs Scuttlebutt FX.app into /Applications."
            start_selected="true">
        <pkg-ref id="com.scuttlebuttaudio.fx.app"/>
    </choice>
    <choice id="choice_driver"
            title="Scuttlebutt Audio FX 4ch Driver"
            description="Installs the 4-channel CoreAudio virtual loopback driver into /Library/Audio/Plug-Ins/HAL/ and restarts coreaudiod."
            start_selected="true">
        <pkg-ref id="com.scuttlebuttaudio.fx.driver"/>
    </choice>
    <pkg-ref id="com.scuttlebuttaudio.fx.app" version="${VERSION}" onConclusion="none">ScuttlebuttFX-App.pkg</pkg-ref>
    <pkg-ref id="com.scuttlebuttaudio.fx.driver" version="${VERSION}" onConclusion="none">ScuttlebuttFX-Driver.pkg</pkg-ref>
</installer-gui-script>
EOF

echo "==> Building product installer PKG..."
PRODUCTBUILD_ARGS=(
    --distribution "$STAGE_DIR/distribution.xml"
    --resources "$INSTALLER_RES_DIR"
    --package-path "$STAGE_DIR"
)
if [[ -n "${DEVELOPER_ID_INSTALLER:-}" ]]; then
    echo "==> Signing PKG with Developer ID Installer: $DEVELOPER_ID_INSTALLER"
    PRODUCTBUILD_ARGS+=(--sign "$DEVELOPER_ID_INSTALLER")
fi
PRODUCTBUILD_ARGS+=("$OUT_PKG")
productbuild "${PRODUCTBUILD_ARGS[@]}"

echo "==> Assembling distributable DMG..."
cp "$OUT_PKG" "$STAGE_DIR/dmg-root/Scuttlebutt-FX-Installer.pkg"
cp "$ROOT_DIR/scripts/uninstall-all.sh" "$STAGE_DIR/dmg-root/Uninstall Scuttlebutt FX.command"
chmod 755 "$STAGE_DIR/dmg-root/Uninstall Scuttlebutt FX.command"

cat > "$STAGE_DIR/dmg-root/Quick Start.txt" <<'EOF'
SCUTTLEBUTT FX v1.0.0 — QUICK START
===================================

1. INSTALL
   Double-click "Scuttlebutt-FX-Installer.pkg" to install both:
     - Scuttlebutt FX.app -> /Applications/
     - Scuttlebutt Audio FX 4ch driver -> /Library/Audio/Plug-Ins/HAL/

   Note (Unsigned Build): On another Mac, if macOS Gatekeeper blocks the
   installer, Right-Click (or Control-Click) "Scuttlebutt-FX-Installer.pkg",
   choose "Open", and click "Open" again (or approve it in System Settings ->
   Privacy & Security).

2. REKORDBOX SETUP
   - Preferences -> Audio -> Audio Device: "Scuttlebutt Audio FX 4ch"
   - Master Output: Ch 1-2 (Main Left / Main Right)
   - Headphones Output: Ch 3-4 (Cue Left / Cue Right)

3. SCUTTLEBUTT FX SETUP
   - Launch "Scuttlebutt FX" from /Applications
   - IN:  Scuttlebutt Audio FX 4ch (Loopback)
   - OUT: Scuttlebutt Audio (4ch Main/Cue)
   - Click ON (grant Microphone permission when prompted)

4. UNINSTALL
   Double-click "Uninstall Scuttlebutt FX.command" to remove the app and driver.
   Saved sessions remain safely in ~/Library/Application Support/Scuttlebutt FX/.
EOF

hdiutil create \
    -volname "Scuttlebutt FX ${VERSION}" \
    -srcfolder "$STAGE_DIR/dmg-root" \
    -ov -format UDZO \
    "$OUT_DMG"

echo "==> Installer build complete:"
ls -lh "$OUT_PKG" "$OUT_DMG"
