#!/usr/bin/env bash
set -euo pipefail

DST_DIR="/Library/Audio/Plug-Ins/HAL"
DST_DRIVER="$DST_DIR/ScuttlebuttAudioFX4ch.driver"

if [[ -d "$DST_DRIVER" ]]; then
    echo "Removing $DST_DRIVER ..."
    rm -rf "$DST_DRIVER"
else
    echo "ScuttlebuttAudioFX4ch.driver is not installed."
fi

for LEGACY_NAME in "SimpleAUHost2ch.driver" "SimpleAUHost4ch.driver"; do
    if [[ -d "$DST_DIR/$LEGACY_NAME" ]]; then
        echo "Removing legacy $DST_DIR/$LEGACY_NAME ..."
        rm -rf "$DST_DIR/$LEGACY_NAME"
    fi
done

echo "Restarting coreaudiod..."
killall -9 coreaudiod 2>/dev/null || killall coreaudiod 2>/dev/null || true

echo "Uninstalled Scuttlebutt Audio FX 4ch successfully."
