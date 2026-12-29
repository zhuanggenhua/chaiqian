// g++ -std=c++20 -O3 native/tests/bond_law.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
constexpr float dt=1.f/90;
int checks=0,errors=0;
void check(bool ok,const char *what){
    ++checks;
    if(!ok){std::printf("FAIL %s\n",what);++errors;}
}
bool near(float a,float b){return std::abs(a-b)<.0002f*max(1.f,std::abs(a));}
struct Trial {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    Plastic h;
    V force{},torque{};
    Trial(bool enabled=true){
        k->net.live=true;k->net.bond_law=enabled;k->cohesive=true;
        k->mask[0]=k->mask[1]=1;k->masses[0]=k->masses[1]=40;
    }
    void load(float gap,float yaw=0,float world=0,float roll=0){
        V a[13]{},b[13]{},p[14]{};
        office::rotation(Z,world,b);
        M R(b);
        office::rotation(roll==0?Y:X,roll==0?yaw:roll,a);
        for(int i=0;i<3;i++)a[i]=R*a[i];
        a[3]=R*(X*gap);
        a[4]=a[3]+a[0]*3.25f;b[4]=-b[0]*3.25f;
        a[7]=b[7]={40,1,-1};
        p[0]={0,1,1};p[3]=X;p[4]={1,20,0};p[13]={0,1,1.4f};
        k->transverse(p,{a},{b},h,dt);
        force=R.local(a[11]);torque=R.local(a[12]-(p[3]-a[4]).cross(a[11]));
        check((a[11]+b[11]).len()<.002f &&
            (a[12]+b[12]+a[4].cross(a[11])+b[4].cross(b[11])).len()<.002f,
            "equal and opposite reactions about a common origin");
    }
};
void material(){
    check(near(DiaphragmStrip::second(6,65535),3),"intact section second moment");
    check(near(DiaphragmStrip::second(6,255),.75f),"one-sided half width");
    check(near(DiaphragmStrip::second(6,255),DiaphragmStrip::second(6,65280)),
          "translated section about its own centroid");
    check(DiaphragmStrip::second(6,0xF00F)>.75f,"separated outer ligaments retain leverage");
    Trial old(false),trial;
    for(float gap:{0.f,.01f,.078f,.18f,.06f,-.07f,.25f}){
        old.load(gap);trial.load(gap);
        check(near(old.force.x,trial.force.x) && near(old.h.work,trial.h.work) &&
              near(old.h.bond.damage,trial.h.bond.damage),"uniform opening retains traction and work");
    }
    for(bool roll:{false,true}){
        Trial reference(false),strip;
        reference.load(0,roll?0:.001f,0,roll?.001f:0);
        strip.load(0,roll?0:.001f,0,roll?.001f:0);
        check((reference.torque-strip.torque).len()<.001f,"intact rotational tangent is not double counted");
    }
    Trial plus,minus,rotated;
    plus.load(.05f,.12f);minus.load(.05f,-.12f);rotated.load(.05f,.12f,1.1f);
    check(plus.h.strip.ends[0].damage==0 && plus.h.strip.ends[1].damage>0,
          "one lip is compressed while the opposite one tears");
    check(near(plus.h.strip.ends[1].damage,minus.h.strip.ends[0].damage) &&
          near(plus.torque.y,-minus.torque.y),"mirroring swaps the ruptured end and moment");
    check((plus.force-rotated.force).len()<.003f && (plus.torque-rotated.torque).len()<.003f,
          "finite global rotation leaves material response unchanged");
    Trial single(false),pair;
    single.load(1,.16f);pair.load(1,.16f);
    std::printf("gap=1 yaw=.16 old_broken=%d pair_broken=%d advance=%.5f/%.5f resultant=%.4f\n",
        single.h.broken,pair.h.broken,pair.h.strip.ends[0].advance,pair.h.strip.ends[1].advance,pair.force.len());
    check(single.h.broken && !pair.h.broken && pair.h.strip.ends[1].advance==1 &&
          pair.force.len()>0,"an intact ligament still transfers load past mean failure");
    pair.load(0);
    check(pair.h.strip.ends[1].damage==1,"closing cannot heal the torn lip");
    pair.load(1.44f,.16f);
    check(pair.h.broken && pair.h.bond.advance==1,"complete tear releases the web");
}
void corners(int axis){
    auto k=std::make_unique<Kernel>();
    V layout[17]={{-20,0,0}};
    k->run(layout,17);
    auto &net=k->net;
    net.bond_law=net.lip_weld=true;
    V packet[1+30*256]{};
    for(int i:{0,axis}){
        k->mask[i]=1;
        auto p=packet+1+4*i;
        p[0]=X;p[1]=Y;p[2]=Z;
    }
    int e=net.edge(0,axis),low=axis==1?1:5;
    packet[1+4*axis+3]=Y*.2f;
    net.bonded[e]=true;net.opening[e]=net.opening_bias[e]=.5f;
    net.weld(packet,k->mask,k->patch);
    auto gap=[&](int i){return .2f+net.grid[axis][i].y-net.grid[0][i].y;};
    check(near(gap(low),0) && near(gap(6),.2f),"only the torn rim corner opens");
    net.bond_law=false;
    net.weld(packet,k->mask,k->patch);
    check(near(gap(low),.1f) && near(gap(6),.1f),"legacy corner projection unchanged");
}
void packet(bool rc){
    auto k=std::make_unique<Kernel>();
    V layout[17]={{-20,0,0}};
    k->run(layout,17);
    k->net.bond_law=k->net.lip_weld=k->cohesive=true;
    k->rc_bays=rc;
    k->graph_solver.flex=false;
    constexpr int start=1+256*13;
    V data[start+19]={{dt,0,-1}};
    for(int i:{0,1}){
        V *p=data+1+13*i;
        office::rotation(Y,i?0:.12f,p);
        p[3]=i?V{}:-X*.05f;
        p[4]=p[3]+p[0]*(i?3.25f:-3.25f);
        p[7].x=.025f;p[12]={1,40,0};
    }
    V *e=data+start;
    e[0]={0,1,1};e[2]={1,1,1};e[3]=-X;
    e[4]={40,40,65535};e[17]={0,1,0};e[18]={6.48f,0,5.23f};
    k->run(data,start+19);
    const auto &strip=k->beams[1].strip;
    check(near(strip.variance,5.23f*5.23f/12),"actual packet resolves transverse width");
    // The old seam displays the loss of elastic stiffness. RC displays the
    // torn fraction instead. A partial tear must distinguish these values.
    const auto &end=strip.ends[0];
    check(end.damage>end.advance && end.advance>0,"partial tear discriminates the two laws");
    check(k->net.bonded[1] && k->net.opening_bias[1]<0 &&
          near(k->net.opening[1]-k->net.opening_bias[1],rc?end.advance:end.damage) &&
          near(k->net.opening[1]+k->net.opening_bias[1],0),"actual negative normal preserves endpoint order");
    const auto saved=end;
    data[0]={dt,0,0};
    k->run(data,start);
    check(!k->net.bonded[1] && !k->net.opening[1] && !k->net.opening_bias[1] &&
          end.damage==saved.damage && end.advance==saved.advance,
          "retired strip clears presentation bias without healing material history");
}
}
int main(){
    material();corners(1);corners(4);
    for(bool rc:{false,true})packet(rc);
    std::printf("BOND_LAW checks=%d failures=%d\n",checks,errors);
    return errors!=0;
}
