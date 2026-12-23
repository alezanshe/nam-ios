#include "LiveGraph.hpp"
#include <atomic>
#include <thread>
#include <cstdlib>

struct Graph { int value; };
static std::atomic<int> destroyed{0};
static void destroy(Graph* p) { ++destroyed; delete p; }
static void check(bool b) { if(!b) std::abort(); }
int main() {
    {
        LiveGraph<Graph> live(destroy);
        check(live.initialize(new Graph{0}));
        check(live.publish(new Graph{1}));
        check(live.publish(new Graph{2})); // coalesce unconsumed edit
        check(destroyed==1 && live.active()->value==0 && live.control()->value==2);
        check(live.swapAtBoundary());
        check(destroyed==1 && live.active()->value==2);
        live.collect();
        check(destroyed==2);
        std::atomic<bool> done{false};
        std::thread render([&]{
            int last=2;
            while(!done.load() || live.ready()){
                if(live.ready()) live.swapAtBoundary();
                const int next=live.active()->value;
                check(next>=last);
                last=next;
            }
        });
        for(int i=3;i<10003;++i)check(live.publish(new Graph{i}));
        // Reclaim finished graphs before ending the reader.
        live.collect();
        done=true;
        render.join();
    }
    check(destroyed==10003);
}
