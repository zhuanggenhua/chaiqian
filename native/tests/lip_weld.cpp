// g++ -std=c++20 -O3 native/tests/lip_weld.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <chrono>
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
constexpr int count=256,corner=6;
constexpr V pin{-6.5f,3.43f,-5.25f};
int failures=0,checks=0;
void check(bool ok,const char *what){
    ++checks;
    if(!ok){std::printf("FAIL %s\n",what);++failures;}
}
bool near(V a,V b){return (a-b).len()<.00003f;}
struct Field {
    Kernel k;
    MaterialNet &net=k.net;
    V rows[1+30*count]{};
    Field(){
        V layout[17]={{-20,0,0}};
        k.run(layout,17);
        net.lip_weld=true;
        for(int i=0;i<count;++i)pose(i);
    }
    V *pose(int i,V move={},float angle=0){
        k.mask[i]=1;
        V *p=rows+1+4*i;
        office::rotation(Y,angle,p);
        p[3]=move;
        return p;
    }
    void connect(int a,int b,float damage){
        int id=net.edge(a,b);
        net.bonded[id]=damage<1;
        net.opening[id]=damage;
    }
    void project(){net.weld(rows,k.mask,k.patch);}
    V at(int i,V p=pin){
        V *r=rows+1+4*i;
        return M(r)*(p+office::net_sample(net.grid[i],p))+r[3];
    }
};

void pair(){
    auto field=std::make_unique<Field>();
    auto &f=*field;
    V gap={.30f,.14f,-.07f};
    f.pose(1,gap);
    f.connect(0,1,0);
    f.project();
    check(near(f.at(1),f.at(0)),"elastic joint shares one point");
    f.connect(0,1,.5f);
    f.net.lip_weld=false;
    f.project();
    check(near(f.at(1),f.at(0)),"control welds both lips until fracture");
    f.net.lip_weld=true;
    f.project();
    check(near(f.at(1)-f.at(0),gap*.5f),"partly damaged tensile and tangential gap");
    check(near((f.at(0)+f.at(1))*.5f,pin+gap*.5f),"no centre shift");
    f.pose(1,{-gap.x,gap.y,gap.z});
    f.project();
    check(near(f.at(1)-f.at(0),V{0,gap.y,gap.z}*.5f),"compression closes without cancelling shear");
    V origin{2,6,7};
    M rot(f.pose(0,origin,1.2f));
    f.pose(1,origin+rot*gap,1.2f);
    f.project();
    check(near(f.at(1)-f.at(0),rot*gap*.5f),"common finite rotation and translation");
    f.connect(0,1,1);
    f.project();
    check(near(f.at(1)-f.at(0),rot*gap),"fully torn edge unconstrained");
    f.pose(0);
    f.pose(1,{},.06f);
    V mid=pin-Z*2.625f;
    auto p=f.rows+1+4;
    p[3]=mid-M(p)*mid;
    f.connect(0,1,.55f);
    f.project();
    V back=pin-Z*5.25f;
    check(near(f.at(1)-f.at(0),(M(p)*pin+p[3]-pin)*.55f),"rotated opening at one endpoint");
    V normal=(X+p[0]).unit();
    check(std::abs((f.at(1,back)-f.at(0,back)).dot(normal))<.00003f,"other endpoint remains in compression");
}

void fan(){
    auto field=std::make_unique<Field>();
    auto &f=*field;
    V slide=Y*.21f;
    f.pose(1,slide);f.pose(5,slide);
    f.connect(0,1,.4f);f.connect(4,5,.8f);
    f.connect(0,4,0);f.connect(1,5,0);
    f.project();
    check(near(f.at(0),f.at(4))&&near(f.at(1),f.at(5)),"two intact sides of cycle");
    check(near(f.at(1)-f.at(0),slide*(2.f/(1/.4f+1/.8f))),"cycle compatibility distributed by damage");
    check(near((f.at(1)+f.at(0)+f.at(4)+f.at(5))*.25f,pin+slide*.5f),"cycle preserves mean");
    f.connect(4,5,0);
    f.project();
    check(near(f.at(1),f.at(0)),"intact alternate path pins crack tip");
    f.connect(4,5,1);
    f.project();
    check(near(f.at(5)-f.at(4),slide*.4f),"tree after alternate path breaks");
    f.connect(0,4,1);f.connect(1,5,1);
    f.project();
    check(near(f.at(5)-f.at(4),slide),"separate components cannot reweld");
    f.pose(4,Z*.22f);
    f.connect(0,4,.5f);
    f.project();
    check(near(f.at(4)-f.at(0),Z*.11f),"Z edge gets its own normal");
}

void packet(bool rc){
    auto field=std::make_unique<Field>();
    auto &f=*field;
    f.k.cohesive=true;
    f.k.rc_bays=rc;
    f.k.graph_solver.flex=false;
    constexpr int start=1+13*count;
    V rows[start+19]={{1.f/90,0,-1}};
    for(int i:{0,1}){
        V *p=rows+1+i*13;
        p[0]=X;p[1]=Y;p[2]=Z;
        p[3]=X*(i*.14f);p[4]=pin+p[3];
        p[7].x=.1f;p[12]={1,10,0};
    }
    V *e=rows+start;
    e[0]={0,1,1};e[1]=pin;e[2]={1,1,1};e[3]=-X;
    e[4]={10,10,65535};e[17]={0,1,0};e[18]={6.5f,0,5.25f};
    f.k.run(rows,start+19);
    const auto saved=f.k.beams[1].bond;
    const float opening=rc?saved.advance:saved.damage;
    check(f.net.bonded[1]&&saved.damage>saved.advance&&saved.advance>0&&f.net.opening[1]==opening,
          "kernel publishes current material opening by actual edge id");
    f.pose(1,X*.14f);
    f.project();
    check(near(f.at(1)-f.at(0),X*(.14f*opening)),"staged geometry consumes material packet");
    rows[0]={1.f/90,0,0};
    f.k.run(rows,start);
    check(!f.net.bonded[1] && !f.net.opening[1] && f.k.beams[1].bond.damage==saved.damage &&
          f.k.beams[1].bond.advance==saved.advance,
          "inactive edge cleared without erasing material history");
}
// Drive both seam directions through the game's 19-vector packet. Keep the
// old web below its shear limit so only the RC model should lose topology.
void settlement(int other,bool rc,bool spatial){
    auto field=std::make_unique<Field>();
    auto &f=*field;
    f.k.rc_bays=rc;f.k.cohesive=true;f.k.spatial.enabled=spatial;f.k.implicit_support=true;
    f.k.graph_solver.flex=false;
    const int id=f.net.edge(0,other);
    const float pitch=other==1?6.5f:5.25f;
    const V across=other==1?X:Z;
    const V centre=pin-(other==1?Z*2.625f:X*3.25f);
    constexpr int start=1+13*count;
    constexpr float mass=RcSpan::bay_tonnes;
    for(float d:{.406f,1.11f,1.14f,.08f}){
        V rows[start+19]={{1.f/90,0,-1}};
        const V fall=-Y*(d*pitch/RcSpan::span);
        for(int i:{0,other}){
            V *p=rows+1+i*13;
            p[0]=X;p[1]=Y;p[2]=Z;
            p[3]=i?fall:V{};
            p[4]=centre+p[3]+across*(i?.5f*pitch:-.5f*pitch);
            p[7].x=1/mass;p[12]={1,mass,0};
            p[8]=X*.002f;p[9]=Y*.002f;p[10]=Z*.002f;
        }
        V *e=rows+start;
        e[0]={0,float(other),float(id)};e[1]=centre;e[2]={1,1,1};e[3]=-across;
        e[4]={mass,mass,65535};e[17]={0,float(other),1.4f};e[18]={6.48f,0,5.23f};
        f.k.run(rows,start+19);
        const auto &beam=f.k.beams[id];
        const bool separated=rc&&(d==1.14f||d==.08f);
        const float lost=separated?1.f:rc&&d==1.11f?.5f:0.f;
        check(e[16].z==lost && beam.span_law.remaining()==1-lost,
              "steel loss reaches the handoff packet and survives unloading");
        check(beam.bond.advance<1 && beam.broken==separated && bool(e[2].y)==separated &&
              f.net.bonded[id]!=separated,"solver, material graph and gameplay agree on seam ownership");
        check(f.k.spatial.joints.size()==size_t(spatial&&!separated),
              "XPBD removes the edge on the same tick as the handoff");
        const V lhs=rows[1+11],rhs=rows[1+13*other+11];
        check(near(lhs,-rhs) && (separated?(near(lhs,V{}) && near(rhs,V{})):lhs.len()>0),
              "severed seam no longer transmits a wrench between the two bays");
        f.pose(0);f.pose(other,fall);
        f.project();
        const float fraction=separated?1.f:rc?beam.bond.advance:beam.bond.damage;
        check(near(f.at(other)-f.at(0),fall*fraction),"rupture removes the shared render edge permanently");
    }
}
void benchmark(){
    auto field=std::make_unique<Field>();
    auto &f=*field;
    for(int i=0;i<count;i++)f.pose(i,Y*(.01f*(i&15)));
    for(int percent:{0,10,100}){
        for(int i=0;i<512;++i){
            f.net.bonded[i]=true;
            f.net.opening[i]=i*79%100<percent?.65f:0.f;
        }
        for(bool enabled:{false,true}){
            f.net.lip_weld=enabled;
            auto start=std::chrono::steady_clock::now();
            float checksum=0;
            for(int i=0;i<2000;++i){
                f.project();
                checksum+=f.net.grid[i%256][corner].y;
            }
            std::printf("256 cells, %d%% softened, enabled=%d us/step=%.2f checksum=%.5f\n",
                percent,enabled,std::chrono::duration<double,std::micro>(
                std::chrono::steady_clock::now()-start).count()/2000,checksum);
        }
    }
}
}
int main(int argc,char **argv){
    pair();fan();
    for(bool rc:{false,true}){
        packet(rc);
        for(bool spatial:{false,true})for(int axis:{1,4})settlement(axis,rc,spatial);
    }
    if(argc>1 && !std::strcmp(argv[1],"--bench"))benchmark();
    std::printf("LIP_WELD checks=%d failures=%d\n",checks,failures);
    return failures!=0;
}
