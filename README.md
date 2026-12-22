# NAM iOS

Native offline guitar modeler for iPhone and iPad.

## MVP requirements
- USB full-duplex audio (reference hardware: UA Volt 176).
- Built-in noise gate with Soft, Hard and Bypass modes.
- Four independent, reorderable serial NAM slots, targeting Full A2 support and simultaneous operation subject to hardware benchmarks.
- Independent optional WAV IR convolver after NAM slots.
- CoreMIDI: CC, PC, MIDI Learn, expression and scene switching.
- Local presets and eight scenes per preset.

## Architecture
SwiftUI frontend, Objective-C++ bridge, C++ DSP, RemoteIO audio backend, CoreMIDI, XcodeGen project configuration. No cloud dependency.

## Real-time constraints
No allocation, locks, file I/O or logging in render callback. Load models off the audio thread. Validate model sample rates and resample when necessary. Measure actual hardware buffer and round-trip latency.

## First milestone
1. Verify upstream NAM Core Full A2 support and licenses; pin a compatible revision.
2. Build offline ARM64 inference harness and compare against reference output.
3. Implement USB audio passthrough and measure latency.
4. Benchmark one through four Full A2 models at 48 kHz and 32/64/128/256-frame buffers; measure sustained performance and thermal behavior.
5. Implement gate, slots, IR and MIDI.

## Status
Specification only. No audio engine or iOS build has been validated yet.
