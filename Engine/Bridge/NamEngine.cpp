#include "NamEngine.h"
#include "Engine.hpp"
#include <cmath>
struct NamEngine { namios::Engine engine; };
extern "C" {
NamEngine* nam_engine_create(double rate,int maxFrames) {
    if(!std::isfinite(rate)||rate<=0||maxFrames<=0||maxFrames>65536) return nullptr;
    try { auto p=std::make_unique<NamEngine>(); p->engine.prepare(rate,maxFrames); return p.release(); } catch(...) {return nullptr;}
}
void nam_engine_destroy(NamEngine* e) {delete e;}
int nam_engine_load(NamEngine* e,unsigned slot,const char* path) {
    if(!e||!path) return -1;
    try {e->engine.load(slot,path);return 0;} catch(...) {return -1;}
}
int nam_engine_load_ir(NamEngine* e,const char* path) {
    if(!e) return -1;
    try {if(path)e->engine.loadIR(path);else e->engine.clearIR();return 0;} catch(...) {return -1;}
}
int nam_engine_configure(NamEngine* e,unsigned slot,int enabled,float inDb,float outDb) {
    if(!e)return -1;
    try {e->engine.configure(slot,enabled!=0,inDb,outDb);return 0;}catch(...){return -1;}
}
int nam_engine_configure_scene(NamEngine* e,const int* enabled,const float* inDb,const float* outDb) {
    if(!e||!enabled||!inDb||!outDb)return -1;
    try {
        std::array<bool,4> flags; std::array<float,4> in,out;
        for(unsigned i=0;i<4;++i){flags[i]=enabled[i]!=0;in[i]=inDb[i];out[i]=outDb[i];}
        e->engine.configureScene(flags,in,out);return 0;
    } catch(...) {return -1;}
}
int nam_engine_swap(NamEngine* e,unsigned a,unsigned b) {
    if(!e)return -1;
    try {e->engine.swapSlots(a,b);return 0;}catch(...){return -1;}
}
int nam_engine_gate(NamEngine* e,int mode,float threshold) {
    if(!e||mode<0||mode>2||!std::isfinite(threshold))return -1;
    e->engine.gate(static_cast<namios::NoiseGate::Mode>(mode),threshold);return 0;
}
void nam_engine_process(NamEngine* e,float* data,uint32_t frames) {
    if(e&&data)e->engine.process(data,frames);
}
}
