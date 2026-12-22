#include "RemoteAudio.h"
#include <AudioToolbox/AudioToolbox.h>
#include <algorithm>
#include <memory>
#include <vector>
struct RemoteAudio {
    AudioUnit unit=nullptr;
    NamEngine* engine=nullptr;
    std::vector<float> mono;
    ~RemoteAudio() {
        if(unit) { AudioOutputUnitStop(unit); AudioUnitUninitialize(unit); AudioComponentInstanceDispose(unit); }
        nam_engine_destroy(engine);
    }
};
static OSStatus render(void* context,AudioUnitRenderActionFlags* flags,
 const AudioTimeStamp* timestamp,UInt32,UInt32 frames,AudioBufferList* output) {
    auto* a=static_cast<RemoteAudio*>(context);
    if(!output) return kAudio_ParamError;
    for(UInt32 i=0;i<output->mNumberBuffers;++i) {
        auto& b=output->mBuffers[i];
        if(b.mData) std::fill_n(static_cast<unsigned char*>(b.mData),b.mDataByteSize,0);
    }
    if(frames>a->mono.size()) return kAudioUnitErr_TooManyFramesToProcess;
    AudioBufferList input{};
    input.mNumberBuffers=1;
    input.mBuffers[0]={1,frames*static_cast<UInt32>(sizeof(float)),a->mono.data()};
    auto status=AudioUnitRender(a->unit,flags,timestamp,1,frames,&input);
    if(status!=noErr)return status;
    nam_engine_process(a->engine,a->mono.data(),frames);
    for(UInt32 i=0;i<output->mNumberBuffers;++i) {
        auto& b=output->mBuffers[i];
        if(!b.mData)continue;
        auto* dst=static_cast<float*>(b.mData);
        auto channels=b.mNumberChannels;
        if(static_cast<size_t>(b.mDataByteSize)<static_cast<size_t>(frames)*channels*sizeof(float))return kAudio_ParamError;
        for(UInt32 f=0;f<frames;++f)for(UInt32 c=0;c<channels;++c)dst[f*channels+c]=a->mono[f];
    }
    return noErr;
}
extern "C" RemoteAudio* remote_audio_create(double rate) {
    try {
        auto a=std::make_unique<RemoteAudio>();
        AudioComponentDescription desc{kAudioUnitType_Output,kAudioUnitSubType_RemoteIO,kAudioUnitManufacturer_Apple,0,0};
        auto component=AudioComponentFindNext(nullptr,&desc);
        if(!component||AudioComponentInstanceNew(component,&a->unit)!=noErr)return nullptr;
        UInt32 enabled=1, maxFrames=4096;
        if(AudioUnitSetProperty(a->unit,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Input,1,&enabled,sizeof(enabled)))return nullptr;
        if(AudioUnitSetProperty(a->unit,kAudioUnitProperty_MaximumFramesPerSlice,kAudioUnitScope_Global,0,&maxFrames,sizeof(maxFrames)))return nullptr;
        AudioStreamBasicDescription fmt{};
        fmt.mSampleRate=rate; fmt.mFormatID=kAudioFormatLinearPCM;
        fmt.mFormatFlags=kAudioFormatFlagsNativeFloatPacked;
        fmt.mBytesPerPacket=4;fmt.mFramesPerPacket=1;fmt.mBytesPerFrame=4;fmt.mChannelsPerFrame=1;fmt.mBitsPerChannel=32;
        if(AudioUnitSetProperty(a->unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Output,1,&fmt,sizeof(fmt)))return nullptr;
        fmt.mChannelsPerFrame=2;fmt.mBytesPerFrame=8;fmt.mBytesPerPacket=8;
        if(AudioUnitSetProperty(a->unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&fmt,sizeof(fmt)))return nullptr;
        a->mono.resize(maxFrames);
        a->engine=nam_engine_create(rate,maxFrames);
        if(!a->engine)return nullptr;
        AURenderCallbackStruct cb{render,a.get()};
        if(AudioUnitSetProperty(a->unit,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&cb,sizeof(cb)))return nullptr;
        if(AudioUnitInitialize(a->unit))return nullptr;
        return a.release();
    }catch(...){return nullptr;}
}
extern "C" NamEngine* remote_audio_engine(RemoteAudio* a){return a?a->engine:nullptr;}
extern "C" int remote_audio_start(RemoteAudio* a){return a?AudioOutputUnitStart(a->unit):-1;}
extern "C" int remote_audio_stop(RemoteAudio* a){return a?AudioOutputUnitStop(a->unit):-1;}
extern "C" void remote_audio_destroy(RemoteAudio* a){delete a;}
