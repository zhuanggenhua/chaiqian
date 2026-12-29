#include "../kernel.hpp"
#include <cstdio>
#include <random>

int main(){
    int checks=0, failed=0;
    auto check=[&](bool ok){++checks;failed+=!ok;};
    V rest[3]={{1,0,0},{0,1,0},{0,0,1}};
    for(float theta:{0.f,.01f,.31f,1.57f,2.42f,3.14159f}){
        float c=std::cos(theta),s=std::sin(theta);
        V bent[3]={{c,s,0},{-s,c,0},{0,0,1}};
        check(std::abs(frame_turn(M(rest),M(bent)).z-theta)<1.e-5f);
        check(std::abs(frame_turn(M(bent),M(rest)).z+theta)<1.e-5f);
        check(frame_turn(M(bent),M(bent)).len()==0);
    }
    V grid[25]{};
    for(int z=0;z<5;++z)for(int x=0;x<5;++x)grid[5*z+x]={0,(x-2)*.65f,(z-2)*.2f};
    V member[5]={rest[0],rest[1],rest[2],{3.25f,-1,5.25f},{1,1,1}};
    air::projected_pose(grid,member);
    check((member[3]-V{3.25f,-.675f,5.45f}).len()<.00001f);
    check(std::abs(member[0].dot(member[1]))<1.e-6f);
    check((member[0].cross(member[1])-member[2]).len()<1.e-6f);
    // Compare against independent enumeration, including eccentric boxes
    // with axial compression and shear. A centre test alone is insufficient.
    std::mt19937 gen(944);
    std::uniform_real_distribution<float> jitter(-.0015f,.0015f);
    auto delta=[&](){return V{jitter(gen),jitter(gen),jitter(gen)};};
    Kernel::CollisionBox old{{rest[0],rest[1],rest[2]}, {},true};
    for(int i=0;i<8192;i++){
        V r[4]={delta(),rest[0]+delta(),rest[1]+delta(),rest[2]+delta()};
        V size{1.12f,2.47f,.48f};
        float reach=0;
        for(float x:{-.5f,.5f})for(float y:{-.5f,.5f})for(float z:{-.5f,.5f}){
            V d=r[0]+(r[1]-rest[0])*(x*size.x)+(r[2]-rest[1])*(y*size.y)+(r[3]-rest[2])*(z*size.z);
            reach=max(reach,d.len());
        }
        check(old.covers(r,size)==(reach<.003f));
    }
    float bias=0,damage=0;
    for(int t=1;t<=100;t++){
        float d=t*.01f;
        float b=MaterialNet::split_damage(damage,bias,d,t<40?0.f:1.f,t<40?1.f:0.f);
        check(d+b>=damage+bias-.00001f && d-b>=damage-bias-.00001f);
        check(d+std::abs(b)<=1.00001f && d>=std::abs(b)-.00001f);
        if(t==20)check(b>.19f);
        bias=b;damage=d;
    }
    check(std::abs(bias)<.00001f);
    std::printf("Contact frame: %d checks, %d failures\n",checks,failed);
    return failed!=0;
}
