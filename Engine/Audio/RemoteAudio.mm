#include "RemoteAudio.h"
#include "LiveGraph.hpp"
#include <AudioToolbox/AudioToolbox.h>
#include <mach/mach_time.h>
#include <mach/kern_return.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <memory>
#include <vector>

struct RemoteAudio {
    AudioUnit unit=nullptr;
    LiveGraph<NamEngine> graphs{nam_engine_destroy};
    bool fadeIn=false;
    std::vector<float> input, mono;
    std::vector<uint64_t> inputListStorage;
    UInt32 inputs=0, outputs=0, channel=0, maxFrames=4096;
    double rate=48000, nsPerTick=1;
    float gain=0, peakIn=0, peakOut=0;
    std::atomic<float> target{0.25118864f}, inputPeak{0}, outputPeak{0}, load{0};
    std::atomic<uint64_t> callbacks{0}, misses{0}, errors{0}, clips{0};
    std::atomic<uint32_t> frames{0};
    std::atomic<int32_t> lastError{0};
    ~RemoteAudio() {
        if(unit) { AudioOutputUnitStop(unit); AudioUnitUninitialize(unit); AudioComponentInstanceDispose(unit); }
    }
};
static_assert(std::atomic<float>::is_always_lock_free && std::atomic<uint64_t>::is_always_lock_free);
static OSStatus failure(RemoteAudio* a, OSStatus status) {
    a->errors.fetch_add(1,std::memory_order_relaxed);
    a->lastError.store(status,std::memory_order_relaxed);
    return status;
}
static OSStatus render(void* context,AudioUnitRenderActionFlags* flags,
 const AudioTimeStamp* timestamp,UInt32,UInt32 frames,AudioBufferList* output) {
    auto* a=static_cast<RemoteAudio*>(context);
    const auto start=mach_absolute_time();
    if(!output) return failure(a,kAudio_ParamError);
    for(UInt32 i=0;i<output->mNumberBuffers;++i) {
        auto& b=output->mBuffers[i];
        if(b.mData) std::fill_n(static_cast<unsigned char*>(b.mData),b.mDataByteSize,0);
    }
    if(frames>a->mono.size()) return failure(a,kAudioUnitErr_TooManyFramesToProcess);
    if(frames==0) return noErr;
    // The client ASBD is non-interleaved; require the matching output buffer shape.
    if(output->mNumberBuffers!=a->outputs) return failure(a,kAudio_ParamError);
    const UInt32 outCount=std::min(2u,a->outputs);
    for(UInt32 c=0;c<outCount;++c) {
        const auto& b=output->mBuffers[c];
        if(!b.mData || b.mNumberChannels!=1 || b.mDataByteSize<frames*sizeof(float))
            return failure(a,kAudio_ParamError);
    }
    auto* input=reinterpret_cast<AudioBufferList*>(a->inputListStorage.data());
    input->mNumberBuffers=a->inputs;
    for(UInt32 c=0;c<a->inputs;++c) {
        input->mBuffers[c]={1,frames*static_cast<UInt32>(sizeof(float)),
                            a->input.data()+static_cast<size_t>(c)*a->maxFrames};
    }
    AudioUnitRenderActionFlags inputFlags=0;
    auto status=AudioUnitRender(a->unit,&inputFlags,timestamp,1,frames,input);
    if(status!=noErr)return failure(a,status);
    const auto& inBuf=input->mBuffers[a->channel];
    if(!inBuf.mData || inBuf.mDataByteSize<frames*sizeof(float))
        return failure(a,kAudio_ParamError);
    const auto* src=static_cast<const float*>(inBuf.mData);
    float inPeak=0, outPeak=0;
    for(UInt32 f=0;f<frames;++f) {
        const float x=src[f];
        a->mono[f]=std::isfinite(x)?x:0.f;
        inPeak=std::max(inPeak,std::abs(a->mono[f]));
    }
    const bool switching=a->graphs.ready();
    nam_engine_process(a->graphs.active(),a->mono.data(),frames);
    // Fade down and up across the graph boundary without doubling DSP load.
    const UInt32 fadeCount=std::max(1u,std::min(frames,static_cast<UInt32>(a->rate*.005)));
    const float target=a->target.load(std::memory_order_relaxed);
    const float delta=1.f/static_cast<float>(std::max(1.,a->rate*.015));
    uint64_t clipped=0;
    for(UInt32 f=0;f<frames;++f) {
        a->gain+=std::clamp(target-a->gain,-delta,delta);
        const float x=a->mono[f];
        if(std::abs(x)>=.999f) ++clipped;
        float fade=1.f;
        if(a->fadeIn && f<fadeCount)fade*=static_cast<float>(f+1)/fadeCount;
        if(switching && f>=frames-fadeCount)fade*=static_cast<float>(frames-1-f)/fadeCount;
        const float y=std::isfinite(x)?std::clamp(x*a->gain*fade,-1.f,1.f):0.f;
        outPeak=std::max(outPeak,std::abs(y));
        for(UInt32 c=0;c<outCount;++c) {
            static_cast<float*>(output->mBuffers[c].mData)[f]=y;
        }
    }
    a->fadeIn=switching && a->graphs.swapAtBoundary();
    // Hold peaks briefly enough for a low-frequency UI poll; no main-thread callback.
    if(flags && outPeak>0.f)*flags &= ~kAudioUnitRenderAction_OutputIsSilence;
    const float decay=std::exp(-static_cast<float>(frames/(a->rate*.25)));
    a->peakIn=std::max(inPeak,a->peakIn*decay); a->peakOut=std::max(outPeak,a->peakOut*decay);
    const double ratio=(mach_absolute_time()-start)*a->nsPerTick*a->rate/(1e9*frames);
    a->callbacks.fetch_add(1,std::memory_order_relaxed);
    if(ratio>1.)a->misses.fetch_add(1,std::memory_order_relaxed);
    if(clipped)a->clips.fetch_add(clipped,std::memory_order_relaxed);
    a->frames.store(frames,std::memory_order_relaxed);
    a->inputPeak.store(a->peakIn,std::memory_order_relaxed);
    a->outputPeak.store(a->peakOut,std::memory_order_relaxed);
    a->load.store(static_cast<float>(ratio*100),std::memory_order_relaxed);
    return noErr;
}
extern "C" RemoteAudio* remote_audio_create(double rate, uint32_t input_channels, uint32_t output_channels, uint32_t channel, int32_t* error) {
    auto fail=[error](OSStatus e)->RemoteAudio* { if(error)*error=e; return nullptr; };
    if(error)*error=0;
    if(!std::isfinite(rate)||rate<=0)return fail(kAudio_ParamError);
    if(!input_channels||input_channels>32||channel>=input_channels||!output_channels||output_channels>32)
        return fail(kAudio_ParamError);
    try {
        auto a=std::make_unique<RemoteAudio>();
        a->rate=rate; a->inputs=input_channels; a->outputs=output_channels; a->channel=channel;
        mach_timebase_info_data_t tb{};
        if(mach_timebase_info(&tb)!=KERN_SUCCESS || !tb.denom)return fail(kAudio_ParamError);
        a->nsPerTick=static_cast<double>(tb.numer)/tb.denom;
        AudioComponentDescription desc{kAudioUnitType_Output,kAudioUnitSubType_RemoteIO,kAudioUnitManufacturer_Apple,0,0};
        auto component=AudioComponentFindNext(nullptr,&desc);
        if(!component)return fail(kAudio_ParamError);
        OSStatus s=AudioComponentInstanceNew(component,&a->unit);
        if(s)return fail(s);
        UInt32 enabled=1, maxFrames=a->maxFrames;
        if((s=AudioUnitSetProperty(a->unit,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Input,1,&enabled,sizeof(enabled))))return fail(s);
        if((s=AudioUnitSetProperty(a->unit,kAudioUnitProperty_MaximumFramesPerSlice,kAudioUnitScope_Global,0,&maxFrames,sizeof(maxFrames))))return fail(s);
        AudioStreamBasicDescription fmt{};
        fmt.mSampleRate=rate; fmt.mFormatID=kAudioFormatLinearPCM;
        fmt.mFormatFlags=kAudioFormatFlagsNativeFloatPacked|kAudioFormatFlagIsNonInterleaved;
        fmt.mFramesPerPacket=1; fmt.mBitsPerChannel=32;
        fmt.mBytesPerFrame=sizeof(float); fmt.mBytesPerPacket=sizeof(float);
        fmt.mChannelsPerFrame=a->inputs;
        if((s=AudioUnitSetProperty(a->unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Output,1,&fmt,sizeof(fmt))))return fail(s);
        fmt.mChannelsPerFrame=a->outputs;
        if((s=AudioUnitSetProperty(a->unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&fmt,sizeof(fmt))))return fail(s);
        a->mono.resize(a->maxFrames);
        a->input.resize(static_cast<size_t>(a->maxFrames)*a->inputs);
        const size_t listBytes=offsetof(AudioBufferList,mBuffers)+sizeof(AudioBuffer)*a->inputs;
        a->inputListStorage.resize((listBytes+sizeof(uint64_t)-1)/sizeof(uint64_t));
        auto* initial=nam_engine_create(rate,a->maxFrames);
        if(!initial)return fail(kAudio_ParamError);
        if(!a->graphs.initialize(initial)){nam_engine_destroy(initial);return fail(kAudio_ParamError);}
        AURenderCallbackStruct cb{render,a.get()};
        if((s=AudioUnitSetProperty(a->unit,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&cb,sizeof(cb))))return fail(s);
        if((s=AudioUnitInitialize(a->unit)))return fail(s);
        return a.release();
    }catch(...){return fail(kAudio_ParamError);}
}
extern "C" NamEngine* remote_audio_engine(RemoteAudio* a){return a?a->graphs.control():nullptr;}
extern "C" int remote_audio_replace_engine(RemoteAudio* a,NamEngine* next){
    return a && next && a->graphs.publish(next) ? 0 : -1;
}
extern "C" int remote_audio_start(RemoteAudio* a){return a?AudioOutputUnitStart(a->unit):-1;}
extern "C" int remote_audio_stop(RemoteAudio* a){return a?AudioOutputUnitStop(a->unit):-1;}
extern "C" void remote_audio_set_output(RemoteAudio* a,float db,int muted) {
    if(a && std::isfinite(db))a->target.store(muted?0.f:std::pow(10.f,std::clamp(db,-60.f,0.f)/20.f),std::memory_order_relaxed);
}
extern "C" void remote_audio_stats(RemoteAudio* a,RemoteAudioStats* s) {
    if(!a||!s)return;
    a->graphs.collect();
    *s={a->callbacks.load(),a->misses.load(),a->errors.load(),a->clips.load(),
        a->frames.load(),a->inputs,a->outputs,a->lastError.load(),
        a->inputPeak.load(),a->outputPeak.load(),a->load.load()};
}
extern "C" void remote_audio_destroy(RemoteAudio* a){delete a;}

