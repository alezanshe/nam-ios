#pragma once
#include "NAMProcessor.hpp"
#include "RealtimeControls.hpp"
#include "ToneStack.hpp"
#include <vector>
#include <atomic>
#include <bit>
#include <cstdint>
namespace namios {
// Topology changes require an unpublished graph. Controls have one control writer.
class Engine {
public:
    void prepare(double rate,int frames) {
        rate_=rate; frames_=frames;
        dry_.resize(frames);
        rampSamples_=std::max(1u,static_cast<unsigned>(rate*.005));
        gate_.prepare(static_cast<float>(rate),NoiseGate::Mode::Bypass);
        for(auto& eq:eqs_)eq.prepare(rate);
        gateWord_.store(packGate(NoiseGate::Mode::Bypass,-55.f),std::memory_order_relaxed);
        appliedGate_=gateWord_.load(std::memory_order_relaxed);
        controls_.publish(desired_);
    }
    void load(unsigned index,const std::filesystem::path& path) {
        if(index>=4) throw std::out_of_range("Slot");
        auto next=std::make_unique<NAMProcessor>(path,rate_,frames_);
        DelayLine delay(static_cast<std::size_t>(std::llround(next->latencySamples())));
        models_[index]=std::move(next); delays_[index]=std::move(delay);
        ramps_[index]=Ramps{};
        eqs_[index].reset();
        desired_[index].enabled=true;
        controls_.publish(desired_);
    }
    void loadIR(const std::filesystem::path& path) {
        ir_=std::make_unique<NAMProcessor>(path,rate_,frames_);
    }
    void clearIR() noexcept { ir_.reset(); }
    void clear(unsigned index) {
        if(index>=4) throw std::out_of_range("Slot");
        models_[index].reset(); delays_[index]=DelayLine{}; eqs_[index].reset(); desired_[index]={}; controls_.publish(desired_);
    }
    void configure(unsigned index,bool enabled,float inDb,float outDb) {
        if(index>=4 || !std::isfinite(inDb) || !std::isfinite(outDb)) throw std::invalid_argument("Slot parameters");
        desired_[index].input=std::pow(10.f,std::clamp(inDb,-60.f,24.f)/20.f);
        desired_[index].output=std::pow(10.f,std::clamp(outDb,-60.f,24.f)/20.f);
        desired_[index].enabled=enabled;
        controls_.publish(desired_);
    }
    void configureEq(unsigned index,float bassDb,float midDb,float trebleDb) {
        if(index>=4 || !std::isfinite(bassDb) || !std::isfinite(midDb) || !std::isfinite(trebleDb))
            throw std::invalid_argument("Slot EQ parameters");
        desired_[index].bass=std::clamp(bassDb,-12.f,12.f);
        desired_[index].middle=std::clamp(midDb,-12.f,12.f);
        desired_[index].treble=std::clamp(trebleDb,-12.f,12.f);
        controls_.publish(desired_);
    }
    void configureScene(const std::array<bool,4>& enabled,const std::array<float,4>& inDb,const std::array<float,4>& outDb) {
        RealtimeControls::Snapshot next=desired_;
        for(unsigned i=0;i<4;++i) {
            if(!std::isfinite(inDb[i]) || !std::isfinite(outDb[i])) throw std::invalid_argument("Scene parameters");
            next[i].input=std::pow(10.f,std::clamp(inDb[i],-60.f,24.f)/20.f);
            next[i].output=std::pow(10.f,std::clamp(outDb[i],-60.f,24.f)/20.f);
            next[i].enabled=enabled[i];
        }
        desired_=next; controls_.publish(desired_);
    }
    void configureSceneEq(const std::array<float,4>& bassDb,const std::array<float,4>& midDb,const std::array<float,4>& trebleDb) {
        RealtimeControls::Snapshot next=desired_;
        for(unsigned i=0;i<4;++i) {
            if(!std::isfinite(bassDb[i]) || !std::isfinite(midDb[i]) || !std::isfinite(trebleDb[i]))
                throw std::invalid_argument("Scene EQ parameters");
            next[i].bass=std::clamp(bassDb[i],-12.f,12.f);
            next[i].middle=std::clamp(midDb[i],-12.f,12.f);
            next[i].treble=std::clamp(trebleDb[i],-12.f,12.f);
        }
        desired_=next; controls_.publish(desired_);
    }
    void swapSlots(unsigned a,unsigned b) {
        if(a>=4 || b>=4) throw std::out_of_range("Slot");
        std::swap(models_[a],models_[b]); std::swap(desired_[a],desired_[b]);
        std::swap(ramps_[a],ramps_[b]); std::swap(delays_[a],delays_[b]);
        std::swap(eqs_[a],eqs_[b]); controls_.publish(desired_);
    }
    double latencySamples() const noexcept {
        double n=0;
        for(const auto& model:models_)if(model)n+=model->latencySamples();
        if(ir_)n+=ir_->latencySamples();
        return n;
    }
    void gate(NoiseGate::Mode mode,float threshold) {
        gateWord_.store(packGate(mode,threshold),std::memory_order_release);
    }
    void process(float* data,std::size_t n) noexcept {
        controls_.read(active_);
        const auto gateWord=gateWord_.load(std::memory_order_acquire);
        if(gateWord!=appliedGate_){
            gate_.prepare(static_cast<float>(rate_),static_cast<NoiseGate::Mode>(gateWord>>32),
                          std::bit_cast<float>(static_cast<uint32_t>(gateWord)));
            appliedGate_=gateWord;
        }
        while(n && !dry_.empty()) {
            auto count=std::min(n,dry_.size());
            for(std::size_t i=0;i<count;++i)data[i]=gate_.process(data[i]);
            for(unsigned s=0;s<4;++s) {
                if(!models_[s])continue;
                auto& r=ramps_[s]; auto& c=active_[s];
                r.in.target(c.input,rampSamples_);
                r.out.target(c.output,rampSamples_);
                r.mix.target(c.enabled?1.f:0.f,rampSamples_);
                if (!c.enabled && r.bypassed) {
                    r.in.reset(c.input); r.out.reset(c.output);
                    if(!delays_[s].empty())for(std::size_t i=0;i<count;++i)data[i]=delays_[s].next(data[i]);
                    continue;
                }
                r.bypassed = false;
                if(delays_[s].empty())std::copy_n(data,count,dry_.data());
                else for(std::size_t i=0;i<count;++i)dry_[i]=delays_[s].next(data[i]);
                for(std::size_t i=0;i<count;++i)data[i]*=r.in.next();
                models_[s]->process(data,count);
                eqs_[s].set(c.bass,c.middle,c.treble);
                eqs_[s].process(data,count);
                for(std::size_t i=0;i<count;++i){
                    float wet=data[i]*r.out.next(), mix=r.mix.next();
                    data[i]=std::isfinite(wet)?dry_[i]+mix*(wet-dry_[i]):dry_[i];
                    if (!c.enabled && mix == 0.f) r.bypassed = true;
                }
            }
            if(ir_)ir_->process(data,count);
            for(std::size_t i=0;i<count;++i)data[i]=std::isfinite(data[i])?data[i]:0.f;
            data+=count;n-=count;
        }
    }
private:
    // Retain the nearest integer adapter delay through bypass so switching
    // doesn't jump the signal timeline. Fractions are not compensated.
    struct DelayLine {
        std::vector<float> memory;
        std::size_t pos=0;
        DelayLine()=default;
        explicit DelayLine(std::size_t n):memory(n){}
        bool empty() const noexcept{return memory.empty();}
        float next(float x) noexcept {
            const float y=memory[pos]; memory[pos]=x;
            if(++pos==memory.size())pos=0;
            return y;
        }
    };
    struct Ramps { GainRamp in,out,mix; bool bypassed=false; };
    double rate_=48000;
    int frames_=4096;
    unsigned rampSamples_=240;
    static uint64_t packGate(NoiseGate::Mode mode,float threshold) noexcept {
        return (static_cast<uint64_t>(mode)<<32)|std::bit_cast<uint32_t>(threshold);
    }
    static_assert(std::atomic<uint64_t>::is_always_lock_free);
    std::atomic<uint64_t> gateWord_{0};
    uint64_t appliedGate_=0;
    NoiseGate gate_;
    RealtimeControls controls_;
    RealtimeControls::Snapshot desired_{},active_{};
    std::array<Ramps,4> ramps_{};
    std::array<ToneStack,4> eqs_{};
    std::array<DelayLine,4> delays_{};
    std::vector<float> dry_;
    std::array<std::unique_ptr<NAMProcessor>,4> models_;
    std::unique_ptr<NAMProcessor> ir_;
};
}

