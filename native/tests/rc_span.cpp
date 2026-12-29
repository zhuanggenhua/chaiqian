// g++ -O3 -std=c++20 native/tests/rc_span.cpp -o <test-dir>/rc_span.exe
#include "../kernel.hpp"
#include <cstdio>
#include <chrono>
#include <memory>

namespace {
constexpr V X{1,0,0}, Y{0,1,0}, Z{0,0,1};
// Reproduce a displacement-controlled history. Two sides share the
// measured force; choose a test mass so the scale factor is exactly 1/2.
struct Experiment {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    Plastic h;
    Experiment(bool rc){
        k->net.live=true;k->net.width=16;k->rc_bays=rc;k->cohesive=true;
        k->mask[0]=k->mask[1]=1;
        k->masses[0]=k->masses[1]=RcSpan::bay_tonnes;
    }
    float step(float d,float angle=0.f,float section=1.f){
        V a[13]{},b[13]{},p[14]{};
        office::rotation(Z,angle,a);office::rotation(Z,angle,b);
        a[3]=a[1]*(d*6.5f/RcSpan::span);
        a[4]=a[3]+a[0]*3.25f;b[4]=-b[0]*3.25f;
        a[7]=b[7]={RcSpan::bay_tonnes,1,-1};
        p[0]={0,1,1};p[3]=X;p[4]={section,.5f*RcSpan::bay_tonnes,0};p[13]={0,1,1.4f};
        k->transverse(p,{a},{b},h,1.f/90);
        if((a[11]+b[11]).len()>.003f || !std::isfinite(a[11].y))std::abort();
        return -2.f*a[1].dot(a[11]);
    }
};
}
int main(){
    Experiment current(true),old(false),rotated(true);
    int failures=0;
    // A solver correction on a trapped chip is not incoming work.
    // The other body sees the same answer, including a spinning edge.
    {
        Kernel::LooseState chip,slab;
        chip.v={0,-.3f,0};slab.v={0,-.3f,0};
        chip.publish(1,.01f);slab.publish(4,.01f);
        float j=100;
        if(Kernel::impact_speed(140,Y,{},{},&chip.incoming,&slab.incoming,X,X,j)!=0||j!=0)++failures;
        chip.w={0,0,-9};
        chip.publish(1,.01f);
        j=100;
        auto v=Kernel::impact_speed(140,Y,{},{},&chip.incoming,&slab.incoming,X,X,j);
        if(std::abs(v-9)>.001f||std::abs(j-7.2f)>.001f)++failures;
        float back=100;
        auto other=Kernel::impact_speed(140,-Y,{},{},&slab.incoming,&chip.incoming,X,X,back);
        if(std::abs(other-v)>.001f||std::abs(back-j)>.001f)++failures;
        j=5;
        if(Kernel::impact_speed(8,Y,{},{},&chip.incoming,&slab.incoming,X,X,j)!=8||j!=5)++failures;
        chip.external=true;
        chip.publish(1,.01f);
        if(chip.incoming.mass!=0||chip.external)++failures;
    }
    for(float d:{.127f,.406f,.65f,.9f,.7f,.9f,1.08999f,1.11f,1.14f,.1f}){
        float before=old.step(d),after=current.step(d),other=rotated.step(d,.77f);
        std::printf("sample %.6f %.5f %.5f %.3f\n",d,before,after,current.h.span_law.remaining());
        if(std::abs(after-other)>.03f)++failures;
        if(current.h.broken!=(current.h.span_law.remaining()==0))++failures;
        if((d==.7f && std::abs(after)>.01f)||
           (d==.127f && std::abs(after-296)>.01f)||
           (d==.406f && std::abs(after-196)>.01f)||
           (d==1.08999f && std::abs(after-547)>.02f))++failures;
    }
    if(current.h.span_law.remaining()!=0)++failures;
    for(bool rc:{false,true}){
        Experiment test(rc);
        for(int trial=0;trial<5;++trial){
            auto begin=std::chrono::steady_clock::now();
            double total=0;
            for(int i=0;i<100000;++i){
                if(i%100==0)test.h={};
                total+=test.step(.0108f*(i%100));
            }
            double ms=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-begin).count();
            std::printf("100k rc=%d ms=%.3f check=%.3f\n",int(rc),ms,total);
        }
    }
    std::printf("failures=%d\n",failures);
    return failures!=0;
}
