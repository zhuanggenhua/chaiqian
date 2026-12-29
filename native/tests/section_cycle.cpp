// Two 16-storey column lines joined by rigid diaphragms. The end
// displacements include the opposite axial strain from common rotation.
// The excitation is one initial velocity field, no continued forcing.
// g++ -std=c++20 -O3 native/tests/section_cycle.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <memory>
#include <cstdio>
namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
struct Pair {
    std::unique_ptr<Kernel> model=std::make_unique<Kernel>();
    static constexpr int n=16;
    static constexpr float m=10,h=3.6;
    V offset[n]{},velocity[n]{};
    float turn[n]{},spin[n]{};
    V state[1+26*n]{};
    float radius,dt;
    Pair(float speed,int hz,float lever,float local):radius(lever),dt(1.f/hz){
        state[0].x=dt;
        for(auto &r:model->support_sweep.radii)r={6.890625f,0,local};
        for(int i=0;i<n;i++){
            float s=(i+1.f)/n;
            velocity[i].x=s*s*speed;
            spin[i]=-speed*(2.f*i+1)/(h*n*n);
        }
    }
    auto row(int i,int side){return state+1+13*(i*2+side);}
    float step(){
        for(int i=0;i<n;i++)for(int side=0;side<2;side++){
            auto q=row(i,side);
            office::rotation(Z,turn[i],q);
            V pin=Y*((i+1)*h);
            V lever=X*(side?radius:-radius);
            q[8]=pin+lever;
            q[4]=pin+offset[i]+M(q)*lever;
            q[3]=pin+offset[i]-M(q)*pin;
            q[6]=Z*spin[i];
            q[5]=velocity[i]+q[6].cross(M(q)*lever);
            q[7]={m,1,-1};
            q[9]={};q[10]=Z*turn[i];q[11]={0,3,4*m*9.81f};q[12]={1,m,(n-i)*m*9.81f};
        }
        auto &s=model->support_sweep;
        bearings(state,n*2,2,true,model->sockets.data(),&s);
        s.solve(state,n*2,2);
        float worst=0;
        for(int i=0;i<n;i++){
            auto a=row(i,0),b=row(i,1);
            V couple=(M(a)*(X*radius)).cross(b[11]-a[11]);
            velocity[i]+=(a[11]+b[11])*(.5f*dt/m);
            spin[i]+=(a[12].z+b[12].z+couple.z)*(.5f*dt/(m*(18+radius*radius)));
            offset[i]+=velocity[i]*dt;
            turn[i]+=spin[i]*dt;
            worst=max(worst,velocity[i].len());
        }
        return worst;
    }
};
}
struct Observation { float crest=0,late=0,settled=0; };
Observation observe(float speed,float r,int hz,bool axial) {
    Pair t(speed,hz,r,6.890625f);
    auto &s=t.model->support_sweep;
    s.cyclic_enabled=5;
    s.axial_cycle=axial;
    Observation result{};
    int quiet=0;
    V start{};
    for(int i=1;i<=50*hz;i++){
        float v=t.step();
        V d=t.offset[15];
        if(!std::isfinite(d.x)||!std::isfinite(v))std::abort();
        if(i<5*hz)result.crest=max(result.crest,d.x);
        if(v>.12f||(d-start).len()>.1f){start=d;quiet=0;}
        else if(++quiet*10>=39*hz && result.settled==0)result.settled=float(i)/hz;
        if(i>=28*hz && i<36*hz)result.late=max(result.late,v);
    }
    return result;
}
int main(){
    int errors=0;
    for(int hz:{90,180})for(float r:{2.625f,5.25f,6.5f})for(float v:{1.f,3.f}){
        auto a=observe(v,r,hz,false),b=observe(v,r,hz,true);
        std::printf("hz=%d half_span=%.3f kick=%.1f first=%.4f/%.4f late=%.4f/%.4f quiet=%.3f/%.3f\n",
            hz,r,v,a.crest,b.crest,a.late,b.late,a.settled,b.settled);
        if(std::abs(a.crest-b.crest)>.01f*a.crest || b.late>=a.late*.5f ||
           !(b.settled>0) || (a.settled>0 && b.settled>=a.settled))++errors;
    }
    SupportSweep s{};
    float pos=0,old=0;
    double work=0;
    for(int i=0;i<=5000;++i){
        float x=1.e-5f*(i<1000?i:i<3000?2000-i:i-4000);
        float k=1;
        float pressure=x-s.axial(0,x,k);
        if(i<1000 && std::abs(pressure-x)>1.e-7f)++errors;
        if(k<=0)++errors;
        if(i>1000)work+=.5f*(old+pressure)*(x-pos);
        pos=x;old=pressure;
    }
    auto before=s.slip_work;
    for(int i=0;i<1000;i++){
        float k=1;
        if(std::abs(pos-s.axial(0,pos,k)-old)>1.e-7f)++errors;
    }
    if(work<=0 || s.slip_work!=before)++errors;
    std::printf("closed_loop=%.9f held_dissipation=%g errors=%d\n",work,s.slip_work-before,errors);
    return errors!=0;
}
