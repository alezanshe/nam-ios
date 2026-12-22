#include "NAMProcessor.hpp"
#include <array>
#include <cmath>
#include <iostream>
int main(int argc,char** argv) {
    if(argc!=2) { std::cerr<<"Usage: nam_smoke model.nam\n"; return 2; }
    try {
        namios::NAMProcessor model(argv[1],48000,64);
        std::array<float,64> buffer{};
        for(int block=0;block<750;++block) {
            for(int i=0;i<64;++i) buffer[i]=.1f*std::sin((block*64+i)*.03f);
            model.process(buffer.data(),buffer.size());
            for(float x:buffer) if(!std::isfinite(x)) return 3;
        }
    } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
    return 0;
}
