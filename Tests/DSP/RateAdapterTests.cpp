#include "RateAdapter.hpp"
#include <cmath>
#include <iostream>
#include <vector>
#include <cstdlib>

static void check(bool b,const char* msg){if(!b){std::cerr<<msg<<"\n";std::abort();}}
int main(){
    using namespace namios;
    // A million frames at a non-integral ratio must give exactly the rational count.
    RateConverter converter(44100,48000);
    std::vector<float> in(257,.25f),out(converter.capacity(in.size()));
    std::uint64_t totalIn=0,totalOut=0;
    for(int i=0;i<4000;++i){
        auto n=converter.convert(in.data(),in.size(),out.data());
        totalIn+=in.size();totalOut+=n;
        if(i>2)for(std::size_t j=0;j<n;++j)check(std::abs(out[j]-.25f)<1e-5f,"DC normalization");
    }
    check(totalOut==totalIn*48000/44100,"Rate drift");
    // Filtering must attenuate an above-Nyquist tone when decimating.
    RateConverter decimate(96000,48000);
    in.resize(9600);out.resize(decimate.capacity(in.size()));
    for(std::size_t i=0;i<in.size();++i)in[i]=std::sin(2*std::numbers::pi*36000*i/96000);
    auto n=decimate.convert(in.data(),in.size(),out.data());
    double power=0;
    for(std::size_t i=100;i<n;++i)power+=out[i]*out[i];
    check(std::sqrt(power/(n-100))<.002,"Aliasing rejection");
    // An identity model, arbitrary host blocks, and full round-trip adapter.
    for(const auto modelRate:{44100.,48000.,96000.}){
        RateAdapter a(48000,modelRate,128),b(48000,modelRate,257);
        std::vector<float> one(48000),two;
        for(std::size_t i=0;i<one.size();++i)one[i]=.2f*std::sin(2*std::numbers::pi*1000*i/48000);
        two=one;
        auto identity=[](float*,std::size_t){};
        a.process(one.data(),one.size(),identity);
        for(std::size_t p=0;p<two.size();){
            auto count=std::min<std::size_t>(31+p%239,two.size()-p);
            b.process(two.data()+p,count,identity);p+=count;
        }
        double error=0;
        for(std::size_t i=0;i<one.size();++i){
            check(std::abs(one[i]-two[i])<1e-6f,"Partition dependence");
            if(i>500) {
                const double expected=.2*std::sin(2*std::numbers::pi*1000*(i-a.latencySamples())/48000);
                error+=(one[i]-expected)*(one[i]-expected);
            }
        }
        check(std::sqrt(error/(one.size()-501))<.001,"Passband/delay error");
    }
    std::cout<<"Streaming resampling tests passed\n";
}
