#pragma once
#include "SignalChain.hpp"
#include "RateAdapter.hpp"
#include "get_dsp.h"
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <memory>
#include <stdexcept>
#include <vector>
#include <type_traits>

namespace namios {
// Construct and destroy outside the render callback. Mono models only.
class NAMProcessor final : public Processor {
public:
    NAMProcessor(const std::filesystem::path& path, double rate, int maxFrames)
        : model_(nam::get_dsp(path)), output_(checkedSize(maxFrames)) {
        if (!std::isfinite(rate) || rate <= 0) throw std::invalid_argument("Invalid sample rate");
        if (!model_) throw std::runtime_error("Model loader returned null");
        if (model_->NumInputChannels()!=1 || model_->NumOutputChannels()!=1)
            throw std::runtime_error("Only mono models are supported");
        const auto expected=model_->GetExpectedSampleRate();
        if (expected>0 && std::abs(expected-rate)>0.01 && !model_->SupportsArbitrarySampleRate()) {
            adapter_=std::make_unique<RateAdapter>(rate,expected,checkedSize(maxFrames));
            output_.resize(adapter_->modelCapacity());
            model_->Reset(expected,adapter_->modelCapacity());
        } else model_->Reset(rate,maxFrames);
    }
    double latencySamples() const noexcept {return adapter_?adapter_->latencySamples():0.;}
    void process(float* samples, std::size_t count) noexcept override {
        if(adapter_)adapter_->process(samples,count,[this](float* data,std::size_t n){processNative(data,n);});
        else processNative(samples,count);
    }
private:
    void processNative(float* samples,std::size_t count) noexcept {
        while(count) {
            const auto n=std::min(count,output_.size());
            static_assert(std::is_same_v<NAM_SAMPLE,float>, "Float NAM build required");
            NAM_SAMPLE* in[]={samples};
            NAM_SAMPLE* out[]={output_.data()};
            model_->process(in,out,static_cast<int>(n));
            for(std::size_t i=0;i<n;++i) samples[i]=static_cast<float>(output_[i]);
            samples+=n; count-=n;
        }
    }
    static std::size_t checkedSize(int n) {
        if(n<=0 || n>65536) throw std::invalid_argument("Invalid buffer size");
        return static_cast<std::size_t>(n);
    }
    std::unique_ptr<nam::DSP> model_;
    std::vector<NAM_SAMPLE> output_;
    std::unique_ptr<RateAdapter> adapter_;
};
}
