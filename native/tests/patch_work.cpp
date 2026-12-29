// g++ -O3 -std=c++20 native/tests/patch_work.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
constexpr float dt=1.f/90;
struct Result {
    V force,moment,patch_a,patch_b;
    float power,error,bar_force;
    bool failed;
};
struct Fixture {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    explicit Fixture(bool paired){
        k->patch_work=paired;
        k->net.live=k->cohesive=true;
        k->net.width=k->bodies=2;
        k->bearing_share[0]=k->bearing_share[1]=1;
        k->socket_failure=true;
        for(int i=0;i<4;i++){
            k->net.cells[0][i]=i;
            k->net.cells[1][i]=4+i;
        }
    }
    Result run(int na,int nb,int fixed,float separation,bool couple=false){
        V a[13]{},b[13]{},p[14]{};
        office::rotation(Z,couple?0:.31f,a);
        office::rotation(Z,couple?0:.29f,b);
        a[3]=M(b)*(X*separation);
        a[4]=a[3]+a[0]*3.25f;b[4]=-b[0]*3.25f;
        a[6]=Z*.14f;b[6]=-Z*.14f;
        // Pure opposite couples about a common point. Both engaged
        // patches translate up together, so neither lip slips.
        a[5]=couple?a[6].cross(a[4]):V{.14f,.09f,-.11f};
        b[5]=couple?b[6].cross(b[4]):V{-.21f,.12f,.18f};
        constexpr float ma=40,mb=24;
        a[7]=fixed&1?V{ma,1,-1}:V{1/ma,0,0};
        b[7]=fixed&2?V{mb,1,-1}:V{1/mb,0,0};
        k->mask[0]=(1<<na)-1;k->mask[1]=(1<<nb)-1;
        k->masses[0]=ma;k->masses[1]=mb;
        for(int i=0;i<8;i++)k->patch[i]={};
        auto &u=k->patch[0],&v=k->patch[4];
        // Zero mean modes are admissible independent virtual velocities.
        if(na>1)u.velocity=couple?Y:V{-.47f,.21f,.31f};
        if(nb>1)v.velocity=couple?Y:V{.38f,.14f,-.16f};
        k->patch[1].velocity=-u.velocity;
        k->patch[5].velocity=-v.velocity;
        p[0]={0,1,0};p[3]=X;p[4]={1,ma*mb/(ma+mb),0};p[13]={0,4,1.4f};
        Plastic law;
        k->transverse(p,{a},{b},law,dt);
        // Independent virtual work at the common material point,
        // including the resultant couple of both off-centre skin bars.
        V at=p[3];
        V jump=Body{a}.speed(at)-Body{b}.speed(at)+M(a)*u.velocity-M(b)*v.velocity;
        V moment=a[12]-(at-a[4]).cross(a[11]);
        float expected=a[11].dot(jump)+moment.dot(a[6]-b[6]);
        float power=a[11].dot(a[5])+b[11].dot(b[5])+a[12].dot(a[6])+b[12].dot(b[6])+
            u.drive.dot(u.velocity)*(ma/na)+v.drive.dot(v.velocity)*(mb/nb);
        V global=a[12]+b[12]+a[4].cross(a[11])+b[4].cross(b[11]);
        float scale=1+std::abs(power)+a[11].len()+moment.len();
        float error=max({std::abs(power-expected),global.len(),(a[11]+b[11]).len(),
                         (M(a)*u.drive*(ma/na)-a[11]).len(),
                         (M(b)*v.drive*(mb/nb)-b[11]).len()})/scale;
        float bars=law.broken?a[11].len():(a[11]-p[4]).len();
        return {a[11],a[12],u.drive,v.drive,power,error,bars,law.broken};
    }
};
}
int main(){
    Fixture old(false),trial(true);
    int errors=0;
    auto a=old.run(4,4,3,0,true),b=trial.run(4,4,3,0,true);
    if(!(a.power>0 && b.power<0 && b.force.len()==0 && b.moment.len()>0 &&
         b.patch_a.len()==0 && b.patch_b.len()==0))errors++;
    std::printf("pure couple power=%.6g/%.6g patch=%.6g/%.6g moment=%.6g\n",
                a.power,b.power,a.patch_a.len(),b.patch_a.len(),b.moment.len());
    int cases=0,bars=0,final_bars=0;
    float before=0,after=0;
    for(int i=1;i<=4;i++)for(int j=1;j<=4;j++)for(int fixed=0;fixed<4;fixed++)
    for(float opening:{-.04f,.01f,.058f,.22f,.704f,1.2f}){
        auto lhs=old.run(i,j,fixed,opening),rhs=trial.run(i,j,fixed,opening);
        if((lhs.force-rhs.force).len()!=0 || (lhs.moment-rhs.moment).len()!=0 ||
                !std::isfinite(rhs.error) || rhs.error>2.e-6f)errors++;
        if(rhs.bar_force>1.e-4f){
            bars++;
            if(rhs.failed)final_bars++;
        }
        before=max(before,lhs.error);after=max(after,rhs.error);
        cases++;
        if(i==1||j==1){
            V packet[27]{};
            trial.k->advance(packet,dt);
            if((i==1&&trial.k->patch[0].velocity.len()!=0) ||
               (j==1&&trial.k->patch[4].velocity.len()!=0))errors++;
        }
    }
    if(!bars || !final_bars || !(before>.01f))errors++;
    std::printf("cases=%d bars=%d including_final=%d max_relative_residual=%.6g/%.6g errors=%d\n",
                cases,bars,final_bars,before,after,errors);
    return errors!=0;
}
