// Standalone A/B for the supported socket packet and interior seam output.
// g++ -std=c++20 -O3 native/tests/socket_field.cpp -o <temp>/socket_field
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
struct Result {
    float legacy,peak;
    V left;
    float right;
    bool uniform()const{return left.x==left.y && left.x==left.z && left.x==right;}
};
Result drive(bool field,float tilt,float turn,V offset,V axis=Z,float budget=2.f){
    auto k=std::make_unique<Kernel>();
    k->net.live=true;k->net.width=1;k->net.sizes[0]=4;
    k->bodies=2;k->start=27;k->socket_field=field;
    V rows[27]{},frame[3]{};
    office::rotation(X,tilt,frame);
    M world(frame);
    rows->x=1.f/90;
    for(int i=0;i<2;i++){
        auto q=rows+1+13*i;
        for(int j=0;j<4;j++){
            k->net.cells[0][j]=j;
            k->net.piers[i*16+j]={j&1?3.f:-3.f,0,j&2?2.f:-2.f};
        }
        office::rotation(axis,i?turn:0,q);
        for(int j=0;j<3;++j)q[j]=world*q[j];
        q[3]=(world.y-q[1])*3.6f+world*(offset*i);
        q[8]=Y*((i+1)*3.6f);q[4]=Body{q}.point(q[8]);
        q[7]={10,1,-1};q[11]={0,budget,100};q[12]={15,10,0};
    }
    k->run(rows,27);
    V *q=rows+14;
    if(q[6].z!=-3612)std::abort();
    return {q[9].z,q[6].y,q[10],q[6].x};
}
V lip(bool enabled,float tag){
    auto k=std::make_unique<Kernel>();
    k->net.live=true;k->inner_lip=enabled;
    V a[13]={X,Y,Z},b[13]={X,Y,Z},edge[19]{};
    a[7]=b[7]=V{.1f,0,0};b[3]=Y*.62f;
    edge[0]={0,1,0};edge[3]=-X;edge[4]={1,5,0};edge[13]={1,2,tag};
    k->transverse(edge,{a},{b},k->beams[0],1.f/90);
    return edge[9];
}
}
int main(){
    int errors=0;
    auto old=drive(false,0,.08f,Y*.24f);
    if(!old.uniform() || old.peak!=old.legacy || old.legacy<=0)++errors;
    for(float angle:{0.f,.72f,2.1f}){
        auto rest=drive(true,angle,0,{});
        auto shift=drive(true,angle,0,X*.41f);
        auto turn=drive(true,angle,.08f,Y*.24f);
        auto twist=drive(true,angle,.16f,{},Y);
        // Yield under a small rotation at a weakened section. Neither
        // the tensile nor the compression stroke has reached its limit.
        auto plastic=drive(true,angle,.04f,{},Z,.4f);
        auto reverse=drive(true,angle,-.04f,{},Z,.4f);
        std::printf("common=%.2f rest=%.4f shift=%.4f tilt=(%.4f %.4f %.4f %.4f) old=%.4f twist=%.4f\n",
            angle,rest.peak,shift.peak,turn.left.x,turn.left.y,turn.left.z,turn.right,turn.legacy,twist.peak);
        if(rest.peak>.0001f || !shift.uniform() || shift.peak<.4f)++errors;
        if(turn.left.x>.01f || turn.left.y<.5f || turn.left.z>.01f || turn.right<.5f)++errors;
        if(std::abs(turn.legacy-old.legacy)>.001f || twist.peak<.4f)++errors;
        if(plastic.left.y<.02f || plastic.left.x>0 || reverse.left.x<.02f || reverse.left.y>0)++errors;
    }
    auto off=lip(false,0),on=lip(true,0);
    if(off.len()!=0 || on.x<.19f || on.y>-.19f || on.z!=0)++errors;
    if((lip(false,1.32f)-lip(true,1.32f)).len()!=0)++errors;
    std::printf("interior lip=(%.4f %.4f %.4f) errors=%d\n",on.x,on.y,on.z,errors);
    return errors;
}
