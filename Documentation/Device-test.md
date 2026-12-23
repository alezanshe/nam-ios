# Physical device validation

## Setup

- Sign and install the app with Xcode using your own development team. Record iPhone model, iOS version, app commit and Volt 176 firmware.
- Connect the Volt using USB-C with data and suitable power; use headphones or powered monitors at low volume. Disable hardware direct monitoring to hear the processed signal only.
- Start with no models, gate bypass, master -12 dB (or lower), input 1 and 128 frames. Confirm USB input/output route and meter response. Repeat input 2. Verify unused input does not bleed into the DSP path.
- Record actual sample rate, callback frames, I/O buffer duration, deadline misses and render errors. The displayed duration is **not** round-trip latency; deadline misses measure callback execution time against frame duration and are not an OS xrun count.
- Test mute/unmute, master ramps, cable disconnect, reconnect, interruption and stop/start. Verify no speaker fallback or loud transient.

## Models and scenes

- Use four known Full A2 mono NAM files at the negotiated hardware sample rate. Record SHA-256 and model architecture/settings for each. Start with one, then two, three and four; repeat with a mono WAV IR.
- Copy current scene to the other seven, edit per-slot gains/bypass, select via screen and MIDI PC/learn. Topology changes require stopped audio. Confirm no clicks, mismatched labels or changes to the other scenes when locally reordering a slot.
- Confirm preset names/asset labels survive restart and missing/unsupported files fail without audio activation. Test a 44.1 kHz NAM on 48 kHz USB (and vice versa); compare sustained tone, attacks and latency with native-rate use.
- Check soft gate sustain and hard gate closure with clean and high-gain models.
- Measure round-trip latency using a calibrated loopback or external interface and recorded transient/correlation, not speaker/microphone estimates.

## Sustained benchmark

Run for at least 20 minutes per target combination with representative guitar input, screen on, at 32/64/128/256/512 requested frames (use the actual negotiated value). Record thermal state at start/end, audible artifacts, callback misses/errors and exact model hashes. Report the lowest stable buffer, not the lowest requested buffer. Retry with background/foreground transitions.

| iPhone / iOS | models / IR | requested / actual frames | rate | duration | measured RTL | misses / errors | audible artifacts | thermal |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| | | | | | | | | |

Do not publish `v1.0.0-RC` until the physical and licensing gates are satisfied.
