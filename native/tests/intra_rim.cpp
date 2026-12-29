// g++ -std=c++20 -O3 native/tests/intra_rim.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
int checks=0,failures=0;
void check(bool ok,const char *what){
    ++checks;
    if(!ok){++failures;std::printf("FAIL %s\n",what);}
}
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
struct Test {
    Kernel kernel;
    MaterialNet &net=kernel.net;
    V packet[514]{};
    V *r=packet+1;
    V motion[1+256*13]{};
    V field[1+256*30]{};
    Test(){
        // One 2x2 carrier. All other patches have their own slots.
        V layout[17]={{-20,0,0}};
        layout[1]={0,1,1};layout[2].z=layout[5].y=1;
        kernel.run(layout,17);
        check(net.slot(4)==net.slot(5) && net.slot(4)==net.slot(0) &&
              net.slot(8)!=net.slot(9),"test uses the catalogue partitioner");
        packet[0].x=-56;
        for(int i=0;i<256;i++){
            r[2*i]={1,65535,65535};r[2*i+1]={65535,65535,0};
            V *p=field+1+4*i;
            p[0]=X;p[1]=Y;p[2]=Z;
        }
        net.intra_rim=true;
    }
    void commit(){kernel.run(packet,513);}
    void sever(int a,int b){
        packet[513]={float(a),float(b),0};
        kernel.run(packet,514);
    }
    float reaction(int a,int b){
        std::fill_n(kernel.mask,256,0);
        kernel.mask[net.slot(a)]=(1<<net.lane[a&15])|(1<<net.lane[b&15]);
        auto &l=kernel.patch[a],&h=kernel.patch[b];
        l={};h={};l.deflection=-Y*.01f;h.deflection=Y*.01f;
        kernel.advance(motion,1.f/90);
        check((l.drive+h.drive).len()==0 && (l.velocity+h.velocity).len()<1.e-6f,
              "paired traction preserves the mean");
        return l.drive.y;
    }
    void project(){
        std::fill_n(kernel.mask,256,0);
        for(int a:{4,5,8,9}){
            kernel.mask[net.slot(a)]|=1<<net.lane[a];
            kernel.patch[a]={};
        }
        field[1+4*net.slot(8)+3]=Y*.4f;
        field[1+4*net.slot(9)+3]=-Y*.4f;
        net.weld(field,kernel.mask,kernel.patch);
    }
    float corner(int a){
        int s=net.slot(a);
        return net.grid[s][11].y+field[1+4*s+3].y;
    }
};
bool near(float a,float b){return std::abs(a-b)<1.e-5f;}
void traction(){
    auto test=std::make_unique<Test>();
    auto &t=*test;
    t.net.intra_rim=false;
    t.r[2*4].z=0;
    t.commit();
    float control=t.reaction(4,5);
    check(near(control,7) && !t.net.intra_active,"disabled control ignores the interior cut");
    t.net.intra_rim=true;
    t.r[2*4]={.2f,65535,65535}; // a remote hole, intact shared edge
    t.commit();
    check(t.reaction(4,5)==control && !t.net.intra_active,"uncut stiffness is unchanged");
    t.r[2*4].z=4095;t.r[2*5].y=65520;
    t.commit();
    float partial=t.reaction(4,5);
    check(near(partial,.5f*control),"two twelve-bit lips share eight samples");
    check(t.reaction(20,21)==control,"same edge on the next floor stays intact");
    t.r[2*4].z=15;
    t.commit();
    float cut=t.reaction(4,5);
    check(cut==0 && t.reaction(0,4)==control,"disjoint opposing lips remove only the X spring");
    t.r[2*4].z=t.r[2*5].y=65535;
    t.r[1].y=15;t.r[9].x=5;
    t.commit();
    check(near(t.reaction(0,4),control*2.f/16) && t.reaction(4,5)==control,
          "Z continuity reads its own two masks");
    t.r[1].y=t.r[9].x=65535;
    t.sever(4,5);
    check(t.reaction(4,5)==0,"explicit cut opens otherwise intact lips");
    t.commit();
    check(!t.net.intra_active && t.reaction(4,5)==control,"new full snapshot clears stale entries");
    t.sever(8,9);
    check(!t.net.intra_active,"inter-carrier strip still belongs to the beam solver");
    t.r[2*5].x=-1;
    t.commit();
    check(t.reaction(4,5)==0 && t.reaction(1,5)==0,"absent slab has no interior web");
    std::printf("internal acceleration control=%.6f partial=%.6f severed=%.6f\n",
                control,partial,cut);
}
void corner(bool lips){
    auto test=std::make_unique<Test>();
    auto &t=*test;
    t.net.lip_weld=lips;
    t.net.bonded[t.net.edge(4,8)]=t.net.bonded[t.net.edge(5,9)]=true;
    t.commit();t.project();
    check(near(t.corner(8),0) && near(t.corner(9),0),"intact interior edge connects the fan");
    t.sever(4,5);t.project();
    check(near(t.corner(8),.2f) && near(t.corner(9),-.2f),
          "severed interior edge cannot stitch unrelated outer carriers together");
    check(near(t.corner(4),0),"one shared sample respects mirrored fan symmetry");
    t.net.bonded[t.net.edge(4,8)]=false;
    t.project();
    check(near(t.corner(4),t.corner(9)) && near(t.corner(8),.4f),
          "a surviving anchored lip takes precedence over an isolated patch");
    if(lips){
        t.net.opening[t.net.edge(5,9)]=.5f;
        t.project();
        check(near(t.corner(9)-t.corner(5),-.2f),"adjacent cohesive slip is retained");
    }
}
}
int main(){
    traction();corner(false);corner(true);
    std::printf("INTRA_RIM checks=%d failures=%d\n",checks,failures);
    return failures!=0;
}
