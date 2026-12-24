#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct NamEngine NamEngine;
NamEngine* nam_engine_create(double rate,int maxFrames);
// Valid until the next load/clear or destroy; control thread only.
const char* nam_engine_last_error(NamEngine* engine);
// Additional algorithmic latency from rate conversion, in host samples. Control thread only.
double nam_engine_latency_samples(NamEngine* engine);
void nam_engine_destroy(NamEngine* engine);
int nam_engine_load(NamEngine* engine,unsigned slot,const char* path);
int nam_engine_load_ir(NamEngine* engine,const char* path);
int nam_engine_configure(NamEngine* engine,unsigned slot,int enabled,float inputDb,float outputDb);
int nam_engine_configure_eq(NamEngine* engine,unsigned slot,float bassDb,float middleDb,float trebleDb);
int nam_engine_configure_scene(NamEngine* engine,const int* enabled,const float* inputDb,const float* outputDb);
int nam_engine_configure_scene_eq(NamEngine* engine,const float* bassDb,const float* middleDb,const float* trebleDb);
int nam_engine_swap(NamEngine* engine,unsigned a,unsigned b);
int nam_engine_gate(NamEngine* engine,int mode,float threshold);
void nam_engine_process(NamEngine* engine,float* data,uint32_t frames);
#ifdef __cplusplus
}
#endif
