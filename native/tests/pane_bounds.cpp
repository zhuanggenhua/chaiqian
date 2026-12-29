#include "../kernel.hpp"
#include <cstdio>
#include <random>

// Construct a real occupied point on an inverse-mapped chord. Even when
// the plate flexes or a previous witness was rejected, it must survive.
int main(){
    std::mt19937 rng(9870);
    std::uniform_real_distribution<float> sample(-1,1);
    auto v=[&](){return V{sample(rng),sample(rng),sample(rng)};};
    int trials=0;
    for(int i=0;i<4096;i++){
        V p[40]={{-57,4,25},{1,0,0},{0,1,0},{0,0,1},{},
                 {1,0,0},{0,1,0},{0,0,1},{},{90,0,0},{},{-90,0,0},{}};
        p[10]=p[12]=v()*17.f;
        p[4]=v();p[8]=p[4]+v()*.35f;
        for(int j=13;j<38;j++)p[j]=v()*.54f;
        const V start=office::net_unwarp(p+13,p[4]+p[10]);
        const V end=office::net_unwarp(p+13,p[8]+p[10]);
        const V hit=start+(end-start)*(.5f+.5f*sample(rng));
        p[38]=hit-V{.01f,.01f,.01f};p[39]=hit+V{.01f,.01f,.01f};
        office::window_candidates(p,40);
        if(p->z!=57||p->x!=2||p[1].x!=1||p[2].x!=3)return 1;
        ++trials;
    }
    V fold[37]={{-57,1,25}};
    fold[10]={0,6,0};
    office::window_candidates(fold,37);
    if(fold->x!=-57)return 2;
    V rigid[14]={{-57,3,0},{1,0,0},{0,1,0},{0,0,1},{0,0,-1},
        {1,0,0},{0,1,0},{0,0,1},{0,0,1},{0,0,0},{0,3,0},{1,0,0},{-1,-1,0},{1,1,0}};
    office::window_candidates(rigid,14);
    if(rigid->x!=2||rigid[1].x!=0||rigid[2].x!=2)return 3;
    std::printf("pane witnesses=%d folded_fallback=1 grazing_edge=1\n",trials);
}
