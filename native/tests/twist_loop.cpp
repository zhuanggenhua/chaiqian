// g++ -O3 -std=c++20 native/tests/twist_loop.cpp -o <temporary exe>
// Torsion of one free tower above a stationary footing. No global damping.
#include "../kernel.hpp"
#include <memory>
#include <cstdio>

namespace {
constexpr V Y{0,1,0};
struct Stats {
    float first=0,tail=0;
    double work=0;
};
Stats excite(int hz,int mode,bool hysteresis,float polar){
    constexpr int n=16;
    constexpr float m=10;
    auto k=std::make_unique<Kernel>();
    auto &s=k->support_sweep;
    s.twist_loop=hysteresis;s.coupled=mode;s.cyclic_enabled=8;
    float dt=1.f/hz;
    V p[1+n*13]={{dt,0,0}};
    float turn[n]{},speed[n]{};
    Stats stats;
    for(int i=0;i<n;i++){
        speed[i]=.2f*(i+1)/n;
        s.radii[i]={.5f*polar,0,.5f*polar};
    }
    for(int t=0;t<24*hz;t++){
        for(int i=0;i<n;i++){
            V *q=p+1+i*13;
            office::rotation(Y,turn[i],q);
            q[4]=q[8]=Y*((i+1)*3.6f);
            q[6]=Y*speed[i];q[7]={m,1,-1};
            q[9]={};q[10]=Y*turn[i];q[11]={0,3,m*9.81f};
            q[12]={1,m,(n-i)*m*9.81f};
        }
        bearings(p,n,1,true,k->sockets.data(),&s);
        s.solve(p,n,1);
        for(int i=0;i<n;i++){
            speed[i]+=p[1+i*13+12].y*(dt/(18*m));
            turn[i]+=speed[i]*dt;
            if(!std::isfinite(turn[i]))std::abort();
            if(t==0)stats.first=max(stats.first,std::abs(speed[i]));
            if(t>=20*hz)stats.tail=max(stats.tail,std::abs(speed[i]));
        }
    }
    stats.work=s.slip_work;
    return stats;
}
}
int main(){
    int errors=0;
    for(int hz:{90,180})for(int mode:{0,1,2}){
        auto baseline=excite(hz,mode,false,6.890625f);
        auto next=excite(hz,mode,true,6.890625f);
        auto isolated=excite(hz,mode,true,0);
        std::printf("hz=%d mode=%d first=%.6f/%.6f late=%.6f/%.6f work=%.6f isolated=%.6f\n",
                    hz,mode,baseline.first,next.first,baseline.tail,next.tail,next.work,isolated.work);
        if(next.first!=baseline.first || !(next.tail<baseline.tail)
            || !(next.work>0) || isolated.work!=0)errors++;
    }
    auto sweep=std::make_unique<SupportSweep>();
    sweep->cyclic_enabled=8;sweep->radii[0]={6.890625f,0,0};
    float peak=0;
    for(int i=0;i<=1000;i++)
        peak=max(peak,std::abs(sweep->torsional(0,.00001f*i,1,1)));
    float release=sweep->torsional(0,.008f,1,1);
    double work=sweep->slip_work;
    for(int i=0;i<1000;i++)sweep->torsional(0,.008f,1,1);
    if(peak!=0 || !(release>0) || work!=sweep->slip_work)errors++;
    std::printf("backbone_error=%.6f unloading=%.6f creep=%.6f errors=%d\n",
                peak,release,sweep->slip_work-work,errors);
    return errors;
}
