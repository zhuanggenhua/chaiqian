// g++ -std=c++20 -O3 native/tests/crossing.cpp -o <temporary exe>
// A contact front travels across the middle of a three-storey chain.
// Compare an all-dynamic string with the same upper mass in the frame.
#include "../kernel.hpp"
#include <memory>
#include <cstdio>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
constexpr int n=3,base=1+n*13;
constexpr float m=15,g=9.81f;
struct Frame {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    V p[base+28]{};
    V *body(int i){return p+1+13*i;}
    Frame(int air,float gap){
        k->bodies=n;k->start=base;
        k->net.live=true;k->net.width=1;k->net.sizes[0]=1;
        p[0]={1.f/90,2,0};
        for(int i=0;i<n;i++){
            V *q=body(i);
            q[0]=X;q[1]=Y;q[2]=Z;
            q[3]=X*(i==n-1?gap:0);
            q[4]=Y*(3.6f*(i+1))+q[3];
            q[5]={1,-3,2};q[12]={1,m,0};
            if(air&(1<<i)){
                q[7]={m,0,-1};q[8]=Y*(3.6f*(i+1));q[11]={0,0,m*g};q[12].z=-1;
            }else{
                q[7]={1/m,0,0};
                q[8]=X*(1/(18*m));q[9]=Y*(1/(18*m));q[10]=Z*(1/(18*m));
            }
            if(i){
                V *edge=p+base+14*(i-1);
                edge[0]={float(i-1),float(i),0};edge[1]=Y*(3.6f*i);
                edge[2]={1,1,0};edge[3]=Y;
            }
        }
        k->run(p,base+28);
    }
};
}
int main(){
    int errors=0;
    for(int mask:{4,1,2,5})for(float gap:{0.f,.02f,-.02f}){
        Frame free(0,gap),mixed(mask,gap);
        V f{},t{};
        for(int i=0;i<n;i++){
            V *q=mixed.body(i),*other=free.body(i);
            V internal=q[11]+Y*((mask&(1<<i))?m*g:0.f);
            f+=internal;t+=q[12]+q[4].cross(internal);
            if(!((other[11]-internal).len()<.001f&&(other[12]-q[12]).len()<.001f))++errors;
            if(!gap && !(internal.len()<.001f && q[12].len()<.001f))++errors;
        }
        if(!(f.len()<.001f&&t.len()<.01f))++errors;
        if(gap && !(gap*mixed.body(2)[11].x<0))++errors;
        std::printf("mask=%d gap=%g balance=%g torque=%g\n",mask,gap,f.len(),t.len());
    }
    SupportSweep::Interface sliders{};
    double work=0;
    for(float sign:{1.f,-1.f}){
        float h=.002f*sign;
        float shear=sliders.force(h,1000.f,work);
        double before=work;
        if(!(shear*sign>0 && before>0))++errors;
        if(sliders.force(h,1000.f,work)!=shear || before!=work)++errors;
        if(!(sliders.force(.8f*h,1000.f,work)*sign<0 && work>before))++errors;
    }
    std::printf("sliding work=%.9g errors=%d\n",work,errors);
    return errors!=0;
}
