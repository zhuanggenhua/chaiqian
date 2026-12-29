// Compile outside the repository with g++ -std=c++20 -O3.
// -DROCKING_BASELINE -I<saved header directory> -Inative selects
// a saved pre-change kernel_legacy.hpp for the same diagnostic inputs.
#ifdef ROCKING_BASELINE
#include "kernel_legacy.hpp"
#else
#include "../kernel.hpp"
#endif
#include <chrono>
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
constexpr float dt=1.f/90;
struct Test {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    V body[26]{},edge[14]{};
    V *a=body,*b=body+13;
    Plastic h{};
    Test(){
        h.split=true;
        k->net.live=true;
        k->net.width=1;k->net.sizes[0]=4;
        for(int i=0;i<4;i++)k->net.cells[0][i]=i;
    }
    void pose(float gap,float bend,float approach,float tilt=0,float slip=0){
        std::fill_n(body,26,V{});
        std::fill_n(edge,14,V{});
        office::rotation(X,tilt,a);
        office::rotation(Z,bend,b);
        for(int i=0;i<3;i++)b[i]=M(a)*b[i];
        a[4]=-a[1]*1.8f;
        b[3]=a[1]*gap+a[0]*slip;b[4]=b[3]+b[1]*1.8f;b[5]=-a[1]*approach;
        for(auto *r:{a,b}){
            r[7].x=.01f;
            r[8]=X*.00045f;r[9]=Y*.00045f;r[10]=Z*.00045f;
        }
        edge[0].y=1;edge[2]={1,1,0};
        for(int i=0;i<4;i++)edge[i+3]={i&1?3.25f:-3.25f,1,i&2?2.625f:-2.625f};
        k->vertical(edge,{a},{b},h,dt);
    }
    bool balanced()const{
        return (a[11]+b[11]).len()<.02f &&
            (a[12]+b[12]+a[4].cross(a[11])+b[4].cross(b[11])).len()<.1f;
    }
};
}

int main(){
    Test x;
    int errors=0;
    x.pose(-.065f,0,0);
    float seated=x.b[11].y;
    if(!(seated>0 && x.balanced()))++errors;
    x.pose(0,0,0);
    if(x.b[11].len()>.001f)++errors;
    x.pose(.16f,.11f,0);
    float force=x.b[11].y,torque=x.b[12].z,work=x.h.work;
    if(!(force>0 && torque<0 && x.balanced() && !x.h.broken))++errors;
    x.pose(.16f,.11f,0,1.23f);
    float error=std::abs(force-x.a[1].dot(x.b[11]))+std::abs(torque-x.a[2].dot(x.b[12]));
    std::printf("seat=%.4f toe=%.4f moment=%.4f rotated_error=%.6f creep=%.6f\n",
                seated,force,torque,error,x.h.work-work);
    if(!(error<.1f && x.balanced() && std::abs(x.h.work-work)<.01f))++errors;
    x.pose(1.1f,0,0);
    if(!x.h.broken || x.b[11].len()>.001f)++errors;
    x.pose(-.065f,0,0);
    if(x.b[11].len()>.001f)++errors;

    // Sliding beyond the last column should restore Jolt contact even
    // though the anchored bars still pull. Returning over the footprint
    // must not re-enable the native unilateral contact on the same pair.
    x.h={};x.h.split=true;
    x.pose(-.02f,0,0,0,.71f);
    std::printf("contact_open=%d broken=%d pull=%g\n",int(x.h.contact_open),int(x.h.broken),x.b[11].x);
    if(!x.h.contact_open || x.h.broken || x.b[11].x>=0 || x.edge[12].z!=1 || !x.balanced())++errors;
    x.pose(-.065f,0,0);
    if(x.b[11].len()>.001f || !x.h.contact_open)++errors;

    // Closing test just after concrete fracture. The two equal masses
    // have opposite axial motion, with no external force or restitution.
    x.h={};x.h.split=true;
    float gap=.005f,v=-1.8f,depth=0,max_speed=0;
    for(int i=0;i<90;i++){
        x.pose(gap,0,-v);
        v+=dt*(x.b[11].y-x.a[11].y)*.01f;
        gap+=dt*v;
        depth=max(depth,-gap);max_speed=max(max_speed,std::abs(v));
        if(x.h.broken)break;
    }
    std::printf("closure_peak=%.4f peak_speed=%.4f detached=%d\n",depth,max_speed,int(x.h.broken));
    if(!(depth<.1f && max_speed<1.81f && !x.h.broken))++errors;

    auto start=std::chrono::steady_clock::now();
    float checksum=0;
    for(int i=0;i<100000;i++){
        x.h={};x.h.split=true;
        x.pose(.16f,.11f,(i%100)*.005f);
        checksum+=x.b[11].y;
    }
    double ns=std::chrono::duration<double,std::nano>(std::chrono::steady_clock::now()-start).count();
    std::printf("ns_per_split=%.2f checksum=%.0f errors=%d\n",ns/100000,checksum,errors);
    return errors!=0;
}
