#include "../kernel.hpp"
#include <cstdio>
int main(){
    // Centroid kinematics are experimental until the full office scenarios pass.
#ifdef _WIN32
    _putenv_s("CQ_LIGAMENT","1");
#else
    setenv("CQ_LIGAMENT","1",1);
#endif
    V a[13]={{1,0,0},{0,1,0},{0,0,1}},b[13]{};
    std::copy_n(a,3,b);
    int errors=0,count=0;
    for(int axis:{0,2})for(int side:{0,1})for(int width:{1,3,8,12,16}){
        V e[19]{};
        e[1]={6.5f,28,-5.25f};e[2]={1,1,1};
        e[3]=a[axis];e[4]={1,1,float((1u<<width)-1)};
        e[18]={6.5f,float(1<<side),5.25f};
        V *f=e+5+6*side;
        std::copy_n(a,3,f);
        f[3]={.25f,.125f,-.5f};
        V shift=a[2-axis]*((width-16)/32.f*(axis?6.5f:5.25f));
        // Rock about the centroid of the remaining section. Its
        // translational velocity must vanish, even on the opposite lip.
        f[4]=e[1]+shift+f[3];f[5]={.2f,-.4f,.5f};
        V pin=f[4];
        Kernel::section(e,Body{a},Body{b});
        if(e[11].len()>1.e-6f || (e[1+side]-pin).len()>1.e-6f)errors++;
        count++;
    }
    std::printf("ligament velocity %d checks, %d errors\n",count,errors);
    return errors?1:0;
}
