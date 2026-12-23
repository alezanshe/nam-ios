#pragma once
#include "NamEngine.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct RemoteAudio RemoteAudio;
typedef struct RemoteAudioStats {
    uint64_t callbacks, deadline_misses, render_errors, clipped_samples;
    uint32_t frames, input_channels, output_channels;
    int32_t last_error;
    float input_peak, output_peak, load_percent;
} RemoteAudioStats;
// Active AVAudioSession required. Channel index is zero-based.
RemoteAudio* remote_audio_create(double rate, uint32_t input_channels, uint32_t output_channels, uint32_t input_channel, int32_t* error);
// Serialized control thread only. Replacement takes ownership on success of a fully
// prepared engine; its lifetime is independent of the realtime callback.
NamEngine* remote_audio_engine(RemoteAudio*);
int remote_audio_replace_engine(RemoteAudio*, NamEngine*);
int remote_audio_start(RemoteAudio*);
int remote_audio_stop(RemoteAudio*);
void remote_audio_set_output(RemoteAudio*, float gain_db, int muted);
void remote_audio_stats(RemoteAudio*, RemoteAudioStats*);
void remote_audio_destroy(RemoteAudio*);
#ifdef __cplusplus
}
#endif

