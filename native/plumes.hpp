#pragma once
#include <cstring>

namespace office {
// Evaluate the original pressure front and write one MultiMesh buffer.
// Render packets never share mutable storage with the next physics tick.
inline void plumes(V *p,int n) {
    if(n<2||!(p->y>=0&&p->y<=p->z&&p->z<=256))return;
    int count=int(p->y),capacity=int(p->z);
    if(n<2+4*count||3*(n-1)<16*capacity)return;
    struct Cloud {float depth;std::array<float,16> data;};
    std::array<Cloud,256> clouds;
    V forward=p[1];
    auto smooth=[](float a,float b,float x){
        float t=clamp((x-a)/(b-a),0.f,1.f);
        return t*t*(3-2*t);
    };
    for(int i=0;i<count;i++) {
        auto c=p+2+i*4;
        auto [width0,age,t]=c[2];
        auto [seed,alpha,kind]=c[3];
        float width=width0*(.19f+.57f*(1-std::exp(-age*8))+.8f*t);
        bool skirt=kind==2,crest=kind==3;
        float drag=skirt?1.62f:crest?1.73f:2.75f;
        V pos=c[0]+c[1]*((1-std::exp(-age*drag))/drag),axis{0,1,0};
        float height=width*(.82f+.36f*seed);
        if(skirt){
            pos.y+=.025f*width;height*=.34f;
        } else {
            float lift=crest?.18f+.045f*width*smooth(.16f,1.2f,age):.47f;
            pos+=V{.74f,lift,-.12f}*age;pos.y=max(.18f,pos.y);
            if(crest){
                height*=.52f+.31f*smooth(.17f,1.22f,age);
                float roll=clamp(age*(2.6f+seed*.66f),0.f,3.14159265f);
                pos+=c[1]*(-.035f*(1-std::cos(roll)));
                pos.y+=width0*.061f*std::sin(roll);
            }else if(kind==1){
                axis=c[1].unit();height*=2.31f+seed;
            }
        }
        V side=std::abs(axis.x)>.96f?V{0,0,1}:V{1,0,0};
        V z=side.cross(axis).unit(),x=axis.cross(z)*width,y=axis*height;
        float fade=1-smooth(.16f,1,t);
        if(crest)fade*=1-.78f*smooth(.21f,.68f,t);
        if(kind!=0)fade*=min(1.f,age*(crest?5.4f:22.f));
        clouds[i]={pos.dot(forward),{x.x,y.x,z.x,pos.x,x.y,y.y,z.y,pos.y,
            x.z,y.z,z.z,pos.z,seed,t,alpha*fade,kind}};
    }
    std::sort(clouds.begin(),clouds.begin()+count,[](const Cloud &a,const Cloud &b){
        return a.depth>b.depth;
    });
    auto out=reinterpret_cast<unsigned char*>(p+1);
    for(int i=0;i<count;i++)std::memcpy(out+i*64,clouds[i].data.data(),64);
    std::memset(out+count*64,0,(capacity-count)*64);
}
}
