// Build outside the project with g++ -std=c++20 -O3.
#include "../kernel.hpp"
#include "../load_share.hpp"
#include <chrono>
#include <cstdio>
#include <random>

namespace {
int errors;
bool near(double x,double y){ return std::abs(x-y)<1.e-6; }
void mirror(bool reflect,float seat,bool islands) {
    // Three occupied seats per floor. The upper centre column has yielded.
    // The receiver at the weak lower corner cannot carry a full second
    // tributary. Relabelling all of the cells must not change its outcome.
    MaterialNet net;
    V layout[17]{};
    net.build(layout,false);
    constexpr int start=1+4*32;
    V data[start+32]={{-21,2,10}};
    for(int i=0;i<32;i++)data[start+i].x=-1;
    auto col=[=](int i){return reflect?3-i:i;};
    for(int i=0;i<3;i++){
        int j=col(i);
        data[1+4*j].x=data[1+4*(16+j)].x=10;
        data[start+j].x=i==0?.2675f:1.f;
        data[start+j+16].x=i==1?seat:1.f;
        if(i<2)data[start+16+min(j,col(i+1))].y=.4f;
    }
    gravity_net(data,net,true,true,islands);
    auto lower=[&](int i){return data+1+4*col(i);};
    float left=lower(0)[3].y,centre=lower(1)[3].y,right=lower(2)[3].y;
    int released=lower(0)[3].z==0;
    std::printf("islands=%d mirror=%d seat=%.4f lower_kg=%.4f,%.4f,%.4f weak_demand=%.5f released=%d\n",
        int(islands),int(reflect),seat,left,centre,right,lower(0)[0].y,released);
    if(!near(left,right)||!near(left+centre+right,60)||!near(left,25-5*seat/.215f)||released)++errors;
}
// Either a bridge between fixed carriers has already reassigned its dead
// load, or the frame advances a suspended upper seat under its own gravity.
// A rounding residual from the former must never activate the latter.
void bridge(bool suspended,float mass){
    MaterialNet net;
    V layout[17]{};
    net.build(layout,false);
    constexpr int start=1+4*32;
    V data[start+32]={{-21,2,10}};
    for(int i=0;i<32;i++)data[start+i].x=-1;
    V frame[1+32*13]={{1.f/90,0,0}};
    float total=0;
    for(int i:{0,1,16,17}){
        if(i==0&&suspended)continue;
        float m=i==16?mass:10.f;
        data[1+4*i].x=m;
        data[start+i].x=i==16?0.f:1.f;
        V *p=frame+1+13*i;
        p[0]={1,0,0};p[1]={0,1,0};p[2]={0,0,1};
        p[4]=p[8]={0,3.6f*(1+i/16),0};
        p[7]={m,data[start+i].x,-1};
        total+=m;
    }
    data[start+16].y=.4f;
    gravity_net(data,net,true,true,true);
    for(int i=0;i<32;i++){
        V *p=frame+1+13*i;
        p[11]={0,data[4+4*i].x,4*10*9.81f};
        p[12].z=data[4+4*i].y*9.81f;
    }
    bearings(frame,32,16,true);
    float preload=data[4].y+data[8].y;
    float gravity=0;
    for(int i=0;i<32;i++)gravity-=frame[12+13*i].y/9.81f;
    std::printf("suspended=%d total_kg=%.5f static=%.5f dynamic=%.5f residual=%.9g\n",
        int(suspended),total,preload,gravity,data[4+4*16].y);
    if(std::abs(preload+gravity-total)>1.e-5||std::abs(gravity-(suspended?mass:0.f))>1.e-5)++errors;
}
void cases(){
    V row[16]{};
    float kg[16]{};
    double shift[16]{};
    row[1]={.2f,.4f,0};kg[1]=10;
    row[0]={-.5f,.2f,0};row[2]={-.5f,0,0};
    share_load(row,7,kg,shift);
    if(!(shift[2]>shift[0]&&shift[0]>0&&near(shift[1],-2)))++errors;
    // A donor at a distance of two seats is needed after saturation.
    row[0]={-.05f,.3f,0};row[2]={0,.25f,0};row[3]={-.5f,0,0};
    std::fill_n(shift,16,0.);
    share_load(row,15,kg,shift);
    if(!near(shift[0],.5)||!near(shift[3],1.5)||!near(shift[1],-2))++errors;
    // A broken ligament or missing cell cannot carry any transfer.
    for(bool severed:{false,true}){
        std::fill_n(shift,16,0.);
        if(severed)row[2].y=0;
        share_load(row,severed?15:11,kg,shift);
        if(!near(shift[0],.5)||!near(shift[1],-.5)||!near(shift[3],0))++errors;
    }
}
void selective_release(){
    // The weakest seat and a slightly overloaded seat both occur in the
    // cut. The latter is still serviceable after the former starts moving.
    for(bool reverse:{false,true}){
        auto col=[=](int i){return reverse?3-i:i;};
        V flux[16]{},level[16]{};
        unsigned mask=0;
        for(int i=0;i<3;i++){
            int j=col(i);
            mask|=1u<<j;
            level[j].x=i==0?.01f:i==1?.16f:.29f;
            flux[j].x=.215f-level[j].x;
            if(i<2)flux[min(j,col(i+1))].y=.4f;
        }
        unsigned failed=cut(flux,int(mask));
        unsigned moving=local_yield(flux,mask,level,failed);
        if(failed!=mask||moving!=(1u<<col(0)))++errors;
        // Sever the path to the donor. Both overtaxed seats must now go.
        flux[min(col(1),col(2))].y=0;
        failed=cut(flux,int(mask));
        if(local_yield(flux,mask,level,failed)!=(mask^(1u<<col(2))))++errors;
    }
    // A broken tongue on a three-seat carrier is a local material cut.
    // The owner and its other two seats must not be marked mobile.
    MaterialNet net;
    V layout[17]{};
    layout[1].y=layout[1].z=.4f;
    net.build(layout,false);
    int start=1+4*net.width;
    V data[1+4*16+16]={{-21,1,10}};
    for(int i=0;i<16;i++)data[start+i].x=-1;
    data[1+4*net.owner[0]].x=30;
    data[1+4*net.owner[2]].x=10;
    data[start+0]={.01f,.4f,0};
    data[start+1]={.16f,.4f,0};
    data[start+2].x=.36f;
    data[start+4].x=1;
    gravity_net(data,net,true,true,true);
    V part=data[start];
    float mobile=data[2+4*net.owner[0]].y;
    std::printf("partial bits=%.0f moving=%.0f local=%.0f carrier_mobile=%.0f\n",
        part.x,part.y,part.z,mobile);
    if(part.x!=1||part.y!=0||part.z!=1||mobile!=0)++errors;
}
void randomized(){
    std::mt19937 gen(15181);
    for(int t=0;t<1000;t++){
        unsigned mask=gen()&65535;
        V a[16]{},b[16]{};
        float mass[16]{},reflected[16]{};
        double x[16]{},y[16]{},old[16]{};
        V level[16]{},reflected_level[16]{};
        int flip=t&1?3:12;
        for(int i=0;i<16;i++)if(mask>>i&1){
            a[i].x=(int(gen()%47)-25)/64.f;
            a[i].y=float(gen()%29)/64;
            a[i].z=float(gen()%29)/64;
            mass[i]=reflected[i^flip]=1;
            level[i].x=reflected_level[i^flip].x=.5f-a[i].x;
            b[i^flip].x=a[i].x;
            if(i%4<3)b[min(i^flip,(i+1)^flip)].y=a[i].y;
            if(i<12)b[min(i^flip,(i+4)^flip)].z=a[i].z;
        }
        unsigned m=0;
        for(int i=0;i<16;i++)if(mask>>i&1)m|=1u<<(i^flip);
        share_load(a,mask,mass,x);
        share_load(b,m,reflected,y);
        unsigned fail=local_yield(a,mask,level,cut(a,int(mask),mass,old));
        unsigned other=local_yield(b,m,reflected_level,cut(b,int(m)));
        if(cut(a,int(mask&~fail))||cut(b,int(m&~other)))++errors;
        double net=0,amount=0,before=0;
        for(int i=0;i<16;i++){
            net+=x[i];amount+=std::abs(x[i]);before+=std::abs(old[i]);
            if(!near(x[i],y[i^flip])||!std::isfinite(x[i])||x[i]*a[i].x>1.e-6||
                    std::abs(x[i])>std::abs(a[i].x)+1.e-6)++errors;
            if(((fail>>i)&1)!=((other>>(i^flip))&1)||((fail>>i&1)&&a[i].x<=0))++errors;
        }
        if(!near(net,0)||!near(amount,before))++errors;
    }
}
void bench(bool indirect,bool shared) {
    V row[16]{};
    float kg[16]{};
    for(int i=0;i<16;i++)row[i]={-.35f,.35f,.35f};
    if(indirect)for(int j:{1,4,6,9})row[j].x=0;
    kg[5]=100;
    auto start=std::chrono::steady_clock::now();
    double checksum=0;
    for(int t=0;t<10000;t++){
        row[5].x=.21f+.0001f*(t%43);
        double delta[16]{};
        if(shared)share_load(row,65535,kg,delta);
        else cut(row,65535,kg,delta);
        checksum+=delta[5]+delta[1]*.01;
    }
    double ns=std::chrono::duration<double,std::nano>(std::chrono::steady_clock::now()-start).count();
    std::printf("indirect=%d shared=%d ns/level=%.0f checksum=%.5g\n",
        int(indirect),int(shared),ns/10000,checksum);
}
}
int main(){
    for(bool enabled:{false,true}){
        for(bool reflect:{false,true})for(float seat:{0.f,.1075f})mirror(reflect,seat,enabled);
        for(float mass:{10.f,15.006f})bridge(enabled,mass);
    }
    cases();
    selective_release();
    randomized();
    for(bool indirect:{false,true})for(bool shared:{false,true})bench(indirect,shared);
    std::printf("failures=%d\n",errors);
    return errors!=0;
}
