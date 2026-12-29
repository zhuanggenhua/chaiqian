#pragma once
// Mixed-mode cohesive interface (Camanho/Davila). Positive opening and
// tangential sliding drive decohesion. Reclosing the lips only restores
// contact pressure. Bounds are in metres in the existing game material,
// not a fit to a particular collapse, building height, or failure time.
struct DiaphragmBond {
    float damage=0, advance=0;
    V traction(V jump,V velocity,V normal,float dt,float peak,float end_i,
               float end_ii,float k,float dowel,float &work) {
        float opening=jump.dot(normal);
        V active=jump-normal*min(0.f,opening);
        float d2=active.dot(active);
        float d=std::sqrt(d2);
        if(d>peak) {
            // Linear B-K mixture. G_i = K * peak * end_i / 2, hence
            // interpolation of final displacements for equal penalties.
            float t=max(0.f,opening);
            float shear=clamp(1-t*t/d2,0.f,1.f);
            float end=end_i+(end_ii-end_i)*shear;
            float next=min(1.f,end*(d-peak)/(d*(end-peak)));
            if(next>damage) {
                // Integrate 1/2 K*d^2*dDamage exactly on this ray,
                // including a step which overshoots the final opening.
                float before=peak*end/(end-damage*(end-peak));
                float after=min(d,end);
                float stiffness=k+dowel*active.y*active.y/d2;
                work+=.5f*stiffness*before*after*(next-damage);
                damage=next;
            }
            advance=max(advance,clamp((d-peak)/(end-peak),0.f,1.f));
        }
        V prediction=jump+velocity*dt;
        V closing=normal*min(0.f,prediction.dot(normal));
        // A compression cap represents local bearing. Closure is not a
        // reverse tensile displacement and never consumes fracture work.
        V trial=((prediction-closing)*(1-damage)).cap(peak);
        V result=(trial+closing.cap(peak))*(-k);
        result.y-=dowel*trial.y;
        return result;
    }
};

// Two-point quadrature of one cohesive strip. The points are ordered by
// increasing material X or Z, never by camera, force, or body ownership.
// Integrate the remaining 16 rim intervals about their actual centroid.
// For an intact edge this is the two-point Gauss-Legendre second moment.
struct DiaphragmStrip {
    DiaphragmBond ends[2]{};
    float variance=-1.f;
    static float second(float width,unsigned bits){
        if(!bits)return 0;
        if(bits==65535u)return width*width/12.f;
        int n=0,sum=0,square=0;
        for(;bits;bits&=bits-1){
            int i=std::countr_zero(bits);
            sum+=i;square+=i*i;++n;
        }
        float step=width/16.f;
        return step*step*(1.f/12.f+float(n*square-sum*sum)/(n*n));
    }
};
