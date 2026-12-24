#pragma once
#include <atomic>
#include <array>
#include <algorithm>
#include <cmath>
#include <cstdint>
namespace namios {
struct SlotControl {
    float input=1.f, output=1.f;
    bool enabled=true;
    float bass=0.f, middle=0.f, treble=0.f;
};
// One control writer; audio thread never waits for a writer.
// All fields are atomic to avoid data races during an interrupted publication.
class RealtimeControls {
    static_assert(std::atomic<float>::is_always_lock_free);
    static_assert(std::atomic<uint32_t>::is_always_lock_free);
    struct Cell {
        std::atomic<float> input{1.f},output{1.f},bass{0.f},middle{0.f},treble{0.f};
        std::atomic<uint32_t> enabled{1};
    };
    std::array<Cell,4> cells_;
    std::atomic<uint32_t> version_{0};
public:
    using Snapshot=std::array<SlotControl,4>;
    void publish(const Snapshot& values) noexcept {
        version_.fetch_add(1,std::memory_order_seq_cst);
        for(unsigned i=0;i<4;++i) {
            cells_[i].input.store(sanitize(values[i].input),std::memory_order_seq_cst);
            cells_[i].output.store(sanitize(values[i].output),std::memory_order_seq_cst);
            cells_[i].enabled.store(values[i].enabled?1:0,std::memory_order_seq_cst);
            cells_[i].bass.store(sanitizeEq(values[i].bass),std::memory_order_seq_cst);
            cells_[i].middle.store(sanitizeEq(values[i].middle),std::memory_order_seq_cst);
            cells_[i].treble.store(sanitizeEq(values[i].treble),std::memory_order_seq_cst);
        }
        version_.fetch_add(1,std::memory_order_seq_cst);
    }
    bool read(Snapshot& previous) const noexcept {
        auto before=version_.load(std::memory_order_seq_cst);
        if(before&1)return false;
        Snapshot next;
        for(unsigned i=0;i<4;++i) {
            next[i]={cells_[i].input.load(std::memory_order_seq_cst),
                     cells_[i].output.load(std::memory_order_seq_cst),
                     cells_[i].enabled.load(std::memory_order_seq_cst)!=0,
                     cells_[i].bass.load(std::memory_order_seq_cst),
                     cells_[i].middle.load(std::memory_order_seq_cst),
                     cells_[i].treble.load(std::memory_order_seq_cst)};
        }
        if(version_.load(std::memory_order_seq_cst)!=before)return false;
        previous=next;return true;
    }
private:
    static float sanitize(float v) noexcept {return std::isfinite(v)?std::clamp(v,0.f,16.f):1.f;}
    static float sanitizeEq(float v) noexcept {return std::isfinite(v)?std::clamp(v,-12.f,12.f):0.f;}
};
class GainRamp {
    float current_=1.f,target_=1.f,step_=0.f;
    unsigned remaining_=0;
public:
    void reset(float value) noexcept {current_=target_=value;remaining_=0;}
    void target(float value,unsigned samples) noexcept {
        if(value==target_)return;
        target_=value;
        if(!samples){reset(value);return;}
        remaining_=samples;step_=(target_-current_)/static_cast<float>(samples);
    }
    float next() noexcept {
        if(remaining_){current_+=step_;if(--remaining_==0)current_=target_;}
        return current_;
    }
};
}
