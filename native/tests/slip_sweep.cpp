// Standalone: g++ -O3 -std=c++20 native/tests/slip_sweep.cpp -o <temp exe>
// Check both lateral modes without Jolt, rendering or external constraints.
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0}, Y{0,1,0}, Z{0,0,1};
constexpr float dt=1.f/90;
constexpr int levels=16, width=2, count=width*levels;
struct Fixture {
    V data[1+13*count]{};
    std::unique_ptr<Kernel> kernel=std::make_unique<Kernel>();
    SupportSweep &s=kernel->support_sweep;
    V *body(int i){return data+1+13*i;}
    Fixture(int mode){
        data->x=dt;
        s.lateral=mode;
        s.cyclic_enabled=7;
    }
    // First drive the face along its loading envelope. The return branch
    // is still engaged along X, but has fully unloaded along Z.
    bool tangent(int i,V x,V z,float k) {
        auto &history=s.struts[i].slip;
        for(float u:{.04f,.035f})s.face(u,history[0].x,history[1].x,k*.65f,3);
        for(float u:{.04f,.015f})s.face(u,history[0].z,history[1].z,k*.65f,3);
        s.set_shear(i,x,z,k,{.035f,0,.015f},1);
        return std::abs(s.shear_k[i][0]/k-(s.lateral==1?1.f:2.3f))<1.e-6f &&
               std::abs(s.shear_k[i][1]/k-(s.lateral==1?1.f:.35f))<1.e-6f;
    }
    // An eccentric point, unequal masses and a rotated local frame.
    // Compare one row to the exact backward Euler reaction.
    bool eccentric(int lane){
        V axes[3];
        office::rotation(V{.5f,1,.7f}.unit(),.84f,axes);
        V n=axes[lane*2],p{.32f,1.8f,.7f};
        auto a=body(0),b=body(1);
        a[4]={-.8f,.35f,1.7f};b[4]={.9f,3.12f,1.f};
        a[7]={8,1,-1};b[7]={11,1,-1};
        Body{a}.add(p,-n*700,{});
        Body{b}.add(p,n*700,{});
        s.rows[1].k=2450*11;s.rows[1].at=p;
        if(!tangent(1,axes[0],axes[2],1050*11))return false;
        s.transverse(data,2,1,lane);
        float inv=0;
        for(auto q:{a,b}){
            V arm=(p-q[4]).cross(n);
            inv+=(1+arm.dot(arm)/18)/q[7].x;
        }
        float expected=700/(1+dt*dt*s.shear_k[1][lane]*inv);
        V force=a[11]+b[11],torque=a[12]+b[12]+a[4].cross(a[11])+b[4].cross(b[11]);
        float residual=(b[11]-n*expected).len();
        std::printf("lane=%d force=%g torque=%g residual=%g\n",lane,force.len(),torque.len(),residual);
        return force.len()<.001f && torque.len()<.001f && residual<.001f;
    }
    // Exercise production row assembly. Leave the bottom ends free.
    // Cut a previously populated row with live neighbours on both sides.
    // Subtract an unforced replay to isolate transmission across the cut
    // from roundoff in the common rotating velocity field.
    bool assembly(){
        constexpr int cut=width*8;
        float rigid=0,leak=0,reaction=0;
        V bias[count]{},spin_bias[count]{};
        for(int test=0;test<3;test++){
            std::fill_n(data+1,13*count,V{});
            for(int i=width;i<count;i++){
                auto q=body(i);
                office::rotation(V{1,3,-2}.unit(),.41f,q);
                q[3]={1,-3,2};
                q[8]={float(i%width)*4,3.6f*(i/width+1),0};
                q[4]=Body{q}.point(q[8]);
                q[6]={.08f,-.12f,.13f};
                q[5]=V{.7f,1.5f,-.3f}+q[6].cross(q[4]);
                q[7]={10,test && i==cut?0.f:1.f,-1};
                q[11]={0,3,100};
            }
            bearings(data,count,width,true,kernel->sockets.data(),&s);
            if(test==2)body(cut-width)[11]+=body(cut-width)[0]*50;
            s.solve(data,count,width);
            for(int i=0;i<count;i++){
                auto q=body(i);
                float force=(q[11]-bias[i]).len()+(q[12]-spin_bias[i]).len();
                if(test==0)rigid=max(rigid,force);
                else if(test==1){bias[i]=q[11];spin_bias[i]=q[12];}
                else if(i>=cut || i%width)leak=max(leak,force);
                else if(i==cut-2*width)reaction=force;
            }
        }
        std::printf("rigid=%g across_cut_or_other_line=%g connected=%g\n",rigid,leak,reaction);
        return rigid<.001f && leak==0 && reaction>1 && s.rows[cut].k==0;
    }
    // Free 16-storey line. Freeze the two distinct tangents at this
    // predictor for a linear energy test. In this configuration X/Z have
    // orthogonal Jacobians. The coupled solve must satisfy the discrete
    // work identity, including both translational and rotary inertia.
    bool energy(int hz){
        float h=data->x=1.f/hz;
        V slip[levels]{};
        for(int i=0;i<levels;i++){
            auto q=body(i);
            q[4]=Y*(3.6f*i);
            q[7]={float(8+i%5),1,-1};
            if(!i)continue;
            auto &r=s.rows[i];
            r.at=q[4]-Y*1.8f;r.k=2450*q[7].x;r.axis=Y;r.weight=100;
            if(!tangent(i,X,Z,1050*q[7].x))return false;
        }
        body(7)[5]={.4f,0,-.6f};
        body(6)[6]={.15f,0,.08f};
        auto potential=[&](int i,V d){return .5f*(s.shear_k[i][0]*d.x*d.x+s.shear_k[i][1]*d.z*d.z);};
        auto total=[&](){
            double value=0;
            for(int i=0;i<levels;i++){
                auto q=body(i);
                value+=.5*q[7].x*(q[5].dot(q[5])+18*q[6].dot(q[6]))+potential(i,slip[i]);
            }
            return value;
        };
        double initial=total(),old=initial,peak=0;
        for(int t=0;t<2*hz;t++){
            for(int i=0;i<levels;i++)body(i)[11]=body(i)[12]={};
            for(int i=1;i<levels;i++){
                auto p=s.rows[i].at;
                Body a{body(i-1)},b{body(i)};
                V d=slip[i]+(b.speed(p)-a.speed(p))*h;
                V f{-d.x*s.shear_k[i][0],0,-d.z*s.shear_k[i][1]};
                a.add(p,-f,{});b.add(p,f,{});
            }
            s.solve(data,levels,1);
            double loss=0;
            for(int i=0;i<levels;i++){
                auto q=body(i);
                V dv=q[11]*(h/q[7].x),dw=q[12]*(h/(18*q[7].x));
                q[5]+=dv;q[6]+=dw;
                loss+=.5*q[7].x*(dv.dot(dv)+18*dw.dot(dw));
                if(!i)continue;
                auto p=s.rows[i].at;
                V move=(Body{q}.speed(p)-Body{body(i-1)}.speed(p))*h;
                slip[i]+=move;
                loss+=potential(i,move);
            }
            double next=total();
            if(!std::isfinite(next) || next>old+initial*1.e-6)return false;
            peak=max(peak,std::abs(next-old+loss)/initial);
            old=next;
        }
        std::printf("hz=%d E0=%.6f Eend=%.6f work_residual=%.3g\n",hz,initial,old,peak);
        return old>0 && old<initial && peak<1.e-6;
    }
};
}
int main(){
    int errors=0;
    for(int mode:{1,2}){
        std::printf("CQ_SLIP_SWEEP=%d\n",mode);
        for(int lane:{0,1})if(!Fixture(mode).eccentric(lane))++errors;
        if(!Fixture(mode).assembly())++errors;
        for(int hz:{90,180})if(!Fixture(mode).energy(hz))++errors;
    }
    std::printf("errors=%d\n",errors);
    return int(errors!=0);
}
