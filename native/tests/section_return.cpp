// g++ -O3 -std=c++20 native/tests/section_return.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
struct Sample {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    V packet[27]{},edge[14]{};
    V *lo=packet+1,*hi=packet+14;
    Plastic &joint=k->uprights[1];
    explicit Sample(int mode){
        k->net.live=true;k->net.width=1;k->net.sizes[0]=4;
        k->section_return=mode;
        k->bodies=2;k->start=27;k->mask[0]=k->mask[1]=15;
        for(int i=0;i<4;i++){
            k->net.cells[0][i]=i;
            k->net.piers[i]=k->net.piers[16+i]={i&1?3.25f:-3.25f,0,i&2?2.625f:-2.625f};
        }
        packet[0].x=1.f/90;
    }
    void impose(float tilt,float turn,float crush,float slip=0){
        std::fill_n(lo,26,V{});
        std::fill_n(edge,14,V{});
        office::rotation(X,tilt,lo);
        office::rotation(Z,turn,hi);
        for(int i=0;i<3;i++)hi[i]=M(lo)*hi[i];
        hi[3]=(lo[1]-hi[1])*3.6f+lo[0]*slip-lo[1]*crush;
        for(int i=0;i<2;i++){
            auto q=lo+13*i;
            q[4]=Body{q}.point(Y*((i+.5f)*3.6f));
            q[7].x=.05f;
            q[8]=X*.006f;q[9]=Y*.006f;q[10]=Z*.006f;
        }
        edge[0].y=1;
        edge[1]=Y*3.6f;
        edge[2]={1,1,0};
        for(int i=0;i<4;i++)edge[3+i]=k->net.piers[16+i]+Y;
    }
    void release(float tilt){
        // An already yielded section with known permanent motion. On
        // activation, no impulsive spring force should appear at rest.
        impose(tilt,.025f,.10f,.005f);
        auto &s=k->sockets[1];
        s.rest=Z*.025f;s.slip=X*.01f;
        lo[7].z=hi[7].z=-1;
        hi[7].y=.5f;hi[9].x=.10f;
        k->socket_response(packet);
        impose(tilt,.025f,.10f,.005f);
        solve();
    }
    void solve(){
        k->vertical(edge,{lo},{hi},joint,packet[0].x);
    }
    bool balanced(){
        return (lo[11]+hi[11]).len()<.001f &&
            (lo[12]+hi[12]+lo[4].cross(lo[11])+hi[4].cross(hi[11])).len()<.08f;
    }
};
}
int main(){
    int errors=0;
    {
        Sample test(15);
        auto &k=*test.k;
        auto first=k.face_loss(17,.012f,1,0);
        auto open=k.face_loss(17,.08f,1,0);
        auto closed=k.face_loss(17,-.005f,1,0);
        auto reloaded=k.face_loss(17,.012f,1,0);
        if(first!=0 || open<=0 || open>=1 || closed!=0 || reloaded!=open ||
           k.face_loss(18,.012f,1,0)!=0)++errors;
        std::printf("tensile cover first=%.4f open=%.4f closure=%.4f reload=%.4f\n",
            first,open,closed,reloaded);
    }
    for(float tilt:{0.f,1.2f,2.1f}){
        float ratio[2]{};
        for(int lone:{0,1}){
            float moment[2]{};
            for(int i=0;i<2;i++){
                Sample test(i?31:15);
                test.impose(tilt,.002f,0);
                if(lone){
                    test.edge[3]=Y;
                    test.edge[4]=test.edge[5]=test.edge[6]={};
                }
                test.solve();
                if(!test.balanced())++errors;
                moment[i]=test.hi[12].len();
            }
            ratio[lone]=moment[1]/moment[0];
        }
        if(!(ratio[0]<1 && ratio[0]>ratio[1] && ratio[1]>0))++errors;
        std::printf("tilt=%.2f retained stiffness wide=%.4f lone=%.4f\n",tilt,ratio[0],ratio[1]);
    }
    for(float tilt:{0.f,.72f,2.1f}){
        Sample before(0),after(3);
        before.release(tilt);after.release(tilt);
        std::printf("common=%.2f force=%.4f/%.4f torque=%.4f/%.4f\n",
            tilt,before.hi[11].len(),after.hi[11].len(),before.hi[12].len(),after.hi[12].len());
        if(before.hi[11].len()<100 || after.hi[11].len()>.05f ||
           before.hi[12].len()<100 || after.hi[12].len()>.05f ||
           !after.balanced() || after.k->sockets[1].attached)++errors;
        for(float turn:{-.040f,0.f,.040f}){
            Sample test(3);
            test.impose(tilt,turn,.154f);test.solve();
            float work=test.joint.work;
            float set=test.joint.set.z;
            if(!test.balanced() || test.joint.broken)++errors;
            if(!turn && test.joint.set.len()>.00001f)++errors;
            if(turn!=0 && (set*turn<=0 || std::abs(set)>=std::abs(turn) || work<=0))++errors;
            test.impose(tilt,turn,.154f);test.solve();
            if(std::abs(work-test.joint.work)>.01f || std::abs(set-test.joint.set.z)>.00001f)++errors;
            std::printf("load=%+.4f set=%+.6f work=%g creep=%g\n",turn,set,work,test.joint.work-work);
        }
    }
    Kernel::Wedge lone{},common{};
    lone.add({3.25f,.85f,-2.625f},.13f);
    for(V pin:{V{3.25f,1,-2.625f},V{-3.25f,1,2.625f}})common.add(pin,.13f);
    if(lone.fit().len()>.00001f || common.fit().len()>.00001f)++errors;
    std::printf("errors=%d\n",errors);
    return errors!=0;
}
