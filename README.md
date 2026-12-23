# NAM iOS

Native, offline guitar modeler for iPhone and iPad (iOS 17+).

## Signal path

USB input 1 or 2 → Soft/Hard/Bypass noise gate → four serial NAM slots → optional mono WAV cabinet IR → master gain/mute → USB output 1/2.

- SwiftUI, RemoteIO, CoreMIDI, C++23, pinned NeuralAmpModelerCore with A2 fast path enabled.
- Independent slot gain and bypass with ramps; reorder/import/remove while stopped.
- Eight editable scenes per preset; copy a scene to keep the topology identical for live switching.
- MIDI Program Change (0–7), CC learn, expression and selectable PC channel.
- Local JSON presets and offline assets. No cloud dependency.
- Adjustable requested buffer, actual I/O sample rate and callback frames, peak meters, render errors and deadline-miss counters.

## Build and tests

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel
ctest --test-dir build --output-on-failure

cmake -S Integration -B build-nam -DCMAKE_BUILD_TYPE=Release
cmake --build build-nam --parallel 2
ctest --test-dir build-nam --output-on-failure
```

Integration requires CMake 3.24+, a C++23 compiler and network access to the pinned NAM Core. GitHub Actions also generates and builds an unsigned iPhoneOS app on macOS, with a downloadable artifact. Signing and installation require an Apple development team.

## Status

Release candidate preparation, not a released or hardware-qualified product. USB operation, round-trip latency and four simultaneous Full A2 captures must be measured on an actual iPhone/Volt 176. Fixed-rate neural models use a preallocated, band-limited streaming rate adapter when the hardware rate differs (integer rates 8–192 kHz, ratio up to 4:1). Matching-rate models stay on the native fast path. Conversion adds algorithmic latency; mismatched-rate CPU and audible quality still need device tests. IRs are mono; NAM Core handles supported IR rate conversion. See [RC acceptance](Documentation/RC-acceptance.md) and [device test procedure](Documentation/Device-test.md).
