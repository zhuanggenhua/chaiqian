// Standalone material test, compile with g++ -O3 -std=c++20.
#include "../kernel.hpp"
#include <cstdio>
#include <memory>
#include <chrono>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
constexpr float dt=1.f/90;
int errors=0;
void check(bool ok,const char *what){
    std::printf("%s %s\n",ok?"PASS":"FAIL",what);errors+=!ok;
}
struct Fixture {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    bool balance=true;
    Fixture(bool enabled){k->net.live=true;k->cohesive=enabled;}
    V load(Plastic &h,V d,int fixed,float world=0,float cut=1,float fold=0){
        V a[13]{},b[13]{},p[14]{};
        office::rotation(Z,world+fold,a);
        office::rotation(Z,world,b);
        a[3]=M(b)*d;
        a[4]=a[3]+a[0]*3.25f;b[4]=-b[0]*3.25f;
        a[7]=fixed&1?V{40,1,-1}:V{.025f,0,0};
        b[7]=fixed&2?V{40,1,-1}:V{.025f,0,0};
        p[0]={1,0,1};p[3]=X;p[4]={cut,20,0};p[13]={1,0,1.4f};
        k->transverse(p,{a},{b},h,dt);
        balance&=(a[11]+b[11]).len()<.001f &&
            (a[12]+b[12]+a[4].cross(a[11])+b[4].cross(b[11])).len()<.002f;
        return M(b).local(a[11]);
    }
};
}
int main(){
    Fixture old(false),trial(true);
    std::printf("enabled_by_env=%d\n",std::make_unique<Kernel>()->cohesive);
    float base[4],newton[4];
    for(int i=0;i<4;i++){
        Plastic a,b;
        base[i]=-old.load(a,Y*.08f,i).y;
        newton[i]=-trial.load(b,Y*.08f,i).y;
        std::printf("80mm shear, support mask %d old=%g new=%g\n",i,base[i],newton[i]);
    }
    check(base[0]>base[3] && newton[0]==newton[1] && newton[1]==newton[2] &&
          newton[2]==newton[3],"unchanged ligament across carrier release");
    Plastic c,d;
    for(int i=0;i<=20;i++){
        auto u=X*((i&1)?-.31f:0.f);
        if(!c.broken)old.load(c,u,2);
        trial.load(d,u,2);
    }
    std::printf("closure-only 10 cycles, old travel=%g new=%g\n",c.travel,d.travel);
    check(c.broken && !d.broken && d.bond.damage==0 && d.travel==0,"closure alone cannot sever the tensile bond");
    Plastic m,n;
    V drift=X*.23f+Y*.32f;
    V f=trial.load(m,drift,0,0,1,.13f),g=trial.load(n,drift,0,1.4f,1,.13f);
    check((f-g).len()<.002f && std::abs(m.bond.damage-n.bond.damage)<.0001f,
          "superposed rotation leaves relative response unchanged");
    check(trial.balance,"balanced reactions including bending");
    Plastic hole;
    trial.load(hole,{},0,0,0);
    check(hole.broken,"missing web disconnects immediately");
    Plastic open;
    trial.load(open,X*1.1f,2);
    check(open.broken,"full opening severs the bond");
    for(V direction:{X,Y}){
        DiaphragmBond law{};
        float work=0;
        for(int i=0;i<421;i++)law.traction(direction*(i*.01f),{},X,dt,.044f,.94f,3.374f,164,78,work);
        float target=.5f*.044f*(direction.x?164*.94f:242*3.374f);
        std::printf("fracture work=%g reference=%g\n",work,target);
        check(std::abs(work-target)<.002f && law.damage==1,"integrated fracture energy");
    }
    DiaphragmBond law;
    float work=0;
    auto traction=[&](float x){return law.traction(X*x,{},X,dt,.044f,.94f,3.374f,164,78,work).x;};
    float peak=traction(.38f),spent=work;
    float half=traction(.19f);
    traction(-.1f);
    check(traction(.38f)==peak && work==spent && std::abs(half*2-peak)<.001f,
        "unloading and reloading add no fracture work");
    for(Fixture *run:{&old,&trial}){
        float sum=0;
        auto start=std::chrono::steady_clock::now();
        for(int i=0;i<400000;i++){
            Plastic sample;
            sum+=run->load(sample,drift*(.0001f*(i%10000)),i&3,.2f,1,.16f).len();
        }
        double t=std::chrono::duration<double,std::nano>(std::chrono::steady_clock::now()-start).count();
        std::printf("%s ns/case including fixture reset=%g checksum=%g\n",run==&old?"old":"new",t/400000,sum);
    }
    return errors;
}
