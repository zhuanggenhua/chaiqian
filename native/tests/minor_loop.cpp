#include "../kernel.hpp"
#include <cstdio>
#include <memory>

int main(){
    int failures=0;
    auto check=[&](bool ok,const char* label){
        if(!ok){std::printf("FAIL %s\n",label);++failures;}
    };
    auto s=std::make_unique<SupportSweep>();
    auto &mode=s->sway;
    mode.sample(3,1);
    mode.sample(2,-1);
    mode.sample(1,-1);
    mode.sample(1.5f,1);
    check(!mode.returning,"primary branch");
    mode.sample(2.5f,1);
    mode.sample(2,-1);
    check(mode.returning,"nested return");
    mode.sample(.25f,-1);
    check(!mode.returning,"larger shock");
    // Nonzero permanent offset and angle. Entering at the current state
    // must not inject momentum or try to straighten the damaged seat.
    auto &r=s->returning[0];
    const V x{.08f,.10f,-.15f},a{.01f,0,.03f},k{250,400,170};
    double loss=0;
    r.engage(x,a);
    check(!r.advance(x,r.slide,k,.9f,loss).len() && !r.advance(a,r.angle,k,.9f,loss).len() && !loss,"no initial kick");
    for(int hz:{90,180}){
        float keep=1.f/(1.f+6.28318530718f*.30f/hz);
        auto z=x+V{.02f,-.03f,.015f};
        double base=loss;
        auto energy=[&](){
            auto e=z-r.slide;
            return .5f*e.dot({e.x*k.x,e.y*k.y,e.z*k.z});
        };
        double start=energy();
        r.engage(z,a);
        check(energy()==start,"no resetting existing strain");
        for(int i=0;i<hz;++i){
            double prev=energy();
            r.advance(z,r.slide,k,keep,loss);
            check(energy()<prev,"passive relaxation");
        }
        check(std::abs(start-(loss-base)-energy())<1.e-5,"energy balance");
        r.active=false;
        r.engage(x,a);
    }
    V p[14]{};
    p[0].x=1.f/90;
    p[8]={1,1,-1};p[13].z=1;
    mode.returning=true;
    s->cycle(p,1);
    check(!mode.returning && !r.active,"changed footing cancels previous history");
    std::printf("MINOR_LOOP loss=%.9g failures=%d\n",loss,failures);
    return failures!=0;
}
