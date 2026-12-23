# NAM iOS

Native, offline guitar modeler for iPhone and iPad (iOS 17+).

## Signal path

USB input 1 or 2 → Soft/Hard/Bypass noise gate → four serial NAM/WAV slots → optional mono WAV cabinet IR → master gain/mute → USB output 1/2.

- SwiftUI, RemoteIO, CoreMIDI, C++23, pinned NeuralAmpModelerCore with A2 fast path enabled.
- Independent slot gain and bypass with ramps; import, remove and reorder NAM captures or WAV IRs while playing. Topology changes prepare a replacement graph on the control thread and fade across a render boundary.
- Eight editable scenes per preset; switch different topologies live. Failed model/IR loading preserves the previous graph. Floating-point headroom is retained until the hardware master output.
- MIDI Program Change (0–7), CC learn, expression and selectable PC channel.
- Local JSON presets and offline assets. No cloud dependency.
- Background USB audio while the rig is running, including screen lock; a genuine route change/interruption stops audio.
- Adjustable requested buffer, actual I/O sample rate and callback frames, peak meters, render errors and deadline-miss counters.

## Interface

Rig opens directly into the compact signal chain; tap a block to edit it, use its power control to bypass, or drag slots to reorder while playing. Live provides performance-oriented scene pads and bypass controls. Presets and Setup keep file management and hardware/MIDI configuration separate. The native launch storyboard and original app icon are bundled by XcodeGen.

## Build and tests

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel
ctest --test-dir build --output-on-failure

cmake -S Integration -B build-nam -DCMAKE_BUILD_TYPE=Release
cmake --build build-nam --parallel 2
ctest --test-dir build-nam --output-on-failure
```

Integration requires CMake 3.24+, a C++23 compiler and network access to the pinned NAM Core. GitHub Actions also generates and builds an unsigned iPhoneOS app on macOS, with downloadable `unsigned-ios-app` and `unsigned-ios-ipa` artifacts. To package a locally built app:

```sh
bash Scripts/package-ipa.sh build-app/Build/Products/Release-iphoneos/NamIOS.app ~/Desktop/NamIOS.ipa
```

The IPA is unsigned and must be signed for installation. The packager checks the compiled launch storyboard and the background audio mode. To validate background audio on hardware, start an active rig with the USB interface connected, return to the Home Screen, lock the device for at least one minute while playing, unlock and check continuity and callback counters. Verify that disconnect still stops audio. Force-quitting the app or system audio interruptions can stop playback. See [UI acceptance checks](Documentation/UI-acceptance.md) for physical-device layout testing.

## Status

Release candidate preparation, not a released or hardware-qualified product. USB operation, round-trip latency and four simultaneous Full A2 captures must be measured on an actual iPhone/Volt 176. Fixed-rate neural models use a preallocated, band-limited streaming rate adapter when the hardware rate differs (integer rates 8–192 kHz, ratio up to 4:1). Matching-rate models stay on the native fast path. Conversion adds algorithmic latency; mismatched-rate CPU and audible quality still need device tests. IR processing is mono; imported stereo WAV IRs are averaged to mono at their source sample rate (24-bit PCM), with a 65536-sample limit per channel on import. NAM Core handles supported IR rate conversion. See [RC acceptance](Documentation/RC-acceptance.md) and [device test procedure](Documentation/Device-test.md).


