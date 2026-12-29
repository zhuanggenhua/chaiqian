// An isolated axial mode of a 4x4 grid of 16-storey columns joined by intact
// floor strips. Verify free response at the production 90 Hz time step.
#include "../kernel.hpp"
#include <cstdio>
#include <memory>
namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
struct Test {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    static constexpr int step=16,n=16*step;
    static constexpr float dt=1.f/90,m=9.0f;
    V state[1+n*13]{};
    float offset[n]{},v[n]{};
    float worst=0,last=0,ratio=0;
    Test(bool implicit){
        k->net.live=k->cohesive=true;
        k->implicit_support=implicit;
        k->net.width=step;
        state[0]={dt,0,0};
        // A single, brief input at one seat; no subsequent drive.
        v[8*step+5]=.01f;
    }
    void tick(){
        for(int i=0;i<n;i++){
            auto q=state+1+i*13;
            q[0]=X;q[1]=Y;q[2]=Z;q[3]=Y*offset[i];
            q[8]=Y*(3.6f*(i/step+1));
            q[4]=q[3]+q[8];
            q[5]=Y*v[i];
            q[7]={m,1,-1};
            q[11]={0,10,4*m*9.81f};q[12]={1,m,0};
        }
        auto *sweep=k->implicit_support?&k->support_sweep:nullptr;
        bearings(state,n,step,true,k->sockets.data(),sweep);
        for(int i=0;i<n;i++)for(int d:{1,4}){
            if(d==1?i%4==3:i%16>=12)continue;
            auto a=state+1+i*13,b=a+d*13;
            V p[14]{};
            int id=MaterialNet::edge(i,i+d);
            p[0]={float(i),float(i+d),float(id)};
            p[1]=p[2]=Y*(3.6f*(i/step+1));
            p[3]=d==1?X:Z;p[4]={1,m/2,0};p[13]={float(i),float(i+d),0};
            k->transverse(p,{a},{b},k->beams[id],dt);
        }
        if(sweep)sweep->solve(state,n,step);
        last=0;
        for(int i=0;i<n;i++){
            v[i]+=dt/m*state[1+13*i+11].y;
            offset[i]+=dt*v[i];
            if(std::abs(v[i])>last){
                last=std::abs(v[i]);
                ratio=last/max(.000001f,std::abs(offset[i]));
            }
        }
        worst=max(worst,last);
    }
};
// Test an eccentric two-body support with a disconnected lower end.
bool balance(){
    V p[27]{};
    p[0].x=1.f/90;
    V *a=p+1,*b=a+13;
    for(auto q:{a,b}){
        q[0]=X;q[1]=Y;q[2]=Z;
        q[7]={9,1,-1};
    }
    a[4]=X*4;b[4]=Y*3.6f;
    SupportSweep s{};
    V at=X*2;
    float k=2450*9,trial=800;
    Body{a}.add(at,-Y*trial,{});
    Body{b}.add(at,Y*trial,{});
    s.rows[1]={at,Y,k,trial,0,100,1,0,-trial/k,0,0,0,0,0};
    s.solve(p,2,1);
    float expected=trial/(1+(2+8.f/18.f)*2450.f/8100);
    V f=a[11]+b[11],t=a[12]+b[12]+a[4].cross(a[11])+b[4].cross(b[11]);
    std::printf("eccentric bearing measured=%g expected=%g total force=%g torque=%g\n",
        b[11].y,expected,f.len(),t.len());
    return std::abs(b[11].y-expected)<.001f && f.len()<.001f && t.len()<.001f;
}
// Match the live material_net.gd packet. The remote gravity moment is
// measured even though the foundation itself has no displacement.
bool ground(){
    auto k=std::make_unique<Kernel>();
    k->implicit_support=true;
    V layout[17]={{-20,0,0}};
    k->run(layout,17);
    bool ok=true;
    for(V displacement:{V{},-X,X,-Z}){
        V packet[1+13*256]={{1.f/90,0,0}};
        auto node=[&](int i){return packet+1+16*i*13;};
        for(int i=0;i<3;i++){
            auto q=node(i);
            q[0]=X;q[1]=Y;q[2]=Z;
            q[3]=displacement*(i==2?.2f:0.f);
            q[8]=Y*(3.6f*(i+1));q[4]=q[8]+q[3];
            q[7]={10,1,-1};q[11]={0,4,100};q[12]={1,10,100.f*(3-i)};
        }
        k->run(packet,1+13*256);
        V f{},m{};
        for(int i=0;i<3;i++){
            auto q=node(i);
            f+=q[11];m+=q[12]+q[4].cross(q[11]);
        }
        std::printf("ground stroke=0 net_force=%g net_moment=%g gravity_moment=%g\n",f.len(),m.len(),packet[9].y);
        ok&=f.len()<.01f && m.len()<.01f && std::abs(packet[9].y-20*displacement.len())<.001f;
        ok&=node(1)[9].z==0 && (node(2)[9].z>0)==(displacement.len()>0);
    }
    return ok;
}
}
int main(){
    Test old(false),corrected(true);
    for(int t=1;t<=900;t++){
        old.tick();corrected.tick();
        if(t==1||t%90==0)std::printf("tick=%d explicit_v=%g ratio=%g implicit_v=%g\n",
            t,old.last,old.ratio,corrected.last);
    }
    bool pass=ground() && balance() && corrected.last<.0001f && corrected.worst<.011f;
    std::printf("explicit_peak=%g implicit_peak=%g stable=%d\n",old.worst,corrected.worst,int(pass));
    return !pass;
}
