# RC validation
Build Linux integration in Release: cmake -S Integration -B build-nam -DCMAKE_BUILD_TYPE=Release && cmake --build build-nam --parallel 2.
Run build-nam/nam_bench model.nam optional-cab.wav with a licensed 48 kHz mono A2-Full fixture. CSV reports 1–4 slots, 32/64/128/256 frames, mean/p95/p99/max and deadline misses. Host timing is not iOS callback timing.
Run root CMake/CTest and unsigned iOS CI. Do not tag RC until signed device build, USB duplex, actual buffer size, round-trip latency, thermal soak, MIDI, scene transitions, upstream license review and reference equivalence are verified.
Topology and gate edits require stopped audio. Live scenes support matching topology and gate only. Bypass suspends model state after 5 ms fade; test reactivation transients. IR uses upstream WAV processor; profiling and optimization remain outstanding.
