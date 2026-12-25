# Contributing to Scuttlebutt FX

Thanks for contributing to **Scuttlebutt FX**!

## Prerequisites

- macOS 14.0 (Sonoma) or later
- Xcode 15+ or Apple Command Line Tools (`xcode-select --install`)

## Build Locally

Build the 4-channel CoreAudio HAL driver, run its verification harness, compile the SwiftPM release binary, and assemble `build/Scuttlebutt FX.app`:

```bash
./scripts/build.sh
```

Build the distributable `.pkg` installer and `.dmg` disk image:

```bash
./scripts/build-installer.sh
```

## Run Tests

With full Xcode installed:

```bash
swift test
```

With **Command Line Tools only** (no `XCTest.framework`):

```bash
swift test --enable-swift-testing --disable-xctest \
  -Xswiftc -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib
```

## Real-Time Audio Safety Guidelines

All code inside `Sources/CAudioCore/` render paths (`RenderChainInternal`, `BuiltInDSPProcessStereo`) and `Driver/SimpleAUHost4ch.c` IO callbacks must remain strictly real-time safe:

- **No heap allocations** (`malloc`, `calloc`, ObjC object creation)
- **No blocking locks** (use lock-free atomics or `os_unfair_lock_trylock` with safe fallbacks)
- **No Objective-C messaging or file/network I/O** on the audio thread
- Keep DSP processors zero-latency where possible and add unit tests in `Tests/SimpleAUHostTests/` for any new processing behavior.

## Submitting Changes

1. Fork the repository and create a feature branch.
2. Verify `./scripts/build.sh` and the test suite pass with zero warnings.
3. Open a pull request describing the change and how you tested it.
