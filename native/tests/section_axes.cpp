// g++ -O3 -std=c++20 native/tests/section_axes.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
// Rotate a gravity-free joint about its actual foot. Read the resisting
// couple before implicit condensation. There is no translational work.
struct Joint {
    std::unique_ptr<Kernel> kernel=std::make_unique<Kernel>();
    SupportSweep &s=kernel->support_sweep;
    V packet[14]{};
    Joint(int hz,V R,int enabled){
        s.section_axes=enabled;
        s.coupled=1;s.cyclic_enabled=8;s.return_steel=true;s.maxwell=0;
        s.radii[0]=R;
        packet[0].x=1.f/hz;
    }
    V load(V e,float budget=3.f){
        V *q=packet+1;
        office::rotation(e.unit(),e.len(),q);
        q[8]={0,3.6f,0};
        q[4]=M(q)*q[8];
        q[7]={10,1,-1};q[9]={};q[10]=e;
        q[11]={0,budget,40*9.81f};q[12]={};
        bearings(packet,1,1,true,kernel->sockets.data(),&s);
        return -q[12];
    }
};

double loop(int hz,V R,int sign,int enabled,float radius,double &loss){
    Joint j(hz,R,enabled);
    V base={.009f,0,.005f};
    j.load(base*1.05f);
    j.load(base);
    const int n=hz*4;
    auto at=[&](int i){
        double t=sign*6.283185307179586*(i%n)/n;
        return base+V{float(std::cos(t)),0,float(std::sin(t))}*radius;
    };
    // Establish a repeatable cycle even for excursions that reach yield.
    for(int i=0;i<n;i++)j.load(at(i));
    V last=at(0),m=j.load(last);
    double start=j.s.slip_work,work=0;
    for(int i=1;i<=n;i++){
        V e=at(i),next=j.load(e);
        work+=.5*(m+next).dot(e-last);
        last=e;m=next;
    }
    loss=j.s.slip_work-start;
    return work;
}

bool verify(int hz,V R){
    Joint a(hz,R,0),b(hz,R,1);
    float diff=0;
    for(int i=1;i<=hz;i++){
        V e=V{.009f,0,.005f}*(float(i)/hz);
        V first=a.load(e);
        diff=max(diff,(first-b.load(e)).len());
    }
    b.load({});
    bool ok=diff<.001f && b.s.slip_work>0;
    for(int sign:{-1,1}){
        double loss=0;
        double old=loop(hz,R,sign,false,.00003f,loss);
        double fixed=loop(hz,R,sign,true,.00003f,loss);
        ok&=std::abs(old)>1.e-5 && std::abs(fixed)<2.e-6 && loss==0;
        double dissipated=loop(hz,R,sign,true,.0012f,loss);
        ok&=loss>0 && std::abs(dissipated-loss)<.001*loss;
        std::printf("hz=%d rxz=%.3f dir=%+d first_delta=%.6f elastic=%+.8f/%+.8f "
                    "sliding=%.6f recorded=%.6f ok=%d\n",
                    hz,R.y,sign,diff,old,fixed,dissipated,loss,int(ok));
    }
    // Under plastic return a repeated position must reproduce the same
    // moment with no further set, even for a non-diagonal section.
    Joint y(hz,R,true);
    const V e={.054f,0,.043f};
    V m=y.load(e,.15f);
    double w=y.kernel->sockets[0].work;
    V repeat=y.load(e,.15f);
    std::printf("plastic=%.8f drift=%.8f extra=%.8f\n",w,(repeat-m).len(),y.kernel->sockets[0].work-w);
    return ok && w>0 && (repeat-m).len()<.01f &&
           std::abs(y.kernel->sockets[0].work-w)<.001;
}
}
int main(){
    bool ok=true;
    if(!std::getenv("CQ_SECTION_AXES") && !std::getenv("CQ_MAXWELL") &&
       !std::getenv("CQ_CYCLIC") && !std::getenv("CQ_RETURN_STEEL") &&
       !std::getenv("CQ_COUPLED_SWEEP")){
        auto s=std::make_unique<SupportSweep>();
        // Test the shipped configuration too, before tuning the isolated
        // joint above. A relaxation arm would bypass the section entirely.
        ok=s->use_axes() && !s->relaxes();
        std::printf("production_axes=%d relaxation=%d\n",s->use_axes(),s->relaxes());
    }
    for(int hz:{90,180})for(V R:{V{6.890625f,0,0},V{6.890625f,-3.f,3.f}})
        ok&=verify(hz,R);
    return !ok;
}
