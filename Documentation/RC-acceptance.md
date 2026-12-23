# v1.0.0-RC acceptance gates

- [ ] Pin and audit NAM Core revision supporting Full A2; notices bundled, final distribution/licensing review pending.
- [x] Offline wrapper inference agrees with upstream on pinned example models (relative/absolute tolerance 0.0002 × (1 + |reference|)); independent external-reference and physical-device renders remain pending.
- [x] Four serial slots with independent bypass and gains; stopped-only model replacement.
- [ ] USB input/output on physical iPhone with Volt 176; route changes and interruptions.
- [ ] Soft/hard gate tested for sustain, transients and noise.
- [x] Mono WAV IR convolution via upstream Linear; synthetic same-rate impulse regression.
- [ ] Rate adapter: validate mismatched model rates with offline regressions and physical quality/latency tests.
- [x] MIDI CC/PC, learn, expression and eight scenes implemented; physical controller validation remains pending.
- [x] Local preset persistence and model import implemented; physical iOS validation remains pending.
- [ ] Linux tests and unsigned iOS build pass on the final RC commit.
- [ ] Physical UI acceptance: Live/Rig/Presets/Setup navigation without stopping audio; Stage scene selection and mute; gain dial drag/reset/VoiceOver; stopped-only routing swaps; local NAM/IR library reuse across scenes and presets; iPhone portrait and iPad landscape layouts.
- [ ] Verify missing assets, invalid imports, interrupted drag, and incompatible live scene changes show safe errors without changing the active rig.
- [ ] Physical device: measure round-trip latency and sustained four-model performance; record device, model hashes, buffer sizes and dropouts.
- [ ] Signed installable build tested on device.

Do not tag a release candidate until these gates pass. Initial deployment target iOS 17.
