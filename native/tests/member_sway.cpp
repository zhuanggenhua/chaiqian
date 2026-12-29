// Standalone constitutive/response test, not a Jolt performance measure.
// g++ -O3 -std=c++20 native/tests/member_sway.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <chrono>
#include <cstdio>
#include <memory>

namespace {
constexpr int n=16,base=1+13*n;
constexpr float dt=1.f/90;
constexpr V x{1,0,0},y{0,1,0},z{0,0,1};
struct Frame {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    V packet[base+(n-1)*14]{};
    V *body(int i){return packet+1+13*i;}
    float angle[n]{},strength[256]{};
    explicit Frame(int mode,float tilt=0){
        k->net.live=true;k->net.width=1;k->net.sizes[0]=4;
        k->section_return=15;k->member_flex=mode;
        k->bodies=n;k->start=base;
        for(int i=0;i<4;++i)k->net.cells[0][i]=i;
        packet[0].x=dt;
        for(int i=0;i<n;++i){
            k->suspended_span[i]=k->developed[i]=true;
            strength[i]=1;
            auto b=body(i);
            angle[i]=tilt;
            office::rotation(z,tilt,b);
            b[4]=b[1]*((i+.5f)*3.6f);
            b[7].x=.05f;
            b[8]=x*.003f;b[9]=y*.003f;b[10]=z*.003f;
        }
    }
    void evaluate(){
        for(int i=0;i<n;++i){
            auto b=body(i);
            office::rotation(z,angle[i],b);
            b[3]=b[4]-b[1]*((i+.5f)*3.6f);
            b[11]=b[12]={};
            if(!i)continue;
            V *edge=packet+base+14*(i-1);
            std::fill_n(edge,14,V{});
            edge[0]={float(i-1),float(i),0};
            edge[1]=y*(i*3.6f);edge[2]={1,1,0};
            for(int j=0;j<4;j++)edge[j+3]={j&1?3.25f:-3.25f,1,j&2?2.625f:-2.625f};
            k->vertical(edge,{body(i-1)},{b},k->uprights[i],dt);
        }
        k->curvature(packet,strength);
        k->couple(packet,n-1,dt);
    }
    bool balanced(){
        V f{},m{};
        for(int i=0;i<n;++i){
            auto b=body(i);
            f+=b[11];m+=b[12]+b[4].cross(b[11]);
        }
        return f.len()<.01f && m.len()<.15f;
    }
    void step(){
        for(int i=0;i<n;i++){
            auto b=body(i);
            b[5]+=b[11]*(dt*b[7].x);
            b[6]+=b[12]*(dt*b[10].z);
            b[4]+=b[5]*dt;
            angle[i]+=b[6].z*dt;
        }
    }
    float chord(int a,int b,int c){
        V u=body(b-1)[4]-body(a-1)[4],v=body(c-1)[4]-body(b-1)[4];
        return std::atan2(u.cross(v).len(),u.dot(v))*57.29578f;
    }
    float kinetic(){
        float result=0;
        for(int i=0;i<n;i++){
            auto b=body(i);
            result+=.5f*(b[5].dot(b[5])/b[7].x+b[6].dot(b[6])/b[10].z);
        }
        return result;
    }
};
}
int main(){
    int errors=0;
    MemberSway post;
    float work=0;
    auto law=MemberSway::series(1750,4400);
    float expected=1/1750.f+3.26f*3.26f/(4400*.69f*.69f);
    if(std::abs(1/law.k-expected)>1.e-7f)++errors;
    V rest=post.return_map(x*.08f,{},law.ratio,law.k,work);
    float before=work;
    V unloaded=post.return_map(rest,{},law.ratio,law.k,work);
    if((unloaded-rest).len()>1.e-6f || !(work>0) || work!=before || rest.x<=0)++errors;
    std::printf("series k=%.4f work=%.6f residual drift=%.6f\n",law.k,work,rest.x);
    for(int mode:{0,1,2,3})for(float tilt:{0.f,.71f,2.12f}){
        Frame rest_frame(mode,tilt);
        for(int i=0;i<n;i++){
            auto b=rest_frame.body(i);
            b[6]=z*.23f;
            b[5]=V{3,2,1}+b[6].cross(b[4]);
        }
        rest_frame.evaluate();
        for(int i=0;i<n;i++){
            auto b=rest_frame.body(i);
            if(b[11].len()>.1f || b[12].len()>.2f || rest_frame.k->uprights[i].work>.0001f)++errors;
        }
    }
    // Free-fall frame. The same contact impulse changes the velocity of
    // one floor only. All other loads are internal, with no imposed pose.
    for(float speed:{1.8f,4.2f})for(int impact:{0,4,8}){
        std::printf("initial lateral speed=%.1f\n",speed);
        float peak[4]{};
        for(int mode:{0,1,2,3}){
            Frame f(mode);
            f.body(impact)[5].x=speed;
            float before=f.kinetic(),largest=before,upper=0,integral=0;
            int broken=0;
            auto start=std::chrono::steady_clock::now();
            for(int i=0;i<90;++i){
                f.evaluate();
                if(!f.balanced())++errors;
                f.step();
                peak[mode]=max(peak[mode],f.chord(4,8,12));
                upper=max(upper,f.chord(9,12,16));
                integral+=f.chord(4,8,12)*dt;
                largest=max(largest,f.kinetic());
            }
            float us=std::chrono::duration<float,std::micro>(std::chrono::steady_clock::now()-start).count()/90;
            for(int i=1;i<n;i++)broken+=f.k->uprights[i].split;
            std::printf("impact=%d mode=%d mid=%.5f upper=%.5f mean=%.5f peakKE=%.6f endKE=%.6f split=%d us/step=%.2f\n",
                impact,mode,peak[mode],upper,integral,largest/before,f.kinetic()/before,broken,us);
            if(!std::isfinite(f.kinetic()) || largest>before*1.0001f || broken)++errors;
        }
        if(!(peak[1]>peak[0] && peak[2]>peak[0] && peak[3]>peak[0]))++errors;
    }
    std::printf("errors=%d\n",errors);
    return errors!=0;
}
