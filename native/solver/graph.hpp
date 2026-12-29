#pragma once
#include <bit>
#include <array>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <algorithm>

namespace office_solver {
enum Mode { original,blast,xpbd };
inline Mode selected(){
#ifdef CQ_EXTERNAL_SOLVERS
    // The optional SDK translation units are built for AVX + FMA.
    // Keep the stock path callable on older Windows CPUs.
#if defined(__GNUC__) && defined(__x86_64__)
    if(!__builtin_cpu_supports("avx") || !__builtin_cpu_supports("fma"))return original;
#endif
    const char* s=std::getenv("CQ_GRAPH");
    if(!s || !*s || !std::strcmp(s,"blast"))return blast;
    if(s && !std::strcmp(s,"xpbd"))return xpbd;
#endif
    return original;
}
struct Node {float x,y,z,mass;};
struct Bond {int a,b;float section;};
struct Frame {
    Node nodes[257]{};
    Bond bonds[768]{};
    int count=0,edges=0;
    void connect(int a,int b,float s){if(s>0)bonds[edges++]={a,b,s};}
};
struct Result {
    float force[768]{};
    int iterations=0;
};
#ifdef CQ_EXTERNAL_SOLVERS
bool compute(const Frame&,Mode,Result&);
float pull(float distance,float inverse,float stiffness,float dt);
#else
inline bool compute(const Frame&,Mode,Result&){return false;}
inline float pull(float,float,float,float){return 0;}
#endif
struct Graph {
    Mode mode=selected();
    bool flex=[]{
#ifdef CQ_EXTERNAL_SOLVERS
        auto s=std::getenv("CQ_FLEX");
        return s && *s=='1' && selected()!=original;
#else
        return false;
#endif
    }();
    unsigned constraints=0;
    int solved=0,failed=0,redirected=0,iterations=0;
    float peak=0;
    float load[256]{};
    bool intact[512]{};
    Frame previous{};
    bool ready=false;
    template<class Point,class Net>
    void build(Point* packet,const Net& net,int h,const Point *cells){
        if(!mode)return;
        Frame frame;
        int ground=frame.count=h*16;
        for(int i=0;i<ground;i++){
            if(cells[i].x<0)continue;
            int q=net.owner[i%16], row=i/16*net.width+q, active=0;
            for(int j=0;j<16;j++)if(net.owner[j]==q && cells[i/16*16+j].x>=0)++active;
            auto m=packet[1+4*row];
            auto c=net.piers[i];
            // m.y is a transient reaction expressed as equivalent weight,
            // not additional material or inertia.
            frame.nodes[i]={c.x,3.6f*(1+i/16),c.z,std::max(.001f,m.x/active)};
            if(i<16||cells[i-16].x>=0)frame.connect(i,i<16?ground:i-16,cells[i].x);
            for(int d:{1,4}){
                if(d==1?i%4==3:i%16>=12)continue;
                if(cells[i+d].x<0)continue;
                const int e=net.edge(i,i+d);
                if(net.have_beam_frame && net.owner[i%16]!=net.owner[(i+d)%16] && !net.bonded[e])continue;
                frame.connect(i,i+d,d==1?cells[i].y:cells[i].z);
            }
        }
        frame.count++;
        if(ready && !std::memcmp(&frame,&previous,sizeof(frame)))return;
        previous=frame;ready=false;
        std::fill_n(intact,512,false);
        for(int k=0;k<frame.edges;k++){
            const auto b=frame.bonds[k];
            if(b.b!=ground && b.a<b.b)intact[net.edge(b.a,b.b)]=true;
        }
        if(!frame.edges)return;
        Result r;
        if(!compute(frame,mode,r)){++failed;return;}
        ++solved;iterations+=r.iterations;
        std::fill_n(load,256,0.f);
        for(int k=0;k<frame.edges;++k){
            auto b=frame.bonds[k];
            if(b.b==ground || b.a-b.b==16)load[b.a]=std::abs(r.force[k]);
        }
        ready=true;
    }
    // Redistribute only the current component's total carried load.
    // Preserve the capacity cut, the mass of disconnected islands and
    // the existing overload credit. No force across a missing seat.
    template<class Point>
    void reactions(int l,unsigned seats,const Point *level,float *above,double *delta,const float *transient=nullptr){
        if(!mode||!ready)return;
        while(seats){
            unsigned part=seats&-seats,run=part;
            while(run){
                int i=std::countr_zero(run);run&=run-1;
                for(int d:{-4,-1,1,4}){
                    int j=i+d;
                    if(j<0||j>=16||(std::abs(d)==1&&i/4!=j/4)||!(seats>>j&1)||(part>>j&1))continue;
                    auto edge=level[std::min(i,j)];
                    if((std::abs(d)==1?edge.y:edge.z)<=0 ||
                       !intact[2*(l*16+std::min(i,j))+(std::abs(d)==1)])continue;
                    part|=1u<<j;run|=1u<<j;
                }
            }
            seats&=~part;
            double total=0,sum=0;
            for(unsigned m=part;m;m&=m-1){
                int i=std::countr_zero(m);
                double carried=above[i]+delta[i];
                if(transient)carried-=std::min(carried,double(transient[i]));
                total+=carried;sum+=load[16*l+i];
            }
            if(sum<.0001 || total<=0)continue;
            for(unsigned m=part;m;m&=m-1){
                int i=std::countr_zero(m);
                double d=total*load[16*l+i]/sum-above[i];
                if(transient)d+=std::min(above[i]+delta[i],double(transient[i]));
                const float change=std::abs(float(d-delta[i]));
                if(change>.001f)++redirected;
                peak=std::max(peak,change);delta[i]=d;
            }
        }
    }
};
}
