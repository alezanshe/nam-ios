#pragma once
#include "SignalChain.hpp"
#include <vector>
#include <stdexcept>
#include <utility>
namespace namios {
// Reference FIR implementation; replace with optimized convolution after profiling.
class MonoIR final : public Processor {
public:
    explicit MonoIR(std::vector<float> taps): taps_(std::move(taps)), history_(taps_.size(),0.f) {
        if(taps_.empty() || taps_.size()>8192) throw std::invalid_argument("Invalid IR length");
    }
    void process(float* samples,std::size_t count) noexcept override {
        for(std::size_t i=0;i<count;++i) {
            history_[position_]=samples[i];
            float sum=0.f;
            auto p=position_;
            for(float tap:taps_) {
                sum+=tap*history_[p];
                p=p==0?history_.size()-1:p-1;
            }
            samples[i]=sum;
            if(++position_==history_.size()) position_=0;
        }
    }
private:
    std::vector<float> taps_,history_;
    std::size_t position_=0;
};
}
