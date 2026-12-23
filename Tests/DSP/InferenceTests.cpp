#include "Engine.hpp"
#include <array>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <vector>

namespace fs=std::filesystem;
static void check(bool result,const char* message) {
    if(!result)throw std::runtime_error(message);
}
static void little(std::ofstream& file,uint32_t n,int bytes) {
    for(int i=0;i<bytes;++i)file.put(static_cast<char>((n>>(8*i))&255));
}
static void wav(const fs::path& path) {
    std::ofstream f(path,std::ios::binary);
    f.write("RIFF",4);little(f,42,4);f.write("WAVEfmt ",8);little(f,16,4);
    little(f,1,2);little(f,1,2);little(f,48000,4);little(f,96000,4);little(f,2,2);little(f,16,2);
    f.write("data",4);little(f,6,4);little(f,16384,2);little(f,8192,2);little(f,0,2);
    check(bool(f),"Failed to write WAV fixture");
}
static void compare(const fs::path& path) {
    auto reference=nam::get_dsp(path);
    check(bool(reference),"Null reference model");
    const auto expected=reference->GetExpectedSampleRate();
    const double rate=expected>0?expected:48000.;
    constexpr int frames=256;
    reference->Reset(rate,frames);
    namios::NAMProcessor wrapped(path,rate,frames);
    std::vector<float> input(4096), actual, output(input.size());
    for(size_t i=0;i<input.size();++i)
        input[i]=.08f*std::sin(static_cast<float>(i)*.023f)+.03f*std::cos(static_cast<float>(i)*.087f);
    actual=input;
    for(size_t pos=0;pos<input.size();pos+=frames) {
        NAM_SAMPLE* in[]={input.data()+pos};
        NAM_SAMPLE* out[]={output.data()+pos};
        reference->process(in,out,frames);
    }
    const std::array<size_t,5> pattern{31,64,127,256,17};
    for(size_t pos=0,i=0;pos<actual.size();++i) {
        size_t n=std::min(pattern[i%pattern.size()],actual.size()-pos);
        wrapped.process(actual.data()+pos,n);pos+=n;
    }
    float maxError=0;
    for(size_t i=0;i<actual.size();++i) {
        check(std::isfinite(actual[i])&&std::isfinite(output[i]),"Non-finite model output");
        maxError=std::max(maxError,std::abs(output[i]-actual[i]));
        check(std::abs(output[i]-actual[i])<=.0002f*(1.f+std::abs(output[i])),"Reference mismatch");
    }
    std::cout<<path.filename()<<" max error "<<maxError<<'\n';
}
int main(int argc,char** argv) {
    if(argc!=5)return 2;
    try {
        for(int i=1;i<argc;++i)compare(argv[i]);
        {
            auto a2=nam::get_dsp(fs::path(argv[3]));
            const double rate=a2->GetExpectedSampleRate()>0?a2->GetExpectedSampleRate():48000.;
            namios::Engine chain;
            chain.prepare(rate,128);
            for(unsigned i=0;i<4;++i)chain.load(i,argv[3]);
            std::array<float,128> audio{};
            for(int block=0;block<16;++block) {
                for(size_t i=0;i<audio.size();++i)audio[i]=.05f*std::sin((block*128+i)*.03f);
                chain.process(audio.data(),audio.size());
                for(float x:audio)check(std::isfinite(x),"Four A2 chain non-finite");
            }
        }
        // Full A2 is trained at 48 kHz; run at 44.1 kHz and compare
        // arbitrary host block partitions with a separate identical instance.
        {
            namios::NAMProcessor a(argv[3],44100,64), b(argv[3],44100,256);
            check(a.latencySamples()>0,"Expected A2 rate adapter");
            std::vector<float> one(4096),two;
            for(size_t i=0;i<one.size();++i)one[i]=.08f*std::sin(i*.042f);
            two=one;
            a.process(one.data(),one.size());
            for(size_t p=0;p<two.size();) {
                const auto n=std::min<size_t>(17+p%199,two.size()-p);
                b.process(two.data()+p,n);p+=n;
            }
            for(size_t i=0;i<one.size();++i)
                check(std::isfinite(one[i])&&std::abs(one[i]-two[i])<=.0002f*(1.f+std::abs(one[i])),
                      "Resampled A2 partition mismatch");
        }
        const auto model=fs::current_path()/"test_linear.nam";
        const auto ir=fs::current_path()/"test_cab.wav";
        {
            std::ofstream f(model);
            f<<R"({"version":"0.7.0","architecture":"Linear","config":{"receptive_field":1,"bias":false},"weights":[0.5],"sample_rate":48000})";
            check(bool(f),"Failed to write NAM fixture");
        }
        wav(ir);
        namios::Engine engine;
        engine.prepare(48000,64);
        for(unsigned i=0;i<4;++i)engine.load(i,model);
        engine.loadIR(ir);
        std::array<float,128> signal{};
        signal[0]=.5f;
        engine.process(signal.data(),signal.size());
        check(std::abs(signal[0]-.015625f)<1e-6f,"Four-slot gain + IR first tap mismatch");
        check(std::abs(signal[1]-.0078125f)<1e-6f,"IR second tap mismatch");
        for(size_t i=2;i<signal.size();++i)check(std::abs(signal[i])<1e-6f,"Unexpected IR tail");
        for(unsigned i=0;i<4;++i)engine.configure(i,false,0,0);
        std::array<float,512> warm{};
        engine.process(warm.data(),warm.size());
        signal.fill(0);signal[0]=.5f;
        engine.process(signal.data(),signal.size());
        check(std::abs(signal[0]-.25f)<1e-6f,"Bypassed chain IR first tap mismatch");
        // WAV IRs are also valid serial slot processors.
        namios::Engine mixed;
        mixed.prepare(48000,64);
        mixed.load(0,model);
        mixed.load(1,ir);
        signal.fill(0);signal[0]=.5f;
        mixed.process(signal.data(),signal.size());
        check(std::abs(signal[0]-.125f)<1e-6f,"NAM plus WAV slot first tap mismatch");
        check(std::abs(signal[1]-.0625f)<1e-6f,"NAM plus WAV slot second tap mismatch");

        // Internal floating-point headroom must survive until the master gain.
        namios::Engine headroom;
        headroom.prepare(48000,64);
        headroom.load(0,model);
        headroom.configure(0,true,0,12);
        warm.fill(0);
        headroom.process(warm.data(),warm.size());
        signal.fill(0);signal[0]=.8f;
        headroom.process(signal.data(),signal.size());
        check(std::abs(signal[0]-.4f*std::pow(10.f,.6f))<1e-5f,"Premature internal clipping");
        fs::remove(model);fs::remove(ir);
    } catch(const std::exception& e) {std::cerr<<e.what()<<'\n';return 1;}
}

