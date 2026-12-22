#include "NamEngine.h"
#include <array>
#include <cmath>
#include <limits>
int main() {
    if(nam_engine_create(0,64)||nam_engine_create(48000,0))return 1;
    auto* e=nam_engine_create(48000,64);
    if(!e)return 2;
    std::array<int,4> flags{1,0,1,0};
    std::array<float,4> gains{0,1,-2,3};
    if(nam_engine_configure_scene(e,flags.data(),gains.data(),gains.data()))return 3;
    gains[2]=std::numeric_limits<float>::quiet_NaN();
    if(!nam_engine_configure_scene(e,flags.data(),gains.data(),gains.data()))return 4;
    if(!nam_engine_configure_scene(e,nullptr,gains.data(),gains.data()))return 5;
    if(!nam_engine_swap(e,0,4)||nam_engine_swap(e,0,3))return 6;
    if(nam_engine_gate(e,2,-55)||!nam_engine_gate(e,3,-55))return 7;
    std::array<float,129> audio; audio.fill(.125f);
    nam_engine_process(e,audio.data(),audio.size());
    for(float x:audio)if(x!=.125f)return 8;
    if(nam_engine_load(e,0,"missing-model.nam")==0)return 9;
    if(!nam_engine_last_error(e)||!nam_engine_last_error(e)[0])return 10;
    nam_engine_destroy(e);
    return 0;
}
