#include <bit>
#include <vector>
#include "graph.hpp"
#include "stress.h"
#include "PositionBasedDynamics/XPBD.h"
static_assert(sizeof(AngLin6)==32 && alignof(AngLin6)==32);
namespace office_solver {
// Condensed response of one free lip against the opposite lip. inverse
// contains BOTH translational and rotational effective inverse masses.
// Rebuild the multiplier at the beginning of each physical timestep.
float pull(float distance,float inverse,float stiffness,float dt){
    if(distance<=1.e-6f || stiffness<=0 || inverse<=0)return 0;
    Vector3r a,b;
    float lambda=0;
    PBD::XPBD::solve_DistanceConstraint(Vector3r(distance,0,0),inverse,
        Vector3r::Zero(),0,0,stiffness,dt,lambda,a,b);
    return -lambda/(dt*dt);
}
static bool stress(const Frame& f,Result& r){
    std::vector<SolverNodeS> nodes(f.count);
    std::vector<AngLin6> v(f.count),j(f.edges);
    std::vector<SolverBond> bonds(f.edges);
    for(int i=0;i<f.count;i++){
        auto a=f.nodes[i];
        nodes[i]={{a.x,a.y,a.z},a.mass,a.mass*6.f};
        if(a.mass>0)v[i].lin.y=-1;
    }
    for(int k=0;k<f.edges;k++){
        auto e=f.bonds[k];auto a=f.nodes[e.a],b=f.nodes[e.b];
        if(b.mass==0)b={a.x,0,a.z,0};
        bonds[k]={{(a.x+b.x)*.5f,(a.y+b.y)*.5f,(a.z+b.z)*.5f},{unsigned(e.a),unsigned(e.b)}};
    }
    StressProcessor s;
    s.prepare(nodes.data(),f.count,bonds.data(),f.edges,{});
    r.iterations=s.solve(j.data(),v.data(),{});
    if(r.iterations<0)return false;
    for(int k=0;k<f.edges;k++){
        if(!std::isfinite(j[k].lin.y))return false;
        r.force[k]=j[k].lin.y;
    }
    return true;
}
// Compliant shear and axial modes of a grillage. Project along the
// vertical DOF in the local material frame, with a positive gauge so a
// signed slide is representable by the SDK's distance constraint.
// Unit gravity impulse, as in stress(). Lambda survives all sweeps of
// the implicit step. Free islands receive no fictitious grounding.
static bool project(const Frame& f,Result& r){
    float y[257]{},w[257]{};
    constexpr float dt=1.f;
    for(int i=0;i<f.count;++i)if(f.nodes[i].mass>0){
        y[i]=-1;w[i]=1/f.nodes[i].mass;
    }
    for(int it=0;it<2048;++it){
        float largest=0;
        for(int n=0;n<f.edges;n++){
            int k=it%2?f.edges-1-n:n;
            auto [a,b,area]=f.bonds[k];
            Vector3r left,right;
            float before=r.force[k];
            // Series compliance scales with tributary mass. A tiny
            // chipped-off region must not receive a whole bay's stiffness.
            const float stiffness=area*64.f/(w[a]+w[b]);
            if(!PBD::XPBD::solve_DistanceConstraint(Vector3r(2+y[a]-y[b],0,0),w[a],
                Vector3r::Zero(),w[b],2,stiffness,dt,r.force[k],left,right))return false;
            y[a]+=left.x();y[b]+=right.x();
            largest=std::max(largest,std::abs(before-r.force[k])*(w[a]+w[b]));
        }
        r.iterations=it+1;
        if(largest<.0001f)break;
    }
    for(int i=0;i<f.edges;i++)if(!std::isfinite(r.force[i]))return false;
    return r.iterations<2048;
}
bool compute(const Frame& f,Mode mode,Result& r){
    if(!f.edges||!f.count)return false;
    return mode==blast?stress(f,r):project(f,r);
}
}
