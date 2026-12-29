// g++ -std=c++20 -O3 native/tests/return_steel.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
// Integrate external work independently of the return-map bookkeeping.
// Include minor reversals, unloading to a nonzero strain and sign changes.
bool path(float sign,float slope){
    SupportSweep ref{},trial{};
    ref.cyclic_enabled=trial.cyclic_enabled=8;
    ref.return_steel=false;
    trial.return_steel=true;
    constexpr float k=145000.f;
    const float peak=sign*.003f;
    float old=0,s=0,ref_old=0,ref_s=0;
    double input=0;
    bool ok=true,reverse=false;
    for(float end:{1.f,.49f,.50f,.31f,-.85f,-.72f,-.79f,.2f,0.f}){
        float begin=old;
        constexpr int count=4096;
        for(int i=1;i<=count;i++){
            const float x=i==count?peak*end:begin+(peak*end-begin)*(float(i)/count);
            const float x0=old,s0=s;
            const double before=trial.slip_work;
            const float r=trial.face(x,old,s,k,slope);
            input+=.5*k*(s+s0)*(x-x0);
            if(end==1.f){
                ok&=r==ref.face(x,ref_old,ref_s,k,slope) && s==ref_s && r==0;
            }
            if(x*s<0) reverse=true;
            ok&=std::abs(s)<=std::abs(x)+1.e-9f && trial.slip_work>=before;
            ok&=std::abs(input-trial.slip_work-.5*k*s*s/slope)<1.e-5;
        }
        // No stress relaxation or energy cost on an unchanged opening.
        const double work=trial.slip_work;
        const float last_stress=s;
        for(int i=0;i<1000;i++)trial.face(peak*end,old,s,k,slope);
        ok&=work==trial.slip_work && s==last_stress;
    }
    ok&=reverse && input>0 && s==0;
    // Splitting a step at zero must give the same response and work.
    float x=peak,y=peak,xa=x,ya=y;
    double before=trial.slip_work;
    trial.face(-.4f*peak,x,y,k,slope);
    double split=trial.slip_work;
    trial.face(0,xa,ya,k,slope);
    trial.face(-.4f*peak,xa,ya,k,slope);
    ok&=y==ya && std::abs((split-before)-(trial.slip_work-split))<1.e-7;
    std::printf("slope=%.0f sign=%+.0f work=%.7f error=%.2g ok=%d\n",
                slope,sign,input,input-before,int(ok));
    return ok;
}

struct Result {
    float peak=0,late_speed=0,range=0,mean=0;
    bool responsive=false;
};
// Same 16-storey gravity-loaded line and single initial impulse as the
// cyclic benchmark, using the production mode including axial and shear.
Result response(int hz,float radius2,bool enabled){
    auto model=std::make_unique<Kernel>();
    auto &s=model->support_sweep;
    s.return_steel=enabled;
    s.microslip=false; // isolate the steel branch from parallel face friction
    s.cyclic_enabled=8;
    for(auto &r:s.radii)r={6.890625f,0,radius2};
    constexpr int n=16;
    constexpr float h=3.6f,m=10,speed=3;
    constexpr V Y{0,1,0},Z{0,0,1};
    const float dt=1.f/hz;
    V packet[1+13*n]{},v[n]{},offset[n]{};
    float turn[n]{},spin[n]{};
    packet[0].x=dt;
    for(int i=0;i<n;i++){
        const float u=(i+1.f)/n;
        v[i].x=u*u*speed;
        spin[i]=-speed*(2.f*i+1)/(h*n*n);
    }
    auto tick=[&](){
        for(int i=0;i<n;i++){
            V *q=packet+1+13*i;
            office::rotation(Z,turn[i],q);
            q[8]=Y*(h*(i+1));
            q[4]=q[8]+offset[i];
            q[3]=q[4]-M(q)*q[8];
            q[5]=v[i]; q[6]=Z*spin[i]; q[7]={m,1,-1};
            q[9]={}; q[10]=Z*turn[i];
            q[11]={0,3,4*m*9.81f}; q[12]={1,m,(n-i)*m*9.81f};
        }
        bearings(packet,n,1,true,model->sockets.data(),&s);
        s.solve(packet,n,1);
        float fast=0;
        for(int i=0;i<n;i++){
            const V *q=packet+1+13*i;
            v[i]+=q[11]*(dt/m);
            spin[i]+=q[12].z*(dt/(18*m));
            offset[i]+=v[i]*dt;
            turn[i]+=spin[i]*dt;
            if(!std::isfinite(v[i].len()+spin[i]+offset[i].len()))std::abort();
            fast=max(fast,v[i].len());
        }
        return fast;
    };
    Result result;
    float lo=1.e9f,hi=-1.e9f;
    for(int i=0;i<42*hz;i++){
        float fast=tick(),roof=offset[n-1].x;
        if(i<=5*hz)result.peak=max(result.peak,roof);
        if(i>=28*hz){
            result.late_speed=max(result.late_speed,fast);
            lo=min(lo,roof);hi=max(hi,roof);
        }
    }
    result.range=hi-lo;
    result.mean=(hi+lo)*.5f;
    float x0=offset[n-1].x;
    v[n-1].x-=1.f;
    for(int i=0;i<hz;i++){
        tick();
        if(offset[n-1].x<x0-.01f)result.responsive=true;
    }
    return result;
}
}
int main(){
    bool ok=true;
    for(float slope:{3.f,12.f})for(float sign:{1.f,-1.f})ok&=path(sign,slope);
    for(int hz:{90,180})for(float r:{0.f,6.890625f,10.5625f}){
        auto a=response(hz,r,false),b=response(hz,r,true);
        bool pass=std::abs(a.peak-b.peak)<.001f*a.peak && b.late_speed<.25f*a.late_speed &&
            b.range<.1f*a.range && b.responsive;
        ok&=pass;
        std::printf("hz=%d R2=%.4f peak=%.5f/%.5f late_v=%.5f/%.5f travel=%.5f/%.5f "
                    "residual=%.5f/%.5f responsive=%d ok=%d\n",hz,r,a.peak,b.peak,
                    a.late_speed,b.late_speed,a.range,b.range,a.mean,b.mean,int(b.responsive),int(pass));
    }
    return int(!ok);
}
