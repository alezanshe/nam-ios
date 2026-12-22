#pragma once
#include "NAMProcessor.hpp"
#include <array>
#include <memory>
#include <algorithm>
#include <cmath>
namespace namios {
// All configuration calls require a stopped audio unit.
class Engine {
public:
    void prepare(double rate,int frames) {
        rate_=rate; frames_=frames;
        chain_.gate.prepare(static_cast<float>(rate),NoiseGate::Mode::Bypass);
    }
    void load(unsigned index,const std::filesystem::path& path) {
        if(index>=4) throw std::out_of_range("Slot");
        auto next=std::make_unique<NAMProcessor>(path,rate_,frames_);
        models_[index]=std::move(next);
        chain_.slots[index].processor=models_[index].get();
        chain_.slots[index].enabled=true;
    }
    void loadIR(const std::filesystem::path& path) {
        ir_=std::make_unique<NAMProcessor>(path,rate_,frames_);
    }
    void clearIR() noexcept { ir_.reset(); }
    void clear(unsigned index) {
        if(index>=4) throw std::out_of_range("Slot");
        chain_.slots[index]={}; models_[index].reset();
    }
    void configure(unsigned index,bool enabled,float inDb,float outDb) {
        if(index>=4 || !std::isfinite(inDb) || !std::isfinite(outDb)) throw std::invalid_argument("Slot parameters");
        auto& s=chain_.slots[index];
        s.enabled=enabled;
        s.inputGain=std::pow(10.f,std::clamp(inDb,-60.f,24.f)/20.f);
        s.outputGain=std::pow(10.f,std::clamp(outDb,-60.f,24.f)/20.f);
    }
    void swapSlots(unsigned a,unsigned b) {
        if(a>=4 || b>=4) throw std::out_of_range("Slot");
        std::swap(models_[a],models_[b]); std::swap(chain_.slots[a],chain_.slots[b]);
    }
    void gate(NoiseGate::Mode mode,float threshold) {
        chain_.gate.prepare(static_cast<float>(rate_),mode,threshold);
    }
    void process(float* data,std::size_t n) noexcept {
        chain_.process(data,n);
        if(ir_) ir_->process(data,n);
        for(std::size_t i=0;i<n;++i) data[i]=std::isfinite(data[i])?std::clamp(data[i],-1.f,1.f):0.f;
    }
private:
    double rate_=48000;
    int frames_=4096;
    SignalChain chain_;
    std::array<std::unique_ptr<NAMProcessor>,4> models_;
    std::unique_ptr<NAMProcessor> ir_;
};
}
