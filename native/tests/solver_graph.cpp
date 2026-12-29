#include "../solver/graph.hpp"
#include <cstdio>
#include <stdexcept>
using namespace office_solver;
struct Cell {float x,y,z;};
int main(){
    int checks=0;
    auto require=[&](bool ok){if(!ok)throw std::runtime_error("solver regression "+std::to_string(checks));++checks;};
    for(auto mode:{blast,xpbd}){
        Frame f;
        f.nodes[0]={-1,3.6f,0,1};f.nodes[1]={1,3.6f,0,1};f.count=3;
        f.connect(0,2,1);f.connect(1,2,1);f.connect(0,1,.4f);
        Result both;
        require(compute(f,mode,both));
        require(std::abs(both.force[0]-both.force[1])<.002f);
        require(std::abs(std::abs(both.force[0])-1)<.04f);
        f.bonds[1]=f.bonds[2];f.edges=2;
        Result one;
        require(compute(f,mode,one));
        require(std::abs(one.force[0])>1.8f);
        Graph g;g.mode=mode;g.ready=true;
        Cell level[16]{};level[0].y=.4f;
        float tributary[16]={1,1};double d[16]{};
        g.load[0]=std::abs(one.force[0]);
        g.reactions(0,3,level,tributary,d);
        require(std::abs(d[0])+std::abs(d[1])<.00001);
        g.intact[1]=true;g.reactions(0,3,level,tributary,d);
        require(d[0]>.99 && std::abs(d[0]+d[1])<1.e-5);
        float transient[16]={0,1};
        tributary[1]=2;
        d[0]=d[1]=0;
        g.reactions(0,3,level,tributary,d,transient);
        require(d[0]>.99 && std::abs(tributary[1]+d[1]-1)<1.e-5);
        std::printf("mode=%d both=%.5f after_cut=%.5f iterations=%d\n",mode,both.force[0],one.force[0],one.iterations);
    }
    require(pull(0,1,1,.01f)==0);
    require(std::abs(pull(.3f,2,80,.01f)-24.f/1.016f)<.001f);
    std::printf("solver checks=%d\n",checks);
}
