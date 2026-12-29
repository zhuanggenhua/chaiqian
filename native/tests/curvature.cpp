// Standalone regression, g++ -std=c++20 -O3 native/tests/curvature.cpp -o <temp exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
constexpr int step=16, base=1+256*Kernel::body_size;
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
struct Fixture {
    std::unique_ptr<Kernel> k=std::make_unique<Kernel>();
    std::vector<V> rows;
    int count;
    V *deck(int i){return rows.data()+1+i*step*Kernel::body_size;}
    Fixture(int n,float bend,float tilt,V omega):rows(base+(n-1)*Kernel::stride),count(n){
        V layout[17]={{-20,0,0}};
        k->run(layout,17);
        rows[0]={1.f/90,n-1.f,0};
        V pose[3];
        office::rotation(V{1,0,1}.unit(),tilt,pose);
        M world(pose);
        V cursor={7,2,-3};
        V pin=k->net.centres[0];
        for(int i=0;i<n;++i){
            V *p=deck(i);
            office::rotation(Z,bend*(i-2),p);
            for(int j=0;j<3;++j)p[j]=world*p[j];
            p[3]=cursor-M(p)*pin;
            p[4]=cursor+p[1]*1.8f;
            p[5]=omega.cross(p[4]);
            p[6]=omega;
            p[7]={.05f,0,0};
            p[8]=X*.006f;p[9]=Y*.006f;p[10]=Z*.006f;
            p[12]={1,20,0};
            if(i){
                V *seam=rows.data()+base+(i-1)*Kernel::stride;
                seam[0]={float((i-1)*step),float(i*step),0};
                seam[1]=pin;
                seam[2]={1,1,0};
                seam[3]=Y;
            }
            k->suspended_span[i*step]=true; // retain five-storey stencil
            pin+=Y*3.6f;
            cursor+=p[1]*3.6f;
        }
    }
    void shift(int i,V motion){deck(i)[3]+=motion;deck(i)[4]+=motion;}
    void solve(){k->run(rows.data(),int(rows.size()));}
    float peak(){
        float peak=0;
        for(int i=0;i<count;++i)peak=max(peak,deck(i)[11].len());
        return peak;
    }
    bool balanced(){
        V force{},torque{};
        for(int i=0;i<count;++i){
            auto p=deck(i);
            force+=p[11];
            torque+=p[12]+p[4].cross(p[11]);
        }
        return force.len()<.01f && torque.len()<.1f;
    }
};

// A pair of folded lips with an exhausted hinge and a taut chord.
// Force and moment must be derivatives of the SAME stretched chord.
bool chord(){
    V left[13]{},right[13]{},edge[14]{};
    constexpr float angle=.2f,opening=.15f;
    office::rotation(Z,angle,left);
    office::rotation(Z,-angle,right);
    left[3]=left[4]=X*opening;
    edge[3]=X;
    edge[4]={1,10,0};
    Plastic h;
    h.turn=1;
    h.slip=M(right).local(left[3]);
    auto k=std::make_unique<Kernel>();
    k->transverse(edge,{left},{right},h,1.f/90);
    float stretch=opening+5.6f*(std::cos(angle)-1);
    float expected=63*10*stretch*2.8f*std::sin(angle);
    std::printf("chord moment=%g expected=%g\n",left[12].z,expected);
    return std::abs(left[12].z-expected)<.01f &&
           (left[12]+right[12]).len()<.01f && (left[11]+right[11]).len()<.01f;
}
}

static bool supported() {
    V p[27]{};
    Kernel::BearingHinge h[2]{};
    auto seat=[&](int level,float section){
        auto r=p+1+level*13;
        std::fill_n(r,13,V{});
        r[0]=X;r[1]=Y;r[2]=Z;
        r[4]=r[8]=Y*(3.6f*(level+1));
        r[7]={10,section,-1};
        r[11]={0,.5f,100};r[12]={1,10,98.1f};
        return r;
    };
    p[0].x=1.f/90;
    auto top=seat(1,1);
    // Suspended rows receive their own gravity through the -1 marker.
    // Positive axial preload is already carried by the static solution.
    top[12].z=-1;
    top[3]=X;
    bearings(p,2,1,true,h);
    if((top[11]+Y*98.1f).len()>.001f || top[12].len()>.001f)return false;
    auto lower=seat(0,1);
    top=seat(1,1);
    office::rotation(X,.04f,top);
    top[3]=Y*3.6f-top[1]*3.6f;
    top[4]=Y*3.6f+top[1]*3.6f;
    top[10]=X*.04f;
    bearings(p,2,1,true,h);
    const float set=h[1].rest.x,work=h[1].work;
    if(!(set>0 && work>0 && h[1].damage>0))return false;
    if((lower[12]+top[12]).len()>.001f)return false;
    seat(0,1);
    top=seat(1,1);
    office::rotation(X,.04f,top);
    top[3]=Y*3.6f-top[1]*3.6f;
    top[4]=Y*3.6f+top[1]*3.6f;
    top[10]=X*.04f;
    bearings(p,2,1,true,h);
    if(std::abs(h[1].work-work)>.001f)return false;
    seat(0,1);
    top=seat(1,1);
    office::rotation(X,set,top);
    top[3]=Y*3.6f-top[1]*3.6f;
    top[4]=Y*3.6f+top[1]*3.6f;
    top[10]=X*set;
    top[12].z=0; // isolate unloaded hinge from the P-delta couple
    bearings(p,2,1,true,h);
    std::printf("yield work=%g set=%g relaxed=%g\n",work,set,top[12].len());
    if(std::abs(h[1].work-work)>.001f || top[12].len()>.001f)return false;
    h[1]={};
    auto slide=[&](float slip,float tilt){
        auto lo=seat(0,1);
        auto hi=seat(1,.55f);
        for(auto r:{lo,hi}){
            office::rotation(Z,tilt,r);
            r[4]=M(r)*r[8];
            r[12].z=0;
        }
        hi[3]=M(lo)*V{slip,-.002f,0};
        hi[4]+=hi[3];
        bearings(p,2,1,true,h);
        return M(lo).local(hi[11]);
    };
    V first=slide(.03f,0);
    float loss=h[1].friction;
    V second=slide(.03f,1.1f);
    if(loss<=0 || std::abs(h[1].friction-loss)>.0001f || (first-second).len()>.01f)return false;
    V reversed=slide(-.03f,1.1f);
    std::printf("sliding work=%g reverse=%g rotated residual=%g\n",loss,h[1].friction,(first-second).len());
    return h[1].friction>loss && reversed.x>0 && first.x<0;
}
int main(){
    if(!supported())return 1;
    int failed=!chord();
    for(float tilt:{0.f,1.2f,2.1f}){
        Fixture arc(5,.045f,tilt,{.13f,-.27f,.38f});
        arc.solve();
        // A circular arc has uniform relative hinge moments and no transverse
        // slip. The interior couples cancel, the two ends carry bending.
        float inner=max({arc.deck(1)[12].len(),arc.deck(2)[12].len(),arc.deck(3)[12].len()});
        float end=arc.deck(4)[12].len();
        std::printf("arc tilt=%.2f shear=%g interior=%g end=%g\n",tilt,arc.peak(),inner,end);
        if(!(arc.peak()<.2f && inner<.5f && end>100 && arc.balanced()))++failed;
    }
    Fixture shifted(3,0,0,{});
    shifted.shift(1,X*.05f);
    shifted.solve();
    std::printf("sliding floor restoring force=%g\n",shifted.deck(1)[11].x);
    if(!(shifted.deck(1)[11].x<-50 && shifted.balanced()))++failed;
    Fixture cut(5,0,0,{});
    cut.shift(4,X*1.6f);
    cut.solve();
    std::printf("detached end residual=%g broken=%d\n",cut.peak(),int(cut.k->uprights[64].broken));
    if(!(cut.k->uprights[64].broken && cut.peak()<.2f && cut.balanced()))++failed;
    return failed;
}
