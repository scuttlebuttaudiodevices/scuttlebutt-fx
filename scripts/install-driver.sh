#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DRIVER="${1:-}"

if [[ -z "$SRC_DRIVER" ]]; then
    if [[ -d "$SCRIPT_DIR/ScuttlebuttAudioFX4ch.driver" ]]; then
        SRC_DRIVER="$SCRIPT_DIR/ScuttlebuttAudioFX4ch.driver"
    elif [[ -d "$SCRIPT_DIR/../build/ScuttlebuttAudioFX4ch.driver" ]]; then
        SRC_DRIVER="$SCRIPT_DIR/../build/ScuttlebuttAudioFX4ch.driver"
    else
        echo "Error: ScuttlebuttAudioFX4ch.driver not found. Run scripts/build.sh first." >&2
        exit 1
    fi
fi

DST_DIR="/Library/Audio/Plug-Ins/HAL"
DST_DRIVER="$DST_DIR/ScuttlebuttAudioFX4ch.driver"

for LEGACY_NAME in "SimpleAUHost2ch.driver" "SimpleAUHost4ch.driver"; do
    if [[ -d "$DST_DIR/$LEGACY_NAME" ]]; then
        echo "Removing legacy $DST_DIR/$LEGACY_NAME ..."
        rm -rf "$DST_DIR/$LEGACY_NAME"
    fi
done

echo "Installing ScuttlebuttAudioFX4ch.driver to $DST_DRIVER ..."
rm -rf "$DST_DRIVER"
cp -R "$SRC_DRIVER" "$DST_DRIVER"
chown -R root:wheel "$DST_DRIVER"
chmod -R 755 "$DST_DRIVER"

echo "Restarting coreaudiod..."
killall -9 coreaudiod 2>/dev/null || killall coreaudiod 2>/dev/null || true

echo "Installed Scuttlebutt Audio FX 4ch successfully."
