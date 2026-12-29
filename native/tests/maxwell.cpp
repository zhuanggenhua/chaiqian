// g++ -std=c++20 -O3 native/tests/maxwell.cpp -o <temporary exe>
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

namespace {
constexpr V X{1,0,0},Y{0,1,0},Z{0,0,1};
void configure(SupportSweep &s,int enabled,int hz){
    s.cyclic_enabled=8;
    s.return_steel=s.microslip=true;
    // Maxwell arms are implemented for the scalar section only. Hold
    // the section law fixed in both arms of this isolated comparison.
    // section_axes.cpp exercises the shipping coupled section separately.
    s.section_axes=false;
    s.maxwell=enabled;
    s.begin_relaxation(1.f/hz);
}
// Prescribed single-axis strain. The substep at fixed displacement
// does no external work. During the instantaneous change the stress
// is affine in the stroke and its work can be integrated exactly.
bool core(int hz,int mode){
    auto s=std::make_unique<SupportSweep>();
    configure(*s,mode,hz);
    auto &a=s->viscous[0].motion;
    constexpr float k=1320;
    double work=0,error=0,stored=0;
    float old=0;
    for(int i=0;i<hz*18;i++){
        float x=i<6*hz?.01f:.01f*std::cos(1.8f*(i-6*hz)/hz);
        double loss=s->relaxation_work;
        float shift=s->relax(a,X*x,X*k).x;
        if(i==0 && shift!=0)return false;
        if(s->relaxation_work<loss)return false;
        double share=s->relaxing_share;
        work+=(.5*k*(x+old)-shift)*(x-old);
        stored=.5*k*(1-share)*x*x;
        for(V z:a.history)stored+=.25*k*share*(x-z.x)*(x-z.x);
        error=max(error,std::abs(work-stored-s->relaxation_work));
        if(i==hz){
            constexpr double tau=1/(2*3.141592653589793);
            double t0=mode==2?tau/.30:.30,t1=mode==2?tau/.27:1.10;
            double expected=k*x*share*.5*(2-std::exp(-1/t0)-std::exp(-1/t1));
            if(std::abs(shift-expected)>1.e-5)return false;
        }
        old=x;
    }
    std::printf("%dHz shear work=%g energy=%g loss=%g max_error=%.3g\n",hz,work,
                stored,s->relaxation_work,error);
    return error<1.e-6 && s->relaxation_work>0;
}
// Independent quadrature of a full bending history with reversals.
// Include both return-map slip loss and stress relaxation in the balance.
bool bend(int hz,int mode){
    auto s=std::make_unique<SupportSweep>();
    configure(*s,mode,hz);
    constexpr float k=180000,slope=12;
    float old=0,stress=0;
    double work=0,error=0;
    for(int i=0;i<hz*12;i++){
        float x=.002f*std::sin(1.8f*i/hz)+.0005f*std::sin(4.f*i/hz);
        double loss=s->relaxation_work;
        double w=.5*s->relaxing_share;
        auto &q=s->viscous[0].bend;
        double start[]={stress,q[0].x*s->keep[0],q[1].x*s->keep[1]};
        double weight[]={1-2*w,w,w};
        constexpr int samples=128;
        for(int j=0;j<samples;j++){
            double z=old+(x-old)*((j+.5)/samples);
            for(int m=0;m<3;m++){
                double e=z*old<=0 ? z : start[m]+slope*(z-old);
                double f=clamp(e,min(z,-z/12),max(z,-z/12));
                work+=k*weight[m]*f*(x-old)/samples;
            }
        }
        s->bend_fibre(0,false,x,old,stress,k,slope);
        double energy=.5*k/slope*((1-2*w)*stress*stress+w*(q[0].x*q[0].x+q[1].x*q[1].x));
        error=max(error,std::abs(work-energy-s->slip_work-s->relaxation_work));
        if(s->relaxation_work<loss)return false;
    }
    std::printf("%dHz bend work=%g slip=%g relax=%g max_error=%.3g\n",hz,work,
                s->slip_work,s->relaxation_work,error);
    return error<1.e-5 && s->relaxation_work>0 && s->slip_work>0;
}
bool free_motion(int hz,int mode){
    auto k=std::make_unique<Kernel>();
    auto &s=k->support_sweep;
    configure(s,mode,hz);
    V p[27]={{1.f/hz,0,0}};
    s.radii[1]={6.890625f,0,6.890625f};
    s.viscous[1].motion.previous=X;
    float peak=0;
    for(int t=0;t<=hz;t++){
        for(int j=0;j<2;j++){
            auto q=p+1+13*j;
            q[0]=Z;q[1]=Y;q[2]=-X;
            q[3]=V{1,2,3}+V{2,1,0}*(float(t)/hz);
            q[8]=Y*float(j*4+4);
            q[4]=q[3]+M(q)*q[8];
            q[6]=Y*.75f;
            q[5]={2,1,0};
            q[7]={10,float(j && t>0),-1};
            q[9]={};q[10]=Y*(-1.5707963f);
            q[11]={0,3,392.4f};q[12]={1,10,0};
        }
        bearings(p,2,1,true,k->sockets.data(),&s);
        s.solve(p,2,1);
        for(int j=0;j<2;j++){
            auto q=p+1+13*j;
            peak=max(peak,q[11].len()+q[12].len());
        }
    }
    std::printf("%dHz common motion resultant=%g loss=%g\n",hz,peak,s.relaxation_work);
    return peak==0 && s.relaxation_work==0;
}
struct Stats {float first=0,crest=0,late=0,residual=0; double loss=0;};
Stats response(int hz,int enabled,float speed){
    auto k=std::make_unique<Kernel>();
    auto &s=k->support_sweep;
    configure(s,enabled,hz);
    constexpr int n=16;
    constexpr float h=3.6f,m=10;
    float dt=1.f/hz;
    V p[1+13*n]={{dt,0,0}},v[n]{},x[n]{};
    float spin[n]{},turn[n]{};
    for(int j=0;j<n;j++){
        s.radii[j]={6.890625f,0,6.890625f};
        float u=(j+1.f)/n;
        v[j]=X*(u*u*speed);
        spin[j]=-speed*(2*j+1)/(h*n*n);
    }
    Stats out;
    for(int t=0;t<hz*36;t++){
        for(int j=0;j<n;j++){
            auto q=p+1+13*j;
            office::rotation(Z,turn[j],q);
            q[8]=Y*(h*(j+1));
            q[4]=q[8]+x[j];
            q[3]=q[4]-M(q)*q[8];
            q[5]=v[j];q[6]=Z*spin[j];q[7]={m,1,-1};
            q[9]={};q[10]=Z*turn[j];q[11]={0,3,4*m*9.81f};
            q[12]={1,m,(n-j)*m*9.81f};
        }
        bearings(p,n,1,true,k->sockets.data(),&s);
        s.solve(p,n,1);
        for(int j=0;j<n;j++){
            auto q=p+1+13*j;
            if(t==0)out.first+=q[11].len()+q[12].len();
            v[j]+=q[11]*(dt/m);
            spin[j]+=q[12].z*(dt/(18*m));
            x[j]+=v[j]*dt;
            turn[j]+=spin[j]*dt;
            if(!std::isfinite(x[j].len()+spin[j]))std::abort();
            if(t>=12*hz)out.late=max(out.late,v[j].len());
        }
        if(t<5*hz)out.crest=max(out.crest,x[n-1].x);
    }
    out.loss=s.relaxation_work;
    out.residual=x[n-1].x;
    return out;
}
// Probe the measured sway band at a preloaded bearing. Resolve the
// in-phase and quadrature parts over a whole number of cycles.
bool harmonic(int hz,int mode){
    auto s=std::make_unique<SupportSweep>();
    configure(*s,mode,hz);
    constexpr double pi=3.141592653589793;
    constexpr int cycles=7,seconds=25;
    constexpr double omega=2*pi*cycles/seconds;
    auto &a=s->viscous[0].motion;
    double storage=0,loss=0,dc=0;
    constexpr float offset=.006f,amplitude=.00006f;
    for(int i=-seconds*hz;i<seconds*hz;i++){
        double p=omega*i/hz;
        float value=offset+amplitude*float(std::sin(p));
        double force=value-s->relax(a,X*value,X).x;
        if(i<0)continue;
        storage+=force*std::sin(p);
        loss+=force*std::cos(p);
        dc+=force;
    }
    storage*=2./(seconds*hz*amplitude);
    loss*=2./(seconds*hz*amplitude);
    dc/=seconds*hz*offset;
    double exact=.75,imag=0;
    for(double tau:{mode==2?1/(2*pi*.30):.30,mode==2?1/(2*pi*.27):1.10}){
        double u=omega*tau;
        exact+=.125*u*u/(1+u*u);
        imag+=.125*u/(1+u*u);
    }
    std::printf("0.28Hz core static=%.5f storage=%.5f loss=%.5f\n",dc,storage,loss);
    return std::abs(storage-exact)<.003 && std::abs(loss-imag)<.003 &&
           std::abs(dc-.75)<.0001;
}
}
int main(){
    int errors=0;
    for(int hz:{90,180})for(int mode:{1,2}){
        std::printf("mode=%d ",mode);
        errors+=!core(hz,mode);
        errors+=!bend(hz,mode);
        errors+=!free_motion(hz,mode);
        errors+=!harmonic(hz,mode);
        for(float speed:{.1f,1.f,3.f}){
            auto a=response(hz,0,speed),b=response(hz,mode,speed);
            std::printf("%dHz kick=%g first_delta=%g crest=%g/%g peak12s=%g/%g "
                    "residual=%g/%g relax=%g\n",hz,speed,b.first-a.first,a.crest,b.crest,
                    a.late,b.late,a.residual,b.residual,b.loss);
            if(a.first!=b.first || std::abs(a.crest-b.crest)>.01f*a.crest ||
               !(b.late<a.late && b.loss>0 && a.loss==0))errors++;
        }
    }
    std::printf("errors=%d\n",errors);
    return int(errors!=0);
}
