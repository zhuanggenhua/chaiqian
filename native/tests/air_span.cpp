// g++ -std=c++20 -O3 native/tests/air_span.cpp -o <temporary exe>
// Exercise the actual force packet and its coupled implicit correction.
#include "../kernel.hpp"
#include <cstdio>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
constexpr float dt=1.f/90, top_mass=11, low_mass=8;
// In the gravity packet, only a *negative* load denotes free flight.
constexpr float air=-1;
constexpr int width=3, bottom=1, top=bottom+width, count=width*2;
int checks=0,failures=0;
void check(bool result,const char *label){
    ++checks;
    if(!result){std::printf("FAIL %s\n",label);++failures;}
}
bool close(float a,float b){return std::abs(a-b)<.0002f*max(1.f,std::abs(b));}
float stiffness(){
    // Independent Timoshenko series compliance of one supported member.
    float ratio=MemberSway::length/MemberSway::width;
    return 1.f/(1.f/1050+ratio*ratio/2450);
}
struct Pair {
    V packet[1+13*count]{{dt,0,0}};
    Kernel::BearingHinge sockets[count]{};
    SupportSweep sweep{};
    V *lo=packet+1+13*bottom,*hi=packet+1+13*top;
    V weight_lo{},weight_hi{};
    explicit Pair(V gap={},float low_load=air,float top_load=air,float section=1){
        sweep.coupled=1;
        sweep.lateral=2;
        sweep.cyclic_enabled=8;
        sweep.axial_cycle=true;
        for(auto q:{lo,hi}){
            bool upper=q==hi;
            float mass=upper?top_mass:low_mass;
            float load=upper?top_load:low_load;
            q[0]=X;q[1]=Y;q[2]=Z;
            q[3]=upper?gap:V{};
            q[8]={-3,upper?7.2f:3.6f,2};
            q[4]=q[8]+q[3];
            // The lower member has no contact with the ground. The only
            // internal reaction is at the joint shared by the two masses.
            q[7]={mass,upper?section:0.f,-1};
            q[11]={0,4,200};q[12]={1,mass,load};
            if(load<0)(upper?weight_hi:weight_lo)=Y*(-9.81f*mass);
        }
    }
    void predict(bool enabled=true){
        bearings(packet,count,width,true,sockets,&sweep,enabled);
    }
    void solve(){sweep.solve(packet,count,width);}
    bool balanced()const{
        V f=hi[11]-weight_hi,g=lo[11]-weight_lo;
        V torque=hi[12]+lo[12]+(hi[4]-lo[4]).cross(f);
        return (f+g).len()<.0001f&&torque.len()<.0005f;
    }
};

void series(){
    float k=stiffness();
    check(close(MemberSway::series(1050,2450).k,k),"series flexibility");
    V gap=X*.014f-Z*.012f;
    Pair pair(gap),control(gap);
    bearings(pair.packet,count,width,true,pair.sockets,&pair.sweep);
    control.predict(false);
    auto f=pair.hi[11]-pair.weight_hi;
    std::printf("air shear per mass measured=%.5f expected=%.5f control=%.5f\n",
        -f.x/(top_mass*gap.x),k,-control.hi[11].x/(top_mass*gap.x));
    check((f+gap*(k*top_mass)).len()<.001f,"X and Z restoring forces use the series law");
    check(close(-control.hi[11].x/(top_mass*gap.x),1050),"disabled branch retains seat stiffness");
    check(close(pair.sweep.rows[top].k,2450*top_mass),"axial stiffness unchanged");
    check(pair.balanced(),"predictor conserves linear and angular momentum");
    pair.solve();
    check(pair.balanced(),"implicit reaction conserves linear and angular momentum");

    // With no normal pressure the cracked fraction slides freely. Only
    // the intact fraction contributes, from the same series law.
    Pair cracked(gap,air,air,.6f);
    cracked.predict();
    check(close(-cracked.hi[11].x/gap.x,k*top_mass*.6f*.6f),"sliding face uses series shear");
    Pair cut(gap,air,air,0);
    cut.predict();cut.solve();
    check(cut.sweep.rows[top].k==0 && (cut.hi[11]-cut.weight_hi).len()==0,
          "no reaction across a missing seat");
}

void loaded(){
    for(auto loads:{V{200,90,0},V{200,air,0},V{air,90,0},V{0,0,0}}){
        V gap={.014f,-.005f,-.021f};
        Pair trial(gap,loads.x,loads.y),reference(gap,loads.x,loads.y);
        trial.predict();reference.predict(false);
        float clamped=trial.sweep.microslip && trial.sweep.return_steel?max(loads.y,0.f):0.f;
        check(close(trial.sweep.shear_k[top][0],1050*top_mass+1.5f*clamped),
              "uncondensed seat stiffness plus three clamped slider bounds");
        check(close(trial.sweep.micro_k[top],.5f*clamped),"no added response without preload");
        trial.solve();reference.solve();
        check((trial.hi[11]-reference.hi[11]).len()==0 && (trial.hi[12]-reference.hi[12]).len()==0 &&
              (trial.lo[11]-reference.lo[11]).len()==0 && (trial.lo[12]-reference.lo[12]).len()==0,
              "no change to a joint outside a continuous flying span");
    }
}

// Feed a real two-storey bearing packet. Mirror the surviving half of
// a 2x2 footprint without moving the carrier centre or changing mass.
void footprint(Pair &pair,int side,bool enabled=true,bool remove_top=false){
    MaterialNet net{};
    net.width=width;
    constexpr int start=1+4*count;
    V data[start+32]={{-53,2,10}};
    for(int i=0;i<32;i++)data[start+i].x=-1;
    data[1+4*bottom].x=low_mass;
    data[1+4*top].x=top_mass;
    for(int i:{0,1,4,5}){
        net.owner[i]=bottom;
        int sign=(i&1)?1:-1;
        net.piers[i]=net.piers[16+i]={-3.f+3.25f*sign,0,2.f+((i&4)?2.625f:-2.625f)};
        data[start+i].x=0;
        if(!remove_top)data[start+16+i].x=side && sign!=side?0.f:1.f;
    }
    pair.sweep.air_centroid=enabled;
    gravity_net(data,net,true,true,true,&pair.sweep);
    if(!remove_top)pair.hi[7].y=data[1+4*top].x/4;
}

void eccentric(){
    const V squeeze=Y*(-.005f);
    Pair left(squeeze),right(squeeze),intact(squeeze),control(squeeze);
    footprint(left,-1);footprint(right,1);footprint(intact,0);footprint(control,1,false);
    for(auto pair:{&left,&right,&intact,&control})pair->predict();
    float reaction=(right.hi[11]-right.weight_hi).y;
    check(reaction>0 && close(right.hi[12].z,3.25f*reaction) &&
          close(left.hi[12].z,-3.25f*reaction),"mirrored axial forces load the surviving posts");
    check(close(left.sweep.rows[top].at.x,-6.25f) && close(right.sweep.rows[top].at.x,.25f),
          "implicit leverage follows the pressure centre");
    check(control.hi[12].len()==0 && intact.hi[12].len()==0,"disabled or symmetric reaction stays centred");
    check(left.balanced() && right.balanced(),"eccentric predictor conserves momentum");
    left.solve();right.solve();
    check(left.balanced() && right.balanced(),"eccentric coupled correction conserves momentum");
    check(right.hi[12].z>0 && close(right.hi[12].z,-left.hi[12].z) &&
          close(right.hi[11].y,left.hi[11].y),"coupled reactions retain mirror symmetry");
    std::printf("mirrored torque left=%.6f right=%.6f control=%.6f\n",
        left.hi[12].z,right.hi[12].z,control.hi[12].z);
    footprint(right,1,true,true);
    check(right.sweep.bearing_origin[top].y==0,"a removed seat clears the previous origin");
    Pair loaded(squeeze,120,80),before(squeeze,120,80);
    footprint(loaded,1);footprint(before,1,false);
    loaded.predict();before.predict();loaded.solve();before.solve();
    check((loaded.hi[12]-before.hi[12]).len()==0 && (loaded.hi[11]-before.hi[11]).len()==0 &&
          (loaded.lo[12]-before.lo[12]).len()==0 && (loaded.lo[11]-before.lo[11]).len()==0,
          "preloaded footprint does not spend the static eccentricity twice");
}

void rigid(bool offset=false){
    Pair pair;
    if(offset)footprint(pair,1);
    V translation{3,-2,1},spin{.22f,.41f,-.11f};
    for(auto q:{pair.lo,pair.hi}){
        office::rotation(V{1,2,-3}.unit(),1.15f,q);
        q[3]=translation;
        q[4]=M(q)*q[8]+q[3];
        q[5]=V{3,-7,1}+spin.cross(q[4]-translation);
        q[6]=spin;
    }
    pair.predict();pair.solve();
    check((pair.hi[11]-pair.weight_hi).len()<.001f && (pair.lo[11]-pair.weight_lo).len()<.001f,
          "common rotating free fall has only gravity");
    check(pair.hi[12].len()<.001f && pair.lo[12].len()<.001f,
          "common finite motion creates no internal torque");
    check(pair.sockets[top].damage==0 && pair.hi[9].z==0,"no rigid-motion damage");
}

void tangent(){
    // Return along a previously loaded X fibre, while Z is loaded for
    // the first time. Both derivatives must use the condensed stiffness.
    auto response=[](V gap,int lane){
        Pair pair(gap);
        auto &history=pair.sweep.struts[top].slip;
        history[0].x=history[1].x=.04f;
        pair.predict();
        return V{lane?pair.hi[11].z:pair.hi[11].x,pair.sweep.shear_k[top][lane],0};
    };
    for(int lane:{0,1}){
        V gap={.035f,0,-.03f};
        V h=(lane?Z:X)*.0002f;
        auto r=response(gap,lane);
        float derivative=(response(gap-h,lane).x-response(gap+h,lane).x)/.0004f;
        check(close(r.y,derivative),"implicit row matches measured restoring slope");
        check(close(r.y,top_mass*stiffness()*(lane?1.f:2.7f)),"loading and reverse fibre tangents");
    }
    Pair pair;
    pair.hi[5]=X*.7f-Z*.9f;
    pair.predict();
    auto at=pair.sweep.rows[top].at;
    pair.solve();
    // Verify the backward Euler residual including angular acceleration
    // at each end. A stray 1050 in set_shear fails this identity.
    auto acceleration=[&](const V *q){
        return (q[11]+q[12].cross(at-q[4])*(1.f/18.f))*(1.f/q[7].x);
    };
    V move=pair.hi[5]*dt+(acceleration(pair.hi)-acceleration(pair.lo))*(dt*dt);
    V residual=pair.hi[11]-pair.weight_hi+move*(top_mass*stiffness());
    check(residual.len()<.0002f,"coupled backward Euler shear residual");
}
}
int main(){
    series();loaded();rigid();tangent();eccentric();rigid(true);
    std::printf("AIR_SPAN checks=%d failures=%d\n",checks,failures);
    return failures!=0;
}
