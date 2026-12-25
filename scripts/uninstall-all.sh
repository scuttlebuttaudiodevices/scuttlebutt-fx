#!/usr/bin/env bash
set -euo pipefail

echo "=== Scuttlebutt FX Uninstaller ==="
echo "This will remove:"
echo "  - /Applications/Scuttlebutt FX.app (and legacy /Applications/Scuttlebutt Audio FX.app if present)"
echo "  - /Library/Audio/Plug-Ins/HAL/ScuttlebuttAudioFX4ch.driver (and any legacy SimpleAUHost drivers)"
echo ""
read -r -p "Continue? [y/N] " REPLY
case "$REPLY" in
    [yY][eE][sS]|[yY]) ;;
    *) echo "Cancelled."; exit 0 ;;
esac

echo "Closing running Scuttlebutt FX processes..."
pkill -x "ScuttlebuttFX" 2>/dev/null || true
pkill -x "ScuttlebuttAudioFX" 2>/dev/null || true

echo "Removing application bundles and CoreAudio driver (administrator password required)..."
sudo rm -rf "/Applications/Scuttlebutt FX.app"
sudo rm -rf "/Applications/Scuttlebutt Audio FX.app"

HAL_DIR="/Library/Audio/Plug-Ins/HAL"
sudo rm -rf "$HAL_DIR/ScuttlebuttAudioFX4ch.driver"
sudo rm -rf "$HAL_DIR/SimpleAUHost2ch.driver"
sudo rm -rf "$HAL_DIR/SimpleAUHost4ch.driver"

echo "Restarting coreaudiod..."
sudo killall -9 coreaudiod 2>/dev/null || sudo killall coreaudiod 2>/dev/null || true

echo ""
echo "Uninstall complete."
echo "Note: Your saved sessions were preserved in:"
echo "  ~/Library/Application Support/Scuttlebutt FX/"
echo "Delete that folder manually if you want to remove saved presets/sessions as well."
