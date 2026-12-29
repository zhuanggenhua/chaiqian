#pragma once
// Jolt owns the dynamic deck. Its contact estimates are upper bounds for
// the reactions to kinematic bays, not independent hits. No feedback to
// the deck here: Jolt has already integrated that side of the constraint.
#include <tuple>
namespace impact {
struct Motion { V v,w; V at(V r) const { return v+w.cross(r); } };
struct Point {
    V a,b,n,wa,wb;
    float inv, cap, speed, r_mass, j=0;
    int key,slot,index;
};
inline void solve(V *p,int size) {
    if(size<8 || (size-4)%4)return;
    int count=(size-4)/4;
    float m=p[0].y;
    p[0].z=36;
    M inertia(p+1);
    // The common path has <=16 points. Do not discard contacts if the
    // body configuration changes. One receiving velocity per tile.
    Point local[16];
    Motion state[16], deck;
    std::vector<Point> spill;
    std::vector<Motion> extra;
    if(count>16) { spill.resize(count); extra.resize(count); }
    auto *c=count>16?spill.data():local;
    auto *bays=count>16?extra.data():state;
    for(int i=0;i<count;++i) {
        auto &q=c[i];
        V *r=p+4+4*i;
        q.index=i;q.key=int(r[0].x);q.speed=r[0].z;q.r_mass=r[0].y;
        q.a=r[1];q.b=r[2];q.cap=r[3].len();q.n=r[3].unit();
        V ma=q.a.cross(q.n),mb=q.b.cross(q.n);
        q.wa=inertia*ma;
        q.wb=mb*(q.r_mass/18.f);
        q.inv=1.f/max(1.e-8f,m+q.r_mass+ma.dot(q.wa)+mb.dot(q.wb));
    }
    auto key=[](const Point &q) {
        return std::tie(q.key,q.a.x,q.a.z,q.a.y,q.n.x,q.n.y,q.n.z,q.speed,q.cap);
    };
    std::sort(c,c+count,[&](const Point &a,const Point &b){return key(a)<key(b);});
    for(int i=0;i<count;i++)c[i].slot=(i && c[i].key==c[i-1].key)?c[i-1].slot:i;
    // Project the accumulated normal impulse. Negative corrections are
    // essential when one manifold unloads another through a shared lever.
    for(int pass=0;pass<(count==1?1:16);pass++) {
        float change=0;
        for(int k=0;k<count;++k) {
            auto &q=c[pass&1?count-1-k:k];
            auto &b=bays[q.slot];
            float err=q.speed-q.n.dot(deck.at(q.a)+b.at(q.b));
            float j=clamp(q.j+err*q.inv,0.f,q.cap);
            float dj=j-q.j;
            q.j=j;
            deck.v+=q.n*(m*dj);deck.w+=q.wa*dj;
            b.v+=q.n*(q.r_mass*dj);b.w+=q.wb*dj;
            change=max(change,std::abs(dj));
        }
        if(change<1.e-6f)break;
    }
    for(int i=0;i<count;i++){
        auto &q=c[i];
        p[4+q.index*4]={q.j,q.speed,q.cap};
    }
}

// One precomputed table per part list (including the authored material
// variation). Return a compact list of candidate rows in authored order.
// Mutable visibility, anchored panels and voxel state stay with the owner.
inline void spall(V *p,int n) {
    if(n<2 || (n-2)%3)return;
    float radius=p[0].y;
    double scale=p[0].z!=0?1.:.72;
    V near=p[1];
    int written=0;
    for(int k=2;k<n;k+=3) {
        auto lo=p[k],hi=p[k+1],mat=p[k+2];
        V diff=near-V{clamp(near.x,lo.x,hi.x),clamp(near.y,lo.y,hi.y),clamp(near.z,lo.z,hi.z)};
        float distance=diff.len();
        if(distance>=radius)continue;
        double f=(1.-double(distance)/radius)*scale;
        if(mat.x>f*mat.y) {
            if(f>.16)p[++written]={float((k-2)/3),0,0};
        } else p[++written]={float((k-2)/3),float(f),distance};
    }
    p[0]={-37,float(written),37};
}
}
