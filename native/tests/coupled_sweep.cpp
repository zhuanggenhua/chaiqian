// g++ -O3 -std=c++20 native/tests/coupled_sweep.cpp -o <temporary exe>
// Reconstruct the backward Euler equations from the final body forces.
// Six-axis seats are eccentric, in different frames, with one cut.
#include "../kernel.hpp"
#include <chrono>
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
struct Line {
    static constexpr int count=16,cut=7;
    static constexpr float dt=1.f/90;
    V p[1+13*count]{},initial[count][2]{};
    SupportSweep s{};
    V *deck(int i){ return p+1+i*13; }
    explicit Line(int mode){
        s.coupled=mode;
        s.local_tangent=mode==2;
        s.lateral=2;
        s.cyclic_enabled=8;
        *p={dt,0,0};
        for(int i=0;i<count;i++){
            V *q=deck(i);
            office::rotation(V{.2f,.64f,1}.unit(),.68f+.01f*i,q);
            q[4]=M(q)*V{.3f*(i%4),3.6f*i,.1f*(i%3)};
            q[7]={float(9+i%4),1,-1};
            if(i!=cut && i>0){
                auto &r=s.rows[i];
                auto a=deck(i-1);
                r.axis=a[1]; r.at=a[4]+M(a)*V{.51f,.02f,-.23f};
                r.k=2450*q[7].x; r.weight=100; r.budget=4;
                s.lateral_axis[i][0]=a[0];s.lateral_axis[i][1]=a[2];
                s.shear_k[i][0]=1050*q[7].x;
                s.shear_k[i][1]=1750*q[7].x;
            }
        }
        // Initial loads have axial, lateral and moment components.
        Body{deck(4)}.add({2,9,.7f},{350,-140,57},{140,-125,-21});
        Body{deck(14)}.add({-.7f,45,2},{-74,553,129},{-23,42,-96});
        for(int i=0;i<count;i++){
            initial[i][0]=deck(i)[11];initial[i][1]=deck(i)[12];
        }
    }
    V angular_k(int i)const{
        float k=14500*(9+i%4);
        return s.coupled==2 ? V{k*3,k,k*.4f}:V{k*12,k*12,k*12};
    }
    float solve(){
        for(int i=0;i<count;i++){
            auto q=deck(i);
            q[11]=initial[i][0];q[12]=initial[i][1];
            if(i>0 && i!=cut){
                s.tangent[i]=angular_k(i).x;
                s.flex_k[i]=angular_k(i);
            }
        }
        s.solve(p,count,1);
        return deck(6)[12].z;
    }
    float residual(){
        V rhs[count][2]{};
        for(int i=1;i<count;i++){
            if(i==cut)continue;
            auto a=deck(i-1),b=deck(i);
            auto &r=s.rows[i];
            auto spin=[](V *q){return q[12]*(1/(18*q[7].x));};
            auto at=[&](V *q){return q[11]*(1/q[7].x)+spin(q).cross(r.at-q[4]);};
            V linear=M(a).local(at(b)-at(a));
            V angular=M(a).local(spin(b)-spin(a)),k=angular_k(i);
            V force=M(a)*V{linear.x*s.shear_k[i][0],linear.y*r.k,
                           linear.z*s.shear_k[i][1]}*(-dt*dt);
            V torque=M(a)*V{angular.x*k.x,angular.y*k.y,angular.z*k.z}*(-dt*dt);
            rhs[i][0]+=force;
            rhs[i][1]+=(r.at-b[4]).cross(force)+torque;
            rhs[i-1][0]+=-force;
            rhs[i-1][1]+=-(r.at-a[4]).cross(force)-torque;
        }
        double error=0,scale=0;
        for(int i=0;i<count;i++)for(int j=0;j<2;j++){
            V v=deck(i)[11+j]-initial[i][j]-rhs[i][j];
            error+=v.dot(v);
            scale+=initial[i][j].dot(initial[i][j]);
        }
        return float(std::sqrt(error/scale));
    }
    bool balanced(){
        // The disconnected halves must separately conserve the complete
        // applied wrench. Comparing only the whole would mask leakage.
        for(int half=0;half<2;half++){
            V f{},m{};
            for(int i=half?cut:0;i<(half?count:cut);i++){
                auto q=deck(i);
                V df=q[11]-initial[i][0];
                f+=df;m+=q[12]-initial[i][1]+q[4].cross(df);
            }
            if(!(f.len()<.001f && m.len()<.01f))return false;
        }
        return true;
    }
};
}
int main(){
    int failures=0;
    for(int mode:{0,1,2}){
        auto line=std::make_unique<Line>(mode);
        line->solve();
        float error=line->residual();
        bool balanced=line->balanced();
        if(!balanced || !(mode?error<.00005f:error>.001f))failures++;
        auto t=std::chrono::steady_clock::now();
        constexpr int n=10000;
        double guard=0;
        for(int i=0;i<n;i++)guard+=line->solve();
        double us=std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-t).count()/n;
        std::printf("mode=%d relative_error=%g balance=%d us_per_line=%.3f guard=%.3f\n",
                    mode,error,int(balanced),us,guard);
    }
    return failures;
}
