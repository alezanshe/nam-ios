#pragma once
#include "NoiseGate.hpp"
#include <array>
#include <cstddef>
namespace namios {
struct Processor {
    virtual ~Processor() = default;
    virtual void process(float* samples, std::size_t count) noexcept = 0;
};
struct Slot {
    Processor* processor = nullptr;
    bool enabled = false;
    float inputGain = 1.f, outputGain = 1.f;
};
// Configure only while rendering is stopped. Processor lifetime is owned externally.
class SignalChain {
public:
    NoiseGate gate;
    std::array<Slot,4> slots{};
    void process(float* samples, std::size_t count) noexcept {
        for(std::size_t i=0;i<count;++i) samples[i]=gate.process(samples[i]);
        for(auto& slot:slots) {
            if(!slot.enabled || !slot.processor) continue;
            for(std::size_t i=0;i<count;++i) samples[i]*=slot.inputGain;
            slot.processor->process(samples,count);
            for(std::size_t i=0;i<count;++i) samples[i]*=slot.outputGain;
        }
    }
};
}
