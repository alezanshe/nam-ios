#include "RealtimeControls.hpp"
#include <cmath>
#include <cstdlib>
#include <thread>
#include <atomic>
using namespace namios;
static void check(bool ok){if(!ok)std::abort();}
int main(){
    GainRamp ramp;
    ramp.reset(0);ramp.target(1,100);
    for(int i=1;i<=100;++i)check(std::abs(ramp.next()-i/100.f)<0.00001f);
    check(ramp.next()==1);
    RealtimeControls controls;
    RealtimeControls::Snapshot s{};
    for(auto& slot:s)slot={2,2,true};
    controls.publish(s);
    check(controls.read(s)&&s[0].input==2);
    std::atomic<bool> done=false;
    std::thread writer([&]{
        for(int i=0;i<100000;++i){
            RealtimeControls::Snapshot next;
            float v=(i%2)?2.f:3.f;
            for(auto& slot:next)slot={v,v,true};
            controls.publish(next);
        }
        done.store(true);
    });
    while(!done.load()){
        if(controls.read(s))for(auto& slot:s)check(slot.input==s[0].input&&slot.output==s[0].input);
    }
    writer.join();
}
