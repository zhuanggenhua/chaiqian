// Build outside the project with g++ -std=c++20 -O3.
// Compare the live -26 packet with an independent connected-components
// oracle. Cell ids are in material space, returned flags in carrier space.
#include "../kernel.hpp"
#include <cstdio>
#include <memory>
#include <random>

namespace {
int errors=0, checks=0;
void check(bool ok,const char *label,int a=-1,int b=-1){
    ++checks;
    if(!ok && ++errors<12)std::printf("FAIL %s a=%d b=%d\n",label,a,b);
}
struct Packet {
    Kernel &k;
    int height, width, begin, rim, size;
    V p[1+16*(16*4+48)+1]{};
    Packet(Kernel &kernel,int h):k(kernel),height(h),width(k.net.width),
        begin(1+h*width*4),rim(begin+16*h),size(rim+32*h){
        p[0]={-26,float(h),10};
        for(int i=0;i<h*16;i++)p[begin+i].x=-1;
        p[size]={11,12,13};
    }
    V *row(int id){ return p+1+4*k.net.slot(id); }
    V &cell(int id){ return p[begin+id]; }
    void add(int id,float area=1){
        row(id)->x+=10;
        cell(id)={area,1,0};
        p[rim+2*id]={65535,65535,65535};
        p[rim+2*id+1]={65535,0,0};
    }
    // Two opposing rim masks must physically overlap.
    void link(int a,int b,unsigned left=65535,unsigned right=65535,float capacity=.29f){
        if(a>b)std::swap(a,b);
        check(a/16==b/16 && (b-a==4 || (b-a==1&&a%4!=3)),"invalid fixture link",a,b);
        if(b-a==1){
            p[rim+2*a].y=float(left);
            p[rim+2*b].x=float(right);
            p[rim+2*a+1].y=capacity;
        }else{
            p[rim+2*a+1].x=float(left);
            p[rim+2*b].z=float(right);
            p[rim+2*a+1].z=capacity;
        }
    }
    void solve(){
        k.run(p,size);
        check(p[0].z==width,"opcode not accepted");
        check(p[size].x==11 && p[size].y==12 && p[size].z==13,"past packet");
    }
    bool moving(int id){return row(id)[1].y==1;}
    int start(int id){return int(row(id&15)[3].z);}
};
void layout(Kernel &k,bool compact){
    V shape[17]={{-20,0,0}};
    if(compact)for(int i=1;i<=16;i++)shape[i]={0,1,1};
    k.run(shape,17);
    check(k.net.width==(compact?4:16),"unexpected layout");
    k.local_release=k.route_load=true;
}
void folded_path(Kernel &k,int a,int b){
    // The lowest detached storey has no horizontal path at its own
    // elevation. It can hang from the roof across the storey above.
    for(int mode=0;mode<5;mode++){
        Packet f(k,6);
        for(int l=0;l<6;l++){
            if(l!=2)f.add(a+16*l,l==3?0:1);
            f.add(b+16*l);
        }
        f.link(a+80,b+80,0xff00,mode==1?0xff:0xff00,mode==2?0.f:.29f);
        if(mode==3)f.cell(a+80).y=0;
        if(mode==4)f.cell(a+64).x=0;
        f.solve();
        bool separated=mode>=1 && mode<=3;
        for(int l=0;l<6;l++){
            bool drop=(l>=3&&separated)||(mode==4&&l==3);
            check(f.moving(a+16*l)==drop,"reverse path",mode,l);
            check(!f.moving(b+16*l),"stable neighbour",mode,l);
            if(l>=3)check(f.row(a+16*l)[3].y<0,"suspended gravity",mode,l);
        }
        check(f.start(a)==(mode?3:6)&&f.start(b)==6,"handoff floor",mode);
        check(f.row(a)[3].y==20 && f.row(b)[3].y==60,"no gravity across void",mode);
        check((f.p[0].y<0)==bool(mode),"reservation sign",mode);
    }
    // A yielding seat with no support on this storey should detach,
    // while an uncut horizontal path one level above still carries the roof.
    Packet f(k,5);
    for(int l=0;l<5;l++){
        f.add(a+16*l,l==2?.01f:1.f);
        f.add(b+16*l);
    }
    f.link(a+48,b+48);
    f.solve();
    for(int l=0;l<5;l++)check(f.moving(a+16*l)==(l==2),"yielding row only",a,l);
    check(f.start(a)==2,"earliest yield",a);
    // Two separate moving runs with an attached one between them.
    Packet g(k,9);
    for(int l=0;l<9;l++){
        if(l!=1&&l!=3&&l!=6)g.add(a+16*l,(l==2||l==4||l==7)?0.f:1.f);
        g.add(b+16*l);
    }
    g.link(a+80,b+80);
    g.solve();
    for(int l=0;l<9;l++)check(g.moving(a+16*l)==(l==2||l>=7),"disjoint rows",a,l);
    check(g.start(a)==2,"earliest disconnected row",a);
}
void last_bar(Kernel &k,int a,int b){
    for(bool lower:{false,true})for(bool tied:{false,true}){
        Packet f(k,5);
        for(int l=0;l<5;l++){
            if(lower||l!=1)f.add(a+16*l,l==2?0:1);
            f.add(b+16*l);
        }
        if(tied){
            f.row(a+64)[1].x=float(1u<<k.net.owner[b]);
            f.row(b+64)[1].x=float(1u<<k.net.owner[a]);
        }
        f.solve();
        for(int l=2;l<5;l++){
            check(f.moving(a+16*l)!=tied,"last steel path",a,l);
            if(tied)check(f.row(a+16*l)[3].y<0,"dynamic bar load",a,l);
        }
        check(f.row(b)[3].y==50,"bar gives no static credit",a,b);
        check(f.row(a)[3].y==(lower?20.f:10.f),"bar crossing void",a,b);
    }
}
void severed_post(Kernel &k,int a,int b){
    // The lower slab still exists, but its upper post has no remaining
    // contact. With the tie two storeys above, removing that lower slab
    // should have no effect on the weight or ownership of this overhang.
    for(bool lower:{false,true}){
        Packet f(k,6);
        for(int l=0;l<6;l++){
            if(lower||l!=2)f.add(a+16*l,l==3?0:1);
            f.add(b+16*l);
        }
        f.link(a+80,b+80);
        f.solve();
        for(int l=3;l<6;l++){
            check(!f.moving(a+16*l),"intact overhead path",a,l);
            check(f.row(a+16*l)[3].y<0,"overhead dynamic gravity",a,l);
        }
        check(f.row(a)[3].y==(lower?30.f:20.f),"load through severed post",a);
    }
    // A direct transverse path can support the same broken post at its
    // own level. It must receive the actual static load, exactly once.
    Packet direct(k,6);
    for(int l=0;l<6;l++){
        direct.add(a+16*l,l==3?0:1);
        direct.add(b+16*l);
    }
    direct.link(a+48,b+48);
    direct.link(a+80,b+80);
    direct.solve();
    check(direct.row(a+48)[3].y==0&&direct.row(b+48)[3].y==60,"direct transfer",a);
    check(direct.row(a)[3].y==30&&direct.row(b)[3].y==90,"direct load balance",a);
    // An isolated stack with a failed base cannot be held up by its
    // own intact upper posts. Do not bridge an air gap in the roof tie.
    Packet free(k,4);
    for(int l=0;l<4;l++){
        free.add(a+16*l,l==0?0:1);
        free.add(b+16*l);
    }
    free.link(a+48,b+48,0x7f,0xff00);
    free.solve();
    for(int l=0;l<4;l++)check(free.moving(a+16*l)&&!free.moving(b+16*l),"unanchored stack",a,l);
}
void free_preload(Kernel &k) {
    // The only surviving base column on the left fails in equilibrium.
    // The intact floors above it cannot carry their old ground reaction.
    Packet f(k,5);
    f.p[0].x=-53;
    for(int i=0;i<5;++i){
        f.add(i*16,i?1.f:.015f);
        f.add(i*16+15);
    }
    f.solve();
    check(f.moving(0)&&f.row(0)[3].y>=0,"failed post still goes through contact");
    for(int i=1;i<5;++i){
        check(f.moving(16*i)&&f.row(16*i)[3].y<0,"detached preload cancelled",i);
        check(!f.moving(16*i+15)&&f.row(16*i+15)[3].y>0,"rooted preload retained",i);
    }
}
void full_height(Kernel &k,bool detached){
    Packet f(k,16);
    for(int i=0;i<256;i++){
        f.add(i,detached&&i<16?0.f:1.f);
        if(i%4)f.link(i-1,i);
        if((i&15)>=4)f.link(i-4,i);
    }
    f.solve();
    for(int i=0;i<256;i++)check(f.moving(i)==detached,"all floors",i,int(detached));
    for(int i=0;i<16;i++)check(f.start(i)==(detached?0:16),"full span",i);
    check((f.p[0].y<0)==detached,"all floors reserve");
}
// Independent union-find on raw material ids. No production traversal,
// adjacency masks or SupportIslands helpers used to compute expectations.
struct Components {
    int parent[257];
    Components(){for(int i=0;i<=256;i++)parent[i]=i;}
    int root(int a){while(parent[a]!=a)a=parent[a];return a;}
    void join(int a,int b){parent[root(a)]=root(b);}
};
void random_topology(Kernel &k,int repeat){
    std::mt19937 rng(12631);
    for(int turn=0;turn<repeat;turn++){
        // Heights up to eight keep intact isolated columns below their
        // slenderness limit. This test isolates topology from yielding.
        int h=1+int(rng()%8);
        Packet f(k,h);
        Components graph;
        bool live[256]{};
        for(int i=0;i<16*h;i++){
            const int slot=k.net.slot(i);
            int start=k.net.cell(slot,0);
            if((start==i?rng()%4==0:!live[start]))continue;
            live[i]=true;
            graph.join(i,start);
            bool post=i<16||live[i-16];
            f.add(i,post?1.f:0.f);
            if(post)graph.join(i,i<16?256:i-16);
            for(int d:{1,4}){
                if((d==1?i%4==0:(i&15)<4)||!live[i-d])continue;
                unsigned a=1u<<(rng()%2),b=1u<<(rng()%2);
                f.link(i-d,i,a,b);
                if(a&b)graph.join(i-d,i);
            }
        }
        f.solve();
        int first[16];
        std::fill_n(first,16,h);
        for(int i=0;i<16*h;i++){
            bool free=live[i]&&graph.root(i)!=graph.root(256);
            if(free)first[i%16]=min(first[i%16],i/16);
            check(f.moving(i)==free,"material graph mismatch",turn,i);
        }
        for(int i=0;i<16;i++)check(f.start(i)==first[i],"start mismatch",turn,i);
    }
}
}
int main(){
    auto k=std::make_unique<Kernel>();
    layout(*k,false);
    free_preload(*k);
    for(int flip:{0,3,12,15}){
        last_bar(*k,flip,1^flip);
        folded_path(*k,flip,1^flip);
        folded_path(*k,flip,4^flip);
        severed_post(*k,flip,1^flip);
        severed_post(*k,flip,4^flip);
    }
    full_height(*k,false);
    full_height(*k,true);
    random_topology(*k,500);
    auto grouped=std::make_unique<Kernel>();
    layout(*grouped,true);
    full_height(*grouped,false);
    full_height(*grouped,true);
    random_topology(*grouped,500);
    std::printf("support_islands layouts=2 random=1000 checks=%d failures=%d\n",checks,errors);
    return errors!=0;
}
