#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <numbers>
#include <stdexcept>
#include <vector>

namespace namios {
// Causal, band-limited streaming converter. All tables and buffers are prepared
// on the control thread. Integer phase ensures no long-session clock drift.
class RateConverter {
    static constexpr unsigned taps=64, phases=1024, delay=taps/2-1;
    std::uint32_t src_,dst_;
    std::uint64_t phase_=0;
    std::vector<float> kernel_;
    std::array<float,taps*2> history_{};
    unsigned cursor_=0;
public:
    static std::uint32_t integralRate(double rate) {
        if(!std::isfinite(rate)||rate<8000||rate>192000||std::abs(rate-std::round(rate))>.01)
            throw std::invalid_argument("Unsupported sample rate (expected integer 8-192 kHz)");
        return static_cast<std::uint32_t>(std::llround(rate));
    }
    RateConverter(double src,double dst):src_(integralRate(src)),dst_(integralRate(dst)),
        kernel_((phases+1)*taps) {
        if(double(dst_)/src_>4. || double(src_)/dst_>4.)
            throw std::invalid_argument("Sample-rate conversion ratio exceeds 4:1");
        // Blackman-windowed sinc with transition band below the lower Nyquist.
        const double cutoff=.45*std::min(1.,double(dst_)/src_);
        for(unsigned p=0;p<=phases;++p) {
            double sum=0;
            for(unsigned k=0;k<taps;++k) {
                const double x=double(k)-delay-double(p)/phases;
                const double a=2*std::numbers::pi*x/taps;
                const double window=.42+.5*std::cos(a)+.08*std::cos(2*a);
                const double z=2*std::numbers::pi*cutoff*x;
                const double sinc=std::abs(z)<1e-10?1.:std::sin(z)/z;
                const double v=2*cutoff*sinc*window;
                kernel_[p*taps+k]=static_cast<float>(v);sum+=v;
            }
            for(unsigned k=0;k<taps;++k)kernel_[p*taps+k]/=static_cast<float>(sum);
        }
    }
    std::size_t capacity(std::size_t input) const noexcept {
        return (input*std::uint64_t(dst_)+src_-1)/src_+1;
    }
    static constexpr unsigned delayInputSamples() noexcept{return delay;}
    // Caller supplies capacity(count) floats. Output count depends on persistent phase.
    std::size_t convert(const float* in,std::size_t count,float* out) noexcept {
        std::size_t written=0;
        for(std::size_t i=0;i<count;++i) {
            cursor_=(cursor_+taps-1)%taps;
            history_[cursor_]=history_[cursor_+taps]=in[i];
            phase_+=dst_;
            while(phase_>=src_) {
                phase_-=src_;
                const unsigned p=static_cast<unsigned>((phase_*phases+dst_/2)/dst_);
                const float* h=kernel_.data()+p*taps;
                const float* x=history_.data()+cursor_;
                float sum=0;
                for(unsigned k=0;k<taps;++k)sum+=h[k]*x[k];
                out[written++]=sum;
            }
        }
        return written;
    }
};

// One host->model converter and one model->host converter. The FIFO starts
// with enough zero samples to cover the largest fractional-frame deficit.
// The host always receives its requested number of frames.
class RateAdapter {
    static std::size_t checkedFrames(std::size_t n) {
        if(!n||n>65536)throw std::invalid_argument("Invalid adapter buffer size");
        return n;
    }
    std::size_t hostFrames_,padding_,read_=0,write_=0,queued_=0;
    RateConverter toModel_,toHost_;
    std::vector<float> model_,converted_,fifo_;
    double latency_;
    void push(float x) noexcept {
        fifo_[write_]=x;
        write_=(write_+1)%fifo_.size();++queued_;
    }
    float pop() noexcept {
        if(!queued_)return 0.f; // defensive; mathematically unreachable for a prepared stream
        const float x=fifo_[read_];
        read_=(read_+1)%fifo_.size();--queued_;return x;
    }
public:
    RateAdapter(double host,double model,std::size_t maxFrames)
        :hostFrames_(checkedFrames(maxFrames)),padding_(static_cast<std::size_t>(std::ceil(
             double(RateConverter::integralRate(host))/RateConverter::integralRate(model)))+1),
         toModel_(host,model),toHost_(model,host),
         model_(toModel_.capacity(hostFrames_)),converted_(toHost_.capacity(model_.size())),
         fifo_(hostFrames_+converted_.size()+padding_+8),
         latency_(RateConverter::delayInputSamples()*(1.+host/model)+padding_) {
        for(std::size_t i=0;i<padding_;++i)push(0.f);
    }
    int modelCapacity() const noexcept {return static_cast<int>(model_.size());}
    double latencySamples() const noexcept {return latency_;}
    template<class Process>
    void process(float* audio,std::size_t count,Process&& fn) noexcept {
        while(count) {
            const auto n=std::min(count,hostFrames_);
            const auto m=toModel_.convert(audio,n,model_.data());
            if(m) {
                fn(model_.data(),m);
                const auto k=toHost_.convert(model_.data(),m,converted_.data());
                for(std::size_t i=0;i<k;++i)push(converted_[i]);
            }
            for(std::size_t i=0;i<n;++i)audio[i]=pop();
            audio+=n;count-=n;
        }
    }
};
}
