#include "NoiseGate.hpp"
#include <cmath>
#include <iostream>
int main() {
    namios::NoiseGate gate;
    using Mode = namios::NoiseGate::Mode;
    gate.prepare(48000, Mode::Bypass);
    if (gate.process(.123f) != .123f) return 1;
    gate.prepare(48000, Mode::Hard);
    float y = 0;
    for (int i=0;i<48000;++i) y=gate.process(.0001f);
    if (std::abs(y)>1e-7f) return 2;
    for (int i=0;i<4800;++i) y=gate.process(.1f);
    if (std::abs(y-.1f)>1e-5f) return 3;
    gate.prepare(48000, Mode::Soft);
    for (int i=0;i<48000;++i) y=gate.process(.001f);
    if (!(y>0 && y<.001f)) return 4;
    gate.prepare(48000, Mode::Hard, -40.f);
    for(int i=0;i<4800;++i) gate.process(.02f);
    for(int i=0;i<48000;++i) y=gate.process(.008f);
    if(std::abs(y-.008f)>1e-5f)return 5;
    for(int i=0;i<48000;++i) y=gate.process(.005f);
    if(std::abs(y)>1e-6f)return 6;
    std::cout << "Noise gate tests passed\n";
}
