#pragma once
#include <algorithm>
#include <cmath>

namespace namios {
class NoiseGate {
public:
    enum class Mode { Soft, Hard, Bypass };
    void prepare(float sampleRate, Mode mode, float thresholdDb = -55.f) noexcept {
        rate_ = std::max(1.f, sampleRate);
        mode_ = mode;
        threshold_ = std::pow(10.f, std::clamp(thresholdDb, -100.f, 0.f) / 20.f);
        closeThreshold_ = threshold_ * 0.707945784f;
        open_ = false;
        attack_ = coefficient(mode == Mode::Hard ? 0.1f : 1.f);
        release_ = coefficient(mode == Mode::Hard ? 30.f : 150.f);
        detectorRelease_ = coefficient(10.f);
        holdSamples_ = static_cast<unsigned>(rate_ * (mode == Mode::Hard ? .01f : .03f));
        envelope_ = 0.f; gain_ = 1.f; hold_ = 0;
    }
    float process(float input) noexcept {
        if (mode_ == Mode::Bypass) return input;
        envelope_ = std::max(std::abs(input), envelope_ * detectorRelease_);
        if (envelope_ >= threshold_) open_ = true;
        else if (envelope_ < closeThreshold_) open_ = false;
        float target = 1.f;
        if (open_) hold_ = holdSamples_;
        else if (hold_ > 0) --hold_;
        else {
            const float ratio = envelope_ / threshold_;
            target = mode_ == Mode::Hard ? 0.0000316227766f :
                std::clamp(ratio * ratio, 0.01f, 1.f);
        }
        const float c = target > gain_ ? attack_ : release_;
        gain_ = target + c * (gain_ - target);
        return input * gain_;
    }
private:
    float coefficient(float ms) const noexcept { return std::exp(-1000.f / (rate_ * ms)); }
    Mode mode_ = Mode::Bypass;
    bool open_=false;
    float closeThreshold_=0.f;
    float rate_=48000.f, threshold_=0.00177828f, attack_=0.f, release_=0.f,
          detectorRelease_=0.f, envelope_=0.f, gain_=1.f;
    unsigned holdSamples_=0, hold_=0;
};
}
