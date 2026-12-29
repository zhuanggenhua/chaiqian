// One unsupported seat next to a donor with limited spare capacity.
// Test actual graph output, including the detached component bits.
#include "../kernel.hpp"
#include <cstdio>
#include <memory>
namespace {
constexpr int end=1+4*16;
int failures=0;
void test(int a,int b,bool route,bool local){
    auto k=std::make_unique<Kernel>();
    k->local_release=local;
    k->route_load=route;
    V layout[17]={{-20,0,0}};
    k->run(layout,17);
    auto run=[&](bool present,float reaction){
        V p[end+16]={{-21,1,10}};
        for(int i=0;i<16;i++)p[end+i].x=-1;
        if(present){
            p[1+4*a]={10,0,0};
            p[end+a].x=.02f;
            auto &row=p[end+min(a,b)];
            if(std::abs(a-b)==1)row.y=.4f;
            else row.z=.4f;
        }
        p[1+4*b]={10,reaction,0};
        p[end+b].x=.27f;
        k->run(p,end+16);
        bool detach_a=p[4+4*a].z==0,detach_b=p[4+4*b].z==0;
        unsigned bits=0;
        for(int i=0;i<16;i++)bits|=unsigned(p[end+i].x);
        bool expect=(!local&&present)||reaction>0;
        unsigned expect_bits=(present?1u<<a:0u)|(expect?1u<<b:0u);
        if(detach_a!=present || detach_b!=expect || bits!=expect_bits)++failures;
        return int(detach_b);
    };
    int donor=run(true,0),after=run(false,0),hit=run(false,20);
    std::printf("pair=%d/%d route=%d local=%d donor released initial=%d after_handoff=%d later_reaction=%d\n",
        a,b,int(route),int(local),donor,after,hit);
}
}
int main(){
    for(bool route:{false,true})for(bool local:{false,true}){
        test(0,1,route,local);
        test(1,0,route,local);
        test(0,4,route,local);
        test(4,0,route,local);
    }
    std::printf("failures=%d\n",failures);
    return failures;
}
