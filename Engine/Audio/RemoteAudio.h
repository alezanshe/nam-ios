#pragma once
#include "NamEngine.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct RemoteAudio RemoteAudio;
// AVAudioSession must be active and configured before creation.
RemoteAudio* remote_audio_create(double rate);
NamEngine* remote_audio_engine(RemoteAudio*);
int remote_audio_start(RemoteAudio*);
int remote_audio_stop(RemoteAudio*);
void remote_audio_destroy(RemoteAudio*);
#ifdef __cplusplus
}
#endif
