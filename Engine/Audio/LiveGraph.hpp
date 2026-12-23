#pragma once
#include <atomic>
#include <cassert>
#include <new>

// One serialized control writer and one realtime reader. Graph nodes are
// allocated/reclaimed only on the control thread, including superseded edits.
template<class T>
class LiveGraph {
    struct Node { T* graph; Node* next=nullptr; };
public:
    using Destroy = void(*)(T*);
    explicit LiveGraph(Destroy destroy) noexcept : destroy_(destroy) {}
    LiveGraph(const LiveGraph&) = delete;
    LiveGraph& operator=(const LiveGraph&) = delete;
    ~LiveGraph() {
        discard(pending_.exchange(nullptr));
        collect();
        discard(active_);
    }
    bool initialize(T* initial) noexcept {
        assert(initial && !active_);
        auto* node=new(std::nothrow) Node{initial};
        if(!node)return false;
        active_=node; control_=initial; return true;
    }
    T* control() const noexcept { return control_; } // control thread only
    T* active() const noexcept { return active_->graph; } // realtime thread only
    void collect() noexcept {
        auto* node=retired_.exchange(nullptr,std::memory_order_acq_rel);
        while(node){auto* next=node->next; discard(node); node=next;}
    }
    // Takes ownership only on success.
    bool publish(T* next) noexcept {
        assert(next && next != control_);
        auto* node=new(std::nothrow) Node{next};
        if(!node)return false;
        collect();
        control_=next;
        discard(pending_.exchange(node,std::memory_order_acq_rel));
        return true;
    }
    bool ready() const noexcept { return pending_.load(std::memory_order_acquire)!=nullptr; }
    bool swapAtBoundary() noexcept {
        auto* next=pending_.exchange(nullptr,std::memory_order_acq_rel);
        if(!next)return false;
        auto* old=active_; active_=next;
        // Only the reader pushes; the control writer can atomically detach the
        // list but never pushes. The old graph is not used after publication.
        auto* head=retired_.load(std::memory_order_relaxed);
        do{old->next=head;}while(!retired_.compare_exchange_strong(head,old,
            std::memory_order_release,std::memory_order_relaxed));
        return true;
    }
private:
    void discard(Node* p) noexcept { if(p){destroy_(p->graph);delete p;} }
    static_assert(std::atomic<Node*>::is_always_lock_free);
    Destroy destroy_;
    Node* active_=nullptr;
    T* control_=nullptr;
    std::atomic<Node*> pending_{nullptr},retired_{nullptr};
};
