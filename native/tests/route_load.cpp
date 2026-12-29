// Run with g++ -std=c++20 -O3. Two occupied cells per level, directly
// exercising the same material graph used by the office support packet.
#include "../kernel.hpp"
#include <cstdio>
#include <memory>
namespace {
int failed=0;
constexpr int start=1+4*32;
void scenario(const char *name,float capacity,float web,int src,int dst,
              float expect_src,float expect_dst,float hanging){
    for(bool route:{false,true}){
        auto kernel=std::make_unique<Kernel>();
        kernel->route_load=route;
        V layout[17]={{-20,0,0}};
        kernel->run(layout,17);
        V data[start+32]={{-21,2,10}};
        for(int i=0;i<32;i++)data[start+i].x=-1;
        for(int slot:{src,dst,src+16,dst+16}){
            data[1+4*slot]={10,0,0};
            data[start+slot].x=slot==src+16?capacity:1.f;
            if(slot==src+16 && capacity<0)data[1+4*slot]={};
        }
        auto &edge=data[start+16+min(src,dst)];
        if(std::abs(src-dst)==1)edge.y=web;
        else edge.z=web;
        kernel->run(data,start+32);
        auto weight=[&](int i){return data[4+4*i].y;};
        float total=weight(src)+weight(dst)+hanging;
        std::printf("%s route=%d upper=(%g,%g) lower=(%g,%g) total=%g\n",name,
            int(route),weight(src+16),weight(dst+16),weight(src),weight(dst),total);
        if(std::abs(total-40)>.0001 || std::abs(weight(src+16)+weight(dst+16)+hanging-20)>.0001)
            ++failed;
        if(route && (std::abs(weight(src)-expect_src)>.0001 || std::abs(weight(dst)-expect_dst)>.0001))
            ++failed;
        if(!route && (weight(src)!=20-hanging || weight(dst)!=20))++failed;
    }
}
// A still occupied overloaded interface carries its existing tributary
// in this pass. An intervening absent storey, unlike an impending cut,
// may not send a suspended roof's load down to a nonadjacent pier.
void transfer(){
    auto k=std::make_unique<Kernel>();
    k->route_load=true;
    V layout[17]={{-20,0,0}};
    k->run(layout,17);
    constexpr int top=1+4*48;
    for(bool handed_off:{false,true}){
        V data[top+48]={{-21,3,10}};
        for(int i=0;i<48;i++)data[top+i].x=-1;
        for(int slot:{0,16,32}){
            if(handed_off && slot==16)continue;
            data[1+4*slot]={10,0,0};
            data[top+slot].x=slot==16?.01f:1.f;
        }
        k->run(data,top+48);
        float base=data[4].y,roof=data[4+4*32].y;
        std::printf("three levels handed_off=%d base=%g roof=%g\n",int(handed_off),base,roof);
        if(base!=(handed_off?10:30) || roof!=10)++failed;
    }
}
}
int main(){
    scenario("complete",1,.4f,0,1,20,20,0);
    scenario("weak",.1075f,.4f,0,1,15,25,0);
    scenario("missing",0,.4f,0,1,10,30,0);
    scenario("reverse",0,.4f,1,0,10,30,0);
    scenario("perpendicular",0,.4f,0,4,10,30,0);
    scenario("severed-before-handoff",0,0,0,1,20,20,0);
    scenario("insufficient-before-handoff",0,.01f,0,1,20,20,0);
    scenario("handed-off",-1,0,0,1,10,20,10);
    transfer();
    std::printf("failures=%d\n",failed);
    return failed;
}
