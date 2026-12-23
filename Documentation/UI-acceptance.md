# UI acceptance checks

Use a real iPhone (preferably the iPhone 16 Pro) and iPad before qualifying the RC.
The launch screen is included as a storyboard rather than relying on legacy
screen-size compatibility. The IPA packager guards against a missing compiled
launch interface; that does not replace checking the rendered app on hardware.

- Install build 2 over the previous signed test app with the same bundle ID and
  signing identity. Avoid uninstalling first if saved rigs/captures must be retained.
- Confirm the app fills the native screen without letterboxing or magnification,
  respects Dynamic Island/home indicator and rotates without clipping.
- Rig: verify four slots, gate and IR fit into the compact chain; check long NAM
  filenames, text sizes and VoiceOver, and both tap targets on each card.
- Tap an empty slot, import a NAM, choose a local capture, adjust input/output,
  reset gains and reorder while stopped (drag or Earlier/Later). Reject external
  or outdated drag payloads. Repeat with a cabinet WAV.
- Live: select and copy scenes, bypass a slot, adjust master and use mute/stop.
  A scene with changed topology/gate must require stopping audio. The error
  must remain visible; unchanged topology scene switching must work.
- Setup: use USB input 1 and requested buffer, connect MIDI and learn CC/PC;
  confirm metering, clipping/timing diagnostics and route errors.
- Check keyboard/search/file importer and close the editor; opening and closing
  sheets must not interrupt running audio.
- On iPad, confirm the grid expands to four slots per row and content stays
  centered without enormous controls.
