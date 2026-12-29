// g++ -O3 -std=c++20 native/tests/bend_slip.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
// Independent integration of the two projected stress paths about a
// nonzero lean. Exercise the full off-diagonal moment transformation.
bool orbit(int hz,int direction){
    auto a=std::make_unique<SupportSweep>(),b=std::make_unique<SupportSweep>();
    a->bend_slip=false;b->bend_slip=true;
    constexpr V K{272000,-54000,188000};
    a->section_frame(0,K);b->section_frame(0,K);
    auto diff=[&](V e){
        return a->section_cycle(0,e,145000)-b->section_cycle(0,e,145000);
    };
    constexpr V centre={.009f,0,.005f};
    const int n=hz*4;
    auto sample=[&](int i){
        double t=direction*6.283185307179586*(i%n)/n;
        return centre+V{float(std::cos(t)),0,float(std::sin(t))}*.000030f;
    };
    // Monotonic loading to the peak, then a minor cycle away from zero.
    for(int i=1;i<=hz;i++)if(diff(centre*(1.05f*i/hz)).len()!=0)return false;
    diff(centre);
    for(int i=0;i<n;i++)diff(sample(i));
    V previous=sample(0),last=diff(previous);
    double start=b->slip_work-a->slip_work,input=0;
    for(int i=1;i<=n;i++){
        V next=sample(i),now=diff(next);
        input+=.5*(now+last).dot(next-previous);
        previous=next;last=now;
    }
    double loss=b->slip_work-a->slip_work-start;
    double held=b->slip_work;
    for(int i=0;i<1000;i++)if((diff(previous)-last).len()!=0)return false;
    std::printf("hz=%d dir=%+d minor_work=%.9g measured_loss=%.9g hold=%.9g\n",
                hz,direction,input,loss,b->slip_work-held);
    return input>0 && std::abs(input-loss)<.001*loss && b->slip_work==held;
}

// Check the work balance of nonperiodic paths as well. Integrate the
// piecewise linear force exactly between independent slider events.
bool walk(float sign){
    auto s=std::make_unique<SupportSweep>();
    constexpr double L=SupportSweep::bend_limit;
    constexpr float k=190000;
    double input=0,peak_delta=0,err=0;
    float x=0,p=0,derivative=0;
    auto huber=[](double y){
        const double a=std::abs(y);
        return a<=L?.5*y*y:L*(a-.5*L);
    };
    for(float scale:{.2f,.8f,2.f,37.f,4.f,7.f,-1.5f,-85.f,-92.f,9.f,6.f,0.f}){
        float next=sign*scale*float(L);
        double before=s->slip_work;
        double old=p;
        // Virgin envelope primitive H(next)-H(x), elastic prediction
        // on the current offset p, then the constant sliding traction.
        input+=k*(huber(next-old)-huber(x-old)-huber(next)+huber(x));
        float q=s->bend_slider(next,p,k,derivative);
        double elastic=next-double(p);
        double storage=k*(.5*elastic*elastic+L*std::abs(double(p))-huber(next));
        if(s->slip_work<before || storage < -1.e-9 || input < -1.e-9)return false;
        peak_delta=max(peak_delta,std::abs(double(q)));
        err=max(err,std::abs(input-storage-s->slip_work));
        x=next;
    }
    std::printf("sign=%+.0f passivity_error=%.9g max_correction=%.9g\n",
                sign,err,peak_delta);
    return err<1.e-7 && peak_delta<=2*L;
}

bool large(float sign){
    auto s=std::make_unique<SupportSweep>();
    constexpr float k=145000;
    float p=0,t=0;
    for(int i=1;i<=2000;++i)
        if(s->bend_slider(sign*i*.0001f,p,k,t)!=0 || s->slip_work!=0)return false;
    auto q=s->bend_slider(.04f*sign,p,k,t);
    std::printf("sign=%+.0f large_return_fraction=%.8g\n",sign,std::abs(q)/.04);
    return std::abs(q)/.04f<.0007;
}
}

int main(){
    bool ok=true;
    for(int sign:{-1,1}){
        ok&=walk(float(sign));
        ok&=large(float(sign));
        for(int hz:{90,180})ok&=orbit(hz,sign);
    }
    return !ok;
}
