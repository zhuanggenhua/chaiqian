// g++ -std=c++20 -O3 native/tests/committed_history.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
struct Result {
    V acceleration[4]{};
    float error=0;
    double work=0;
};

// Two seated storeys with a floor load arriving after the support predictor.
// Independently reconstruct the end-of-step strain from the two final
// velocities. A single support's mass or a trial-stage velocity is insufficient.
Result run(int hz,bool commit,int direction){
    auto kernel=std::make_unique<Kernel>();
    auto &s=kernel->support_sweep;
    s.coupled=1;s.section_axes=true;s.cyclic_enabled=8;s.return_steel=true;
    s.maxwell=0;s.twist_loop=true;s.microslip=true;s.axial_cycle=true;
    s.committed_history=commit;
    s.radii[1]={6.890625f,-3.f,3.f};
    const float dt=1.f/hz;
    constexpr V Y{0,1,0};
    constexpr float angle=.004f;
    V data[27]{};
    data->x=dt;
    V *lo=data+1,*hi=lo+13;
    for(int i=0;i<2;i++){
        auto q=lo+13*i;
        office::rotation(Y,angle,q);
        q[8]=Y*(3.6f*(i+1));
        q[4]=M(q)*q[8];
        q[7]={i?12.f:18.f,1,-1};q[10]=Y*angle;
        q[11]={0,3,4*18*9.81f};q[12]={1,q[7].x,i?118.f:295.f};
    }
    if(direction){
        hi[5]=V{.02f,-.03f,.01f}*direction;
        lo[5]=V{-.012f,.024f,-.015f}*direction;
        hi[6]=V{.023f,.01f,-.021f}*direction;
        lo[6]=V{.007f,-.006f,.009f}*direction;
    }
    bearings(data,2,1,true,kernel->sockets.data(),&s);
    hi[11]+=V{-115,152,84};hi[12]+=V{133,75,-245};
    lo[11]+=V{53,-84,-67};lo[12]+=V{-215,-86,195};
    s.solve(data,2,1);
    auto omega=[&](V *q){return q[6]+q[12]*(dt/(18*q[7].x));};
    auto speed=[&](V *q){return q[5]+q[11]*(dt/q[7].x)+omega(q).cross(lo[4]-q[4]);};
    const V displacement=M(lo).local(speed(hi)-speed(lo))*dt;
    const V angle_step=M(lo).local(omega(hi)-omega(lo))*dt;
    V projected=s.axes[1].strain(angle_step);
    projected.y=angle_step.y;
    const float mismatch=(s.struts[1].slip[0]-displacement).len()+
                         (s.joints[1].slip[0]-projected).len();
    return {{lo[11],lo[12],hi[11],hi[12]},mismatch,s.slip_work};
}

// A rejected trial beyond the friction threshold, followed by a zero
// accepted strain, should leave neither plastic displacement nor work.
bool rollback(int hz){
    auto s=std::make_unique<SupportSweep>();
    s->committed_history=true;s->section_axes=true;s->coupled=1;
    s->cyclic_enabled=8;s->return_steel=true;s->maxwell=0;
    V p[14]{};
    const float dt=1.f/hz;
    p[0].x=dt;p[8]={1,1,-1};
    if(!s->begin_trial(1,1))return false;
    const V u={.001f,-.001f,.002f},e={.003f,0,-.002f};
    s->save_foot(0,{},u,1,1050,true);
    float k=2450;
    s->axial(0,u.y,k);
    s->section_frame(0,{14500,0,14500});
    s->save_bend(0,e);
    s->section_cycle(0,e,14500);
    s->micro_k[0]=1;
    s->micro[0][0].force(u.x,1,s->slip_work);
    auto &h=s->struts[0].slip;
    s->face(u.x,h[0].x,h[1].x,892.5f,3);
    if(!(s->slip_work>0))return false;
    p[12]=u*(-1.f/(dt*dt));
    p[13]=e*(-18.f/(dt*dt));
    s->commit_trial(p,1,1);
    return s->slip_work<1.e-12 && s->micro[0][0].plastic[0]==0 &&
           s->joints[0].slip[0].len()<1.e-8f && h[0].len()<1.e-8f;
}
}

int main(){
    bool ok=true;
    for(int hz:{90,180}){
        bool reset=rollback(hz);
        for(int direction:{-1,0,1}){
            auto a=run(hz,false,direction),b=run(hz,true,direction);
            float delta=0;
            for(int j=0;j<4;j++)delta=max(delta,(a.acceleration[j]-b.acceleration[j]).len());
            bool pass=reset && a.error>1.e-5f && b.error<1.e-8f && delta==0 && b.work>=0;
            std::printf("hz=%d sign=%d mismatch=%.7g/%.7g same_step_delta=%g reset=%d ok=%d\n",
                        hz,direction,a.error,b.error,delta,int(reset),int(pass));
            ok&=pass;
        }
    }
    return !ok;
}
