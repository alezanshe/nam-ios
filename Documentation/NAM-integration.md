# NAM integration

Upstream: https://github.com/sdatkinson/NeuralAmpModelerCore

Inspected upstream NAM/dsp.h, NAM/get_dsp.h and CMakeLists.txt. The current API supports mono/multichannel process buffers, Reset(rate, maxFrames), and optional specialized A2 fast path (NAM_ENABLE_A2_FAST). NAMProcessor wraps the inspected API; it is not yet linked or compiled against upstream.

Next steps: pin an audited upstream commit including dependencies; build the core sources for Linux and iOS (upstream top-level CMake rejects iOS); enable A2 fast path consistently; verify ARM64 compilation and numerical equivalence. Do not claim real-time safety until upstream allocation behavior and timings are tested. Sample-rate mismatch currently rejects models without native adaptation; a resampler is still required. MonoIR is a reference FIR only, not a production WAV loader or optimized convolver.
