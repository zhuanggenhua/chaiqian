// Standalone AB regression: g++ -std=c++20 -O3 native/tests/fiber_bend.cpp
#include "../kernel.hpp"
#include <chrono>
#include <cstdio>
#include <memory>

namespace {
constexpr V x{1,0,0},y{0,1,0},z{0,0,1};
struct Fixture {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    V rows[1+13*5]{};
    float strength[256]{};
    V *deck(int i){return rows+1+i*13;}
    explicit Fixture(bool fibers){
        k->fiber_bend=fibers;
        k->net.live=true;k->net.width=1;k->net.sizes[0]=4;k->bodies=5;
        for(int lane=0;lane<4;lane++)k->net.cells[0][lane]=lane;
        rows[0].x=1.f/90;
        for(int i=0;i<5;i++){strength[i]=1;k->developed[i]=true;}
    }
    void drive(float hinge,float tilt){
        // One yielded interface at 7.2 m, all adjacent faces coincide.
        V frame[3];
        office::rotation(x,tilt,frame);
        M world(frame);
        for(int i=0;i<5;i++){
            auto d=deck(i);
            office::rotation(z,i>=2?hinge:0,d);
            for(int j=0;j<3;j++)d[j]=world*d[j];
            d[3]=(world.y-d[1])*7.2f;
            d[4]=d[3]+d[1]*((i+.5f)*3.6f);
            d[7].x=.05f;
            d[8]=x*.006f; d[9]=y*.006f; d[10]=z*.006f;
            d[11]=d[12]={};
            if(!i)continue;
            V e[14]{};
            e[0]=V{float(i-1),float(i),0};e[1]=y*(i*3.6f);e[2]={1,1,0};
            k->vertical(e,{deck(i-1)},{d},k->uprights[i],rows->x);
        }
        k->curvature(rows,strength);
    }
    float residual(){
        float peak=0;
        for(int i=0;i<5;i++)peak=max(peak,deck(i)[12].len());
        return peak;
    }
    bool balanced(){
        V force{},torque{};
        for(int i=0;i<5;i++){
            auto d=deck(i);
            force+=d[11];torque+=d[12]+d[4].cross(d[11]);
        }
        return force.len()<.005f && torque.len()<.1f;
    }
};
float directional(bool fibers,V axis){
    Fixture f(fibers);
    f.drive(0,0);
    auto *lo=f.deck(0), *hi=f.deck(1);
    office::rotation(axis,.002f,hi);
    hi[3]=(y-hi[1])*3.6f;
    hi[4]=hi[3]+hi[1]*5.4f;
    V e[14]{};
    e[0]={0,1,0};e[1]=y*3.6f;e[2]={1,1,0};
    for(int i=0;i<4;i++){
        e[i+3]={i&1?3.25f:-3.25f,1,i&2?2.625f:-2.625f};
        if(i&1)f.k->uprights[1].damage[i]=1;
    }
    f.k->vertical(e,{lo},{hi},f.k->uprights[1],f.rows->x);
    return f.k->section_state[1].bending;
}
}
int main(){
    int errors=0;
    for(float tilt:{0.f,1.2f,2.1f}){
        float peak[2]{};
        for(int mode:{0,1}){
            Fixture f(mode);
            f.drive(.1f,tilt);
            auto &h=f.k->uprights[2];
            if(!(h.set.z>.02f && !h.broken && h.work>0 && f.balanced()))++errors;
            float rest=h.set.z;
            f.drive(rest,tilt);
            peak[mode]=f.residual();
            if(!f.balanced())++errors;
            f.drive(rest+.01f,tilt);
            if(f.residual()<10 || !f.balanced())++errors;
        }
        std::printf("tilt %.2f unloaded moment old=%.5f new=%.5f\n",tilt,peak[0],peak[1]);
        if(!(peak[0]>100 && peak[1]<.2f))++errors;
    }
    auto strong=directional(true,x),weak=directional(true,z);
    std::printf("one edge damaged, strong=%.6f weak=%.6f\n",strong,weak);
    if(!(strong>.2f && weak<.02f && weak>0))++errors;
    for(int pass:{0,1,1,0}){
        Fixture f(pass);
        auto t=std::chrono::steady_clock::now();
        float sum=0;
        for(int i=0;i<100000;i++){f.drive(.02f+.0001f*(i%20),.5f);sum+=f.residual();}
        auto ns=std::chrono::duration<double,std::nano>(std::chrono::steady_clock::now()-t).count()/100000;
        std::printf("fibers=%d ns per 5 floors=%.1f checksum=%.1f\n",pass,ns,sum);
    }
    std::printf("errors=%d\n",errors);
    return errors!=0;
}
