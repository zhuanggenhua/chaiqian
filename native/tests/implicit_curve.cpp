// g++ -std=c++20 -O3 native/tests/implicit_curve.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <memory>
#include <cstdio>

namespace {
constexpr V x{1,0,0},y{0,1,0},z{0,0,1};
struct Stack {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    V data[1+256*13]{};
    Kernel::Curve bends[256]{};
    int n;
    V *row(int i){return data+1+i*13;}
    explicit Stack(int count,int hz):n(count){
        k->net.live=true;k->net.width=1;k->bodies=count;
        data[0]={1.f/hz,0,0};
        for(int i=0;i<n;i++){
            auto q=row(i);
            q[0]=x;q[1]=y;q[2]=z;q[7].x=.1f;
            q[8]=x*.041f;q[9]=y*.035f;q[10]=z*.04f;
            if(i&&i<n-1)bends[i].k=6800.f/0.3f;
        }
    }
    bool residual(){
        float dt=data->x;
        V old[16]{},pred[16]{};
        for(int i=0;i<n;i++){
            auto q=row(i);
            q[8].y=q[9].x=.003f*i/n;q[8].z=q[10].x=.004f;
            q[9].z=q[10].y=-.005f;
            q[6]=V{.10f,.05f,.001f}*(i%3-1.f);
            old[i]=q[12]=V{11,7,-1}*(i%4-1.5f);
            bends[i].strain=V{.007f,.003f,-.002f}*(i%3-1.f);
            if(i==6||i==11||i==12)bends[i].k=0;
        }
        k->solve_curve(data,bends);
        V balance{};
        for(int i=0;i<n;i++){
            V *q=row(i);
            pred[i]=q[6]+M(q+8)*q[12]*dt;
            balance+=q[12]-old[i];
        }
        float peak=0;
        for(int i=0;i<n;i++){
            V reaction=row(i)[12]-old[i];
            for(int j=max(1,i-1);j<=min(n-2,i+1);j++){
                auto r=bends[j];
                V angle=r.strain+(pred[j-1]+pred[j+1]-pred[j]*2)*dt;
                reaction+=angle*(r.k*(i==j?-2:1));
            }
            peak=max(peak,reaction.len());
        }
        std::printf("implicit residual=%.6f balance=%.6f\n",peak,balance.len());
        return peak<.003f && balance.len()<.002f;
    }
    float alternating(bool implicit,float web){
        // Narrow one-pier line in the office. Its observed mass is
        // about 9.49 and I^-1_x is .041. Seed a 0.0001 rad perturbation
        // and integrate the vertical, curvature and load-sharing passes.
        k->net.width=1;k->net.live=true;k->net.sizes[0]=1;
        k->net.cells[0][0]=0;
        k->start=1+13*n;
        k->section_return=implicit?4:0;
        float phase[16]{},rate[16]{},dt=data->x;
        V pos[16]{},v[16]{};
        for(int i=0;i<n;i++){
            phase[i]=(i%2?1.f:-1.f)*.0001f;
            pos[i]=y*(i*3.6f+2.95f);
        }
        float peak=0,last=0;
        for(int t=0;t<90;t++){
            last=0;
            data[0]={dt,float(n-1),0};
            for(int i=0;i<n;i++){
                auto q=row(i);
                office::rotation(x,phase[i],q);
                q[4]=pos[i];
                q[3]=pos[i]-q[1]*(i*3.6f+2.95f);
                q[5]=v[i];q[6]=x*rate[i];q[7]={1.f/9.492f,0,0};
                q[8]=x*.041f;q[9]=y*.035f;q[10]=z*.029f;
                q[11]={};q[12]={1,9.492f,0};
                k->suspended_span[i]=true;
                if(i){
                    auto e=data+k->start+14*(i-1);
                    std::fill_n(e,14,V{});
                    e[0]={float(i-1),float(i),0};
                    e[1]=y*(i*3.6f);e[2]={1,1,0};e[3]=y;
                }
            }
            std::fill_n(k->links,n,0);
            k->begin(data);
            float strength[256]{};
            for(int i=0;i<n;i++){
                row(i)[12]={};k->developed[i]=true;
                if(i){
                    auto e=data+k->start+14*(i-1);
                    k->vertical(e,{row(i-1)},{row(i)},k->uprights[i],dt);
                    strength[i]=1;
                }
                // Linearized response of the surrounding diaphragm.
                // In the active 13th floor a reversal of 2.297 rad/s
                // produced a web torque of 2059. At 90 Hz this gives
                // ~54k per radian of predicted rotation for this mode.
                row(i)[12].x-=(phase[i]+rate[i]*dt)*web;
            }
            k->curvature(data,strength);
            k->couple(data,n-1,dt);
            for(int i=0;i<n;i++){
                rate[i]+=dt*(M(row(i)+8)*row(i)[12]).x;
                phase[i]+=dt*rate[i];
                v[i]+=row(i)[11]*(dt/9.492f);
                pos[i]+=v[i]*dt;
                last=max(last,std::abs(rate[i]));
            }
            peak=max(peak,last);
        }
        std::printf("implicit=%d peak=%g last=%g\n",int(implicit),peak,last);
        return last;
    }
};
}
int main(){
    int errors=0;
    for(int hz:{90,180})for(int n:{3,7,16}){
        Stack tower(n,hz);
        if(!tower.residual())++errors;
    }
    for(float web:{0.f,40000.f,50000.f,54000.f,60000.f}){
        Stack a(16,90),b(16,90),legacy(16,90);
        // Preserve the original rigid shear branch for the explicit control.
        a.k->member_flex=legacy.k->member_flex=0;
        std::printf("web=%.1f\n",web);
        float baseline=a.alternating(false,web),test=b.alternating(true,web);
        if(!(legacy.alternating(true,web)<.0001f) || !(test<.0001f) || (web>=50000.f && !(baseline>1.f)))++errors;
    }
    std::printf("errors=%d\n",errors);
    return int(errors!=0);
}
