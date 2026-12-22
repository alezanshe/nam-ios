#include "Engine.hpp"
#include <chrono>
#include <iostream>
#include <algorithm>
#include <vector>
#include <cmath>
int main(int argc,char** argv) {
    if(argc<2 || argc>3) { std::cerr<<"usage: nam_bench model.nam [cab.wav]\n"; return 2; }
    using clock=std::chrono::steady_clock;
    try {
        std::cout<<"slots,frames,mean_us,p95_us,p99_us,max_us,deadline_us,overruns\n";
        for(int slots=1;slots<=4;++slots) for(int frames:{32,64,128,256}) {
            namios::Engine engine;
            engine.prepare(48000,frames);
            for(int i=0;i<slots;++i) engine.load(i,argv[1]);
            if(argc==3) engine.loadIR(argv[2]);
            std::vector<float> audio(frames);
            const int blocks=48000*5/frames;
            std::vector<double> times; times.reserve(blocks);
            double phase=0;
            for(int b=-48000/frames;b<blocks;++b) {
                for(auto& x:audio) { x=.1f*std::sin(phase); phase+=.0575958653; }
                auto start=clock::now();
                engine.process(audio.data(),audio.size());
                auto end=clock::now();
                for(float x:audio) if(!std::isfinite(x)) return 3;
                if(b>=0) times.push_back(std::chrono::duration<double,std::micro>(end-start).count());
            }
            double sum=0,deadline=frames*1e6/48000.; int misses=0;
            for(double t:times) { sum+=t; misses+=t>deadline; }
            std::sort(times.begin(),times.end());
            auto percentile=[&](double p){return times[static_cast<size_t>(p*(times.size()-1))];};
            std::cout<<slots<<','<<frames<<','<<sum/times.size()<<','<<percentile(.95)<<','<<percentile(.99)<<','<<times.back()<<','<<deadline<<','<<misses<<'\n';
        }
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
}
