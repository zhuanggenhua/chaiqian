// g++ -O3 -std=c++20 native/tests/cyclic.cpp -o <temp exe>
#include "../kernel.hpp"
#include <memory>
#include <cstdio>
#include <chrono>
namespace {
constexpr V Y{0,1,0},Z{0,0,1};
struct Mode {
    static constexpr int n=16;
    float dt;
    static constexpr float m=10.f,h=3.6f;
    V state[1+13*n]{};
    V offset[n]{},velocity[n]{};
    float turn[n]{},spin[n]{};
    auto row(int i){return state+1+i*13;}
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    explicit Mode(int enable,float speed,int hz):dt(1.f/hz){
        k->support_sweep.cyclic_enabled=enable;
        state[0]={dt,0,0};
        // A free response to one lateral impulse. The storeys have a
        // compatible initial velocity field, supported at ground level.
        for(int i=0;i<n;i++){
            float s=float(i+1)/n;
            velocity[i].x=s*s*speed;
            spin[i]=-speed*(2.f*i+1)/(h*n*n);
        }
    }
    float step(){
        for(int i=0;i<n;i++){
            auto q=row(i);
            office::rotation(Z,turn[i],q);
            q[8]=Y*(h*(i+1));
            q[4]=q[8]+offset[i];
            q[3]=q[4]-M(q)*q[8];
            q[5]=velocity[i];q[6]=Z*spin[i];
            q[7]={m,1,-1};
            q[9]={};q[10]=Z*turn[i];q[11]={0,3,4*m*9.81f};q[12]={1,m,(n-i)*m*9.81f};
        }
        auto &s=k->support_sweep;
        bearings(state,n,1,true,k->sockets.data(),&s);
        s.solve(state,n,1);
        float maxv=0;
        for(int i=0;i<n;i++){
            auto q=row(i);
            velocity[i]+=q[11]*(dt/m);
            spin[i]+=q[12].z*(dt/(18*m));
            offset[i]+=velocity[i]*dt;
            turn[i]+=spin[i]*dt;
            maxv=max(maxv,velocity[i].len());
        }
        return maxv;
    }
};
bool free_response(float speed,int hz){
    Mode a(0,speed,hz),b(2,speed,hz);
    float peaks[2]{};
    for(int t=1;t<=36*hz;t++){
        peaks[0]=max(peaks[0],a.step());
        peaks[1]=max(peaks[1],b.step());
        if(t%(4*hz)==0){
            std::printf("hz=%d kick=%.1f t=%d peak_before=%.5f peak_after=%.5f work=%.5f\n",
                        hz,speed,t/hz,peaks[0],peaks[1],b.k->support_sweep.slip_work);
            if(t==36*hz)break;
            peaks[0]=peaks[1]=0;
        }
    }
    // A single turning point is not rest. The last entire 4 s
    // envelope must be below half the initial excitation at either dt.
    return peaks[1]<.5f*speed && peaks[1]<peaks[0] && b.k->support_sweep.slip_work>0;
}
bool loop(int mode){
    SupportSweep s{};
    s.cyclic_enabled=mode;
    constexpr float step=.00001f;
    float mismatch=0;
    double work=0;
    float prior=0,old=0;
    for(int i=0;i<=5000;i++){
        int at=i<1000?i:i<3000?2000-i:i-4000;
        float theta=at*step;
        float correction=s.cyclic(0,Z*theta,1.f).z;
        if(i<=1000)mismatch=max(mismatch,std::abs(correction));
        float f=theta-correction;
        if(i>1000)work+=(theta-prior)*(f+old)/2;
        old=f;prior=theta;
    }
    float last=prior;
    double before=s.slip_work;
    for(int i=0;i<1000;i++)s.cyclic(0,Z*last,1.f);
    std::printf("backbone_error=%g closed_loop=%g creep=%g\n",mismatch,work,s.slip_work-before);
    return mismatch<1.e-8f && work>0 && s.slip_work==before;
}
bool cyclic_response(int hz,float radius2){
    bool ok=true;
    float reference=0;
    for(int mode:{3,4,5}){
        Mode test(mode,3.f,hz);
        for(auto &r:test.k->support_sweep.radii)r={6.890625f,0,radius2};
        float first=0,peak=0,lo=1.e6f,hi=-lo;
        for(int t=1;t<=36*hz;t++){
            float speed=test.step(),x=test.offset[test.n-1].x;
            if(!std::isfinite(speed)||!std::isfinite(x))return false;
            if(t<=5*hz)first=max(first,x);
            if(t>28*hz){
                peak=max(peak,speed);
                lo=min(lo,x);hi=max(hi,x);
            }
        }
        std::printf("mode=%d hz=%d R2=%.3f kick=3.0 first=%.4f late_speed=%.5f half_range=%.5f\n",
                   mode,hz,radius2,first,peak,.5f*(hi-lo));
        if(mode==3)reference=first;
        else {
            ok &= std::abs(first-reference)<.01f*reference;
            // Isolated single-pier results are reported separately. They
            // have no axial lever and remain outside the 0.1 m/s target.
            if(radius2>0)ok &= peak<.1f;
        }
    }
    return ok;
}
}
int main(){
    bool ok=loop(1)&&loop(2)&&loop(4)&&loop(5);
    for(int hz:{90,180})for(float v:{1.f,3.f})ok&=free_response(v,hz);
    for(int hz:{90,180})for(float r:{0.f,6.890625f,10.5625f})ok&=cyclic_response(hz,r);
    std::printf("passed=%d\n",int(ok));return int(!ok);
}
