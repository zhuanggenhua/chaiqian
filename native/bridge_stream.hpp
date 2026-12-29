#pragma once
#include "ground_contact.hpp"

// Active reinforcement rows refer to a per-step dense set of bodies and
// anchor frames. A three-fibre bundle shares its kinematics and plate grid.
// The old -2 constitutive update remains authoritative (one call per batch).
namespace office::bridge {

inline V endpoint(const V *part, const V *body, V x) {
    if (!part[0].y && part[1].z!=0) {
        double loss=double(part[1].z)+part[2].x;
        x.y=float(part[1].x+.5*loss+(double(x.y)-part[1].x)*(1.-loss/part[1].y));
    }
    if (part[0].z) x=M(part+3)*x+part[6];
    if (part[0].y) {
        auto grid=part+7;
        double u=clamp(double(x.x)/6.5+2.,0.,4.);
        double v=clamp(double(x.z)/5.25+2.,0.,4.);
        int col=min(3,int(u)), row=min(3,int(v)), i=col+row*5;
        float t=float(u-col);
        V lo=grid[i]+(grid[i+1]-grid[i])*t;
        V hi=grid[i+5]+(grid[i+6]-grid[i+5])*t;
        x+=lo+(hi-lo)*float(v-row);
    }
    return M(body)*x+body[3];
}

struct Response { float rate, inverse; };
inline Response sample(const V *body,V x,V n) {
    double mass=double(body[11].x)+body[11].y;
    if (body[11].z) {
        V r=(x-body[4]-body[7]).cross(n);
        V v=body[5]+body[6].cross(x-(body[4]+body[7]));
        return {v.dot(n),float((1.+r.dot(r)/18.)/max(1.,mass))};
    }
    V r=(x-body[4]).cross(n);
    return {body[5].dot(n)+r.dot(body[6]),float(mass+r.dot(M(body+8)*r))};
}

inline float fold_rate(const V *part,const V *body,V rest,V n) {
    const V *fold=part+(part[0].y?32:7);
    V lever=M(fold+2)*rest+fold[5]-fold[1];
    return n.dot(M(body)*fold[0].cross(lever));
}

// Endpoint samples are Vector2 (float) in script. The implicit projection
// runs in double; round exactly once to the scalar used by Vector3*f.
inline float traction(const V *r,const V *a,const V *b,V x,V y,V n,float set,double rate_offset,double dt) {
    Response left=sample(a,x,n),right=sample(b,y,n);
    double inverse=double(left.inverse)+right.inverse;
    double strength=double(r[3].y)+r[5].y;
    if (inverse<=0 || strength<=0) return 0;
    double rate=double(right.rate)-left.rate;
    rate+=rate_offset;
    double gap=double((x-y).len())-(double(r[3].x)+r[5].x)-set;
    double yield=.16+.08*strength;
    double slip=set/(.86+1.28*strength);
    double t=clamp((slip-.65)/(1.-.65),0.,1.);
    double grip=double(r[4].y)+r[5].z;
    double bond=r[0].z ? grip*(1.+.12*slip-.77*(t*t*(3.-2.*t))) : 1.-.65*slip;
    double scale=r[0].z ? 3.5 : 1./inverse;
    double share=double(r[4].x)+r[4].z;
    double tangent=scale*(1700.*.052)*strength*share*bond/yield;
    return float(tangent*clamp((gap+rate*dt)/(1.+inverse*tangent*dt*dt),0.,yield));
}

inline void solve(Kernel &k,V *p,int n) {
    if (n==1) { *p={69,1,0}; return; }
    constexpr int stride=6;
    if (!(p->y>=1 && p->y<=(n-2)/stride && p->y==int(p->y))) return;
    const int count=int(p->y), tail=2+stride*count;
    auto address=[&](float index,int length) {
        return index>=tail && index<=n-length && index==int(index);
    };
    auto valid=[&](float index) {
        if (!address(index,7)) return false;
        V h=p[int(index)];
        return address(h.x,12) && address(index,(h.y?32:7)+(p[int(index)+2].y?6:0));
    };
    for(int i=0;i<count;++i) {
        V h=p[2+stride*i];
        if (!valid(h.x)||!valid(h.y)) return;
    }
    const double dt=double(p[0].z)+p[1].x;
    thread_local std::vector<V> mapped;
    mapped.resize(1+count*5);
    V *rest=mapped.data()+1+count*3;
    mapped[0]={-2,0,0};
    for(int i=0;i<count;++i) {
        auto r=p+2+stride*i;
        auto a=p+int(r[0].x), b=p+int(r[0].y);
        auto row=mapped.data()+1+3*i;
        if (a[2].y) rest[2*i]=r[1];
        if (b[2].y) rest[2*i+1]=r[2];
        row[0]=r[1]=endpoint(a,p+int(a->x),r[1]);
        row[1]=r[2]=endpoint(b,p+int(b->x),r[2]);
        row[2]=r[3];
    }
    k.run(mapped.data(),1+3*count);
    for(int i=0;i<count;++i) {
        auto r=p+2+stride*i;
        auto left=p+int(r[0].x),right=p+int(r[0].y);
        auto a=p+int(left->x),b=p+int(right->x);
        auto row=mapped.data()+1+3*i;
        float force=0;
        if (!row[2].x && a!=b) {
            double rate=0;
            if(left[2].y) rate-=fold_rate(left,a,rest[2*i],row[0]);
            if(right[2].y) rate+=fold_rate(right,b,rest[2*i+1],row[0]);
            force=traction(r,a,b,r[1],r[2],row[0],row[1].y,rate,dt);
        }
        r[0]=row[0];
        r[3]=row[1];
        r[4]={row[2].x,force,0};
    }
    p[0].x=69;
}

// A single live post is the common case after subdivision. Keep the
// member epoch and collider cache in Kernel::run(-18). Advance these
// tokens in the original support order, including intervals between
// rotations rejected by the existing material travel threshold.
inline void caps(Kernel &k,V *p,int n) {
    if(n==1){ *p={70,1,0}; return; }
    if((n-1)%11 || p->y!=(n-1)/11) return;
    for(int i=1;i<n;i+=11) {
        if(!(p[i].x>=1 && p[i].x<=256 && p[i].x==int(p[i].x))) return;
    }
    for(int i=1;i<n;i+=11) {
        V *r=p+i;
        float lever=r[10].z;
        double rise=0;
        if(lever!=3.f) {
            float h=r[9].x;
            V toe=r[5]-V{0,h*.5f,0};
            V chord=toe+V{0,h,0}-(M(r+1)*toe+r[4]);
            if(chord.y>0) {
                V slope=V{0,1,0}+r[2]*.5f-ground::divide(chord,chord.len())*1.5f;
                if(lever==0.f)
                    lever=std::abs(slope.x)>std::abs(slope.z)
                            ? std::copysign(1.f,slope.x) : std::copysign(2.f,slope.z);
                bool along_x=std::abs(lever)==1.f;
                rise=.5*(along_x?r[10].x:r[10].y)*(along_x?slope.x:slope.z)*(lever<0?-1.:1.);
            }
        }
        r[10]={r[0].y,r[0].z,r[0].x};
        r[0]={-18,0,0};
        k.run(r,11);
        // Column fitting uses rows 0..2 and 5..10 on return. Relative
        // frame columns 3 and 4 are no longer consumed by the caller.
        r[3]={std::abs(rise)>=.01?lever:0.f,float(rise),float(rise-float(rise))};
    }
    p[0].x=70;
}
} // namespace office::bridge
