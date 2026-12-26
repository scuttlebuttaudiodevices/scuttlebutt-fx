# Scuttlebutt FX

[![CI](https://github.com/scuttlebuttaudiodevices/scuttlebutt-fx/actions/workflows/ci.yml/badge.svg)](https://github.com/scuttlebuttaudiodevices/scuttlebutt-fx/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-E3C27A.svg)](LICENSE)
[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-151618.svg)](#requirements)

A compact macOS Audio Unit & zero-latency DSP rack with a bundled 4-channel CoreAudio HAL virtual loopback driver (**SBFX 4ch Send**), designed for **Rekordbox → Scuttlebutt FX → Scuttlebutt Audio** with **zero Aggregate Device required**.

## Signal Flow

```
Rekordbox (Audio Device: SBFX 4ch Send)
 ├── Master Out (Ch 1–2: Main Left / Main Right)
 │    └── Main FX Chain (Built-In DSP + up to 16 AUv2/AUv3 plugins) → Master Gain / Mute
 │         └── Scuttlebutt Audio Ch 1–2 (Main Out / 3-Band EQ / Line Out)
 └── Headphones Out (Ch 3–4: Cue Left / Cue Right)
      └── Clean pass-through (NO FX, optional Sync Delay & Cue Volume)
           └── Scuttlebutt Audio Ch 3–4 (Cue Out / Headphone Amp)
```

## Features

- **4 Built-In Zero-Latency DSP Processors** (loaded automatically by default in unified rack slots alongside third-party Audio Units):
  - **Scratch Catcher**: 5-band phase-matched LR4+AP2 downward expander with Learn Noise Floor & per-band trims.
  - **EQ Squish**: 4-band parametric + dynamic EQ with HPF/LPF and live `Accelerate`/`vDSP` 2048-pt FFT phosphor CRT spectrum analyzer.
  - **Compressor**: dual-stage Peak + RMS mastering compressor with SC HPF, Stereo Link, Crest blend, Dry/Wet mix, and backlit analog VU gain-reduction needle meter.
  - **Mono**: 8 routing modes (`Mono (L+R)` default, `Stereo`, `Left/Right → Mono`, `Mono → L/R`, `Mid`, `Side`), Width, LR4 Bass Mono, Sum Trim (`0 / -3 / -6 dB`), Ø L/R, Swap L↔R, and semi-circular phase correlation gauge.
- **Hybrid Docked Wing Layout (125B Hardware Aesthetic)**:
  - Opens as a compact 125B-inspired stompbox strip with a collapsible I/O drawer and inline live activity meters on every slot card.
  - Click any built-in DSP to unfold its full faceplate wing inside the same Art-Deco chassis (or pop it out into a floating window).
  - **4 Switchable Enclosure Finishes**: *1946 Victor Black & Gold*, *Candy Green & Purple*, *Vintage Cream & Espresso*, and *Raw Silver & Ink*.
  - **7-Step Tapered Crescent Swell Knobs** matching the physical Scuttlebutt Audio V2 hardware artwork (`⌥`-drag for fine control, double-click to reset).
- **4 One-Click Era Presets** (`Audio → Era Presets` or header pill):
  - *Big Band Default* (`⇧⌘B`), *1930s Shellac (78 RPM)*, *1960s Hi-Fi Brass*, and *Transparent / Clean*.
- **Dual-Deck DJ Transport (`D1` | `D2`)**:
  - Compact side-by-side Play/Pause switches (`⇧⌘1` / `⇧⌘2`) supporting both **Virtual MIDI** (`Scuttlebutt FX MIDI`: `D1` = C3, `D2` = C#3) and **Direct Keystroke** (`Z` / `N` defaults for Rekordbox Performance Mode, plus `Space` / `Return`).
- **Background Menu Bar Operation**:
  - Closing the main window keeps audio & DSP running uninterrupted. Reopen anytime via the top-right **Menu Bar** waveform icon, the Dock, or **Window → Show Scuttlebutt FX** (`⌘1`).
- **Bundled `SBFX 4ch Send` Virtual Loopback Driver**:
  - Native CoreAudio `AudioServerPlugIn` exposing 4 labeled 32-bit float PCM channels (`Main Left`, `Main Right`, `Cue Left`, `Cue Right`), default 48 kHz.
- **Session Persistence**:
  - Auto-saves/restores `~/Library/Application Support/Scuttlebutt FX/last-session.sbfx.json` (plus Open/Save `.sbfx.json` sessions).

## Requirements

- macOS 14.0 (Sonoma) or later
- Apple Silicon or Intel Mac

## Install from Releases

Download the latest **`Scuttlebutt-FX-1.0.0.dmg`** or **`Scuttlebutt-FX-Installer.pkg`** from the [Releases](https://github.com/scuttlebuttaudiodevices/scuttlebutt-fx/releases) page.

> **Unsigned build note:** If macOS Gatekeeper warns when opening the `.pkg`, **Right-Click (or Control-Click)** `Scuttlebutt-FX-Installer.pkg`, choose **Open**, and confirm **Open** (or approve it in *System Settings → Privacy & Security*).

## 3-Step Setup: Rekordbox + Scuttlebutt Audio

1. **In Rekordbox → Preferences → Audio**:
   - Select **`SBFX 4ch Send`** as your single Audio Device.
   - Set **Master Output** → `Main Left / Main Right` (**Ch 1–2**).
   - Set **Headphones Output** → `Cue Left / Cue Right` (**Ch 3–4**).
2. **Launch `Scuttlebutt FX.app`**:
   - Confirm **IN** → `SBFX 4ch Send (Loopback)`.
   - Confirm **OUT** → `Scuttlebutt Audio (4ch Main/Cue)`.
   - The engine auto-starts **ON** (glowing red ruby pilot lamp) — grant Microphone access when macOS prompts.
3. **Optional — Map `D1` | `D2` Play/Pause**:
   - **Virtual MIDI** *(default, background-safe)*: In Rekordbox → **MIDI**, map Deck 1 Play/Pause to `D1` (`C3`) and Deck 2 Play/Pause to `D2` (`C#3`) from `Scuttlebutt FX MIDI`.
   - **Keystroke**: Expand the I/O drawer, switch `DJ PLAY` to **`KEY`**, pick your shortcuts (default `Z` / `N`), and grant Accessibility access once.

## Build from Source

```bash
chmod +x scripts/*.sh
./scripts/build.sh
```

Outputs:
- App: `build/Scuttlebutt FX.app`
- Driver: `build/ScuttlebuttAudioFX4ch.driver`

### Install / Uninstall Driver Only

```bash
sudo ./scripts/install-driver.sh
sudo ./scripts/uninstall-driver.sh
```

### Build Distributable Installer (`.pkg` & `.dmg`)

```bash
./scripts/build-installer.sh
```

Outputs:
- `build/Scuttlebutt-FX-Installer.pkg`
- `build/Scuttlebutt-FX-1.0.0.dmg` (includes the `.pkg`, `Uninstall Scuttlebutt FX.command`, and `Quick Start.txt`)

To sign for notarized distribution:

```bash
DEVELOPER_ID_APP="Developer ID Application: Your Name (TEAMID)" \
DEVELOPER_ID_INSTALLER="Developer ID Installer: Your Name (TEAMID)" \
./scripts/build-installer.sh
```

### Uninstall App & Driver

Run `./scripts/uninstall-all.sh` (or double-click `Uninstall Scuttlebutt FX.command` inside the `.dmg`). Saved sessions remain in `~/Library/Application Support/Scuttlebutt FX/`.

## Architecture

- `Driver/` — `ScuttlebuttAudioFX4ch.driver` CoreAudio `AudioServerPlugIn` (C11) + unit test harness (`test_driver.c`).
- `Sources/CAudioCore/` — lock-free real-time audio engine (`AUHostAudioEngine`) + 4 built-in DSP processors (`BuiltInDSP`).
- `Sources/SimpleAUHost/` — SwiftUI app, hardware theme/components, CoreMIDI & Keystroke DJ transport controller, session persistence, and Audio Unit hosting.
- `Tests/SimpleAUHostTests/` — Swift Testing suite covering audio routing, DSP math, FFT analyzer, presets, session serialization, and virtual MIDI.
- `installer/` & `scripts/` — build, driver install/uninstall, and `.pkg`/`.dmg` packaging scripts.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Released under the [MIT License](LICENSE).
