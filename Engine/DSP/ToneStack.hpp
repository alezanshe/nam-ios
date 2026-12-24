#pragma once
#include <algorithm>
#include <cmath>
#include <cstddef>
namespace namios {
class ToneStack {
    struct Biquad {
        float b0=1.f, b1=0.f, b2=0.f, a1=0.f, a2=0.f;
        float z1=0.f, z2=0.f;
        void reset() noexcept { z1=0.f; z2=0.f; }
        void identity() noexcept { b0=1.f; b1=0.f; b2=0.f; a1=0.f; a2=0.f; }
        float process(float x) noexcept {
            const float y=b0*x+z1;
            z1=b1*x-a1*y+z2;
            z2=b2*x-a2*y;
            return y;
        }
        void setLowShelf(double rate,double freq,double q,double db) noexcept {
            if(std::abs(db)<0.01){identity();return;}
            const double A=std::pow(10.0,db/40.0);
            const double w0=2.0*3.14159265358979323846*std::clamp(freq,20.0,rate*0.45)/rate;
            const double cw=std::cos(w0), sw=std::sin(w0);
            const double alpha=sw/(2.0*q);
            const double twoSqrtAAlpha=2.0*std::sqrt(A)*alpha;
            const double a0=(A+1.0)+(A-1.0)*cw+twoSqrtAAlpha;
            b0=static_cast<float>((A*((A+1.0)-(A-1.0)*cw+twoSqrtAAlpha))/a0);
            b1=static_cast<float>((2.0*A*((A-1.0)-(A+1.0)*cw))/a0);
            b2=static_cast<float>((A*((A+1.0)-(A-1.0)*cw-twoSqrtAAlpha))/a0);
            a1=static_cast<float>((-2.0*((A-1.0)+(A+1.0)*cw))/a0);
            a2=static_cast<float>(((A+1.0)+(A-1.0)*cw-twoSqrtAAlpha)/a0);
        }
        void setPeaking(double rate,double freq,double q,double db) noexcept {
            if(std::abs(db)<0.01){identity();return;}
            const double A=std::pow(10.0,db/40.0);
            const double w0=2.0*3.14159265358979323846*std::clamp(freq,20.0,rate*0.45)/rate;
            const double cw=std::cos(w0), sw=std::sin(w0);
            const double alpha=sw/(2.0*q);
            const double a0=1.0+alpha/A;
            b0=static_cast<float>((1.0+alpha*A)/a0);
            b1=static_cast<float>((-2.0*cw)/a0);
            b2=static_cast<float>((1.0-alpha*A)/a0);
            a1=static_cast<float>((-2.0*cw)/a0);
            a2=static_cast<float>((1.0-alpha/A)/a0);
        }
        void setHighShelf(double rate,double freq,double q,double db) noexcept {
            if(std::abs(db)<0.01){identity();return;}
            const double A=std::pow(10.0,db/40.0);
            const double w0=2.0*3.14159265358979323846*std::clamp(freq,20.0,rate*0.45)/rate;
            const double cw=std::cos(w0), sw=std::sin(w0);
            const double alpha=sw/(2.0*q);
            const double twoSqrtAAlpha=2.0*std::sqrt(A)*alpha;
            const double a0=(A+1.0)-(A-1.0)*cw+twoSqrtAAlpha;
            b0=static_cast<float>((A*((A+1.0)+(A-1.0)*cw+twoSqrtAAlpha))/a0);
            b1=static_cast<float>((-2.0*A*((A-1.0)+(A+1.0)*cw))/a0);
            b2=static_cast<float>((A*((A+1.0)+(A-1.0)*cw-twoSqrtAAlpha))/a0);
            a1=static_cast<float>((2.0*((A-1.0)-(A+1.0)*cw))/a0);
            a2=static_cast<float>(((A+1.0)-(A-1.0)*cw-twoSqrtAAlpha)/a0);
        }
    };
    double rate_=48000.0;
    float bass_=0.f, middle_=0.f, treble_=0.f;
    bool active_=false;
    Biquad low_, mid_, high_;
public:
    void prepare(double rate) noexcept {
        rate_=rate>0.0?rate:48000.0;
        reset();
        update(bass_,middle_,treble_,true);
    }
    void reset() noexcept { low_.reset(); mid_.reset(); high_.reset(); }
    void set(float bassDb,float middleDb,float trebleDb) noexcept {
        update(bassDb,middleDb,trebleDb,false);
    }
    void process(float* data,std::size_t count) noexcept {
        if(!active_) return;
        for(std::size_t i=0;i<count;++i) {
            float x=data[i];
            x=low_.process(x);
            x=mid_.process(x);
            x=high_.process(x);
            data[i]=std::isfinite(x)?x:0.f;
        }
    }
private:
    void update(float bassDb,float middleDb,float trebleDb,bool force) noexcept {
        bassDb=std::isfinite(bassDb)?std::clamp(bassDb,-12.f,12.f):0.f;
        middleDb=std::isfinite(middleDb)?std::clamp(middleDb,-12.f,12.f):0.f;
        trebleDb=std::isfinite(trebleDb)?std::clamp(trebleDb,-12.f,12.f):0.f;
        if(!force && bassDb==bass_ && middleDb==middle_ && trebleDb==treble_) return;
        bass_=bassDb; middle_=middleDb; treble_=trebleDb;
        low_.setLowShelf(rate_,120.0,0.707,bass_);
        mid_.setPeaking(rate_,750.0,0.8,middle_);
        high_.setHighShelf(rate_,3200.0,0.707,treble_);
        active_=std::abs(bass_)>=0.01f || std::abs(middle_)>=0.01f || std::abs(treble_)>=0.01f;
    }
};
}
