#pragma once
// Broad phase for disconnected material islands that still share the
// structural solver. Two driven Jolt bodies cannot see one another.
// A possible encounter promotes the affected runs BEFORE a Jolt step.
// The actual contact manifold, work and damage still belong to Jolt.
namespace air {
// Sweep the actual material, including any sparse boxes left by a recut.
// Retain Godot's position + size representation at each merge. Rounding
// an endpoint differently near a touching plane can change an island.
struct Box {
    V at,size;
    V end()const{return at+size;}
    bool solid()const{return size.x>0 && size.y>0 && size.z>0;}
    static V low(V a,V b){return {min(a.x,b.x),min(a.y,b.y),min(a.z,b.z)};}
    static V high(V a,V b){return {max(a.x,b.x),max(a.y,b.y),max(a.z,b.z)};}
    Box merge(const Box &b)const{
        V lo=low(at,b.at);
        return {lo,high(end(),b.end())-lo};
    }
    static Box world(const V *pose,const V *member){
        M frame(pose);
        V lo=frame*member[3]+pose[3],hi=lo;
        // The extremal projection of each local axis contributes its
        // own interval, including for a sheared or mirrored face.
        for(int axis=0;axis<3;axis++){
            V col=frame*member[axis];
            float size=axis==0?member[4].x:axis==1?member[4].y:member[4].z;
            V a=col*(-.5f*size),b=col*(.5f*size);
            lo+=low(a,b);hi+=high(a,b);
        }
        return {lo,hi-lo};
    }
};

// Evaluate the same material-space displacement AND tangent used by
// PlateField._grid_sample. Never read a previous slot after a transfer.
// This is the collider's orientation, so substituting a normal or using
// the draw mesh's local scale here changes the first-contact tick.
inline void projected_pose(const V *grid,V *m){
    const V point=m[3];
    double x=clamp(double(point.x)/6.5+2.,0.,4.);
    double z=clamp(double(point.z)/5.25+2.,0.,4.);
    int a=min(3,int(x)),b=min(3,int(z));
    const V *g=grid+a+5*b;
    float u=float(x-a),v=float(z-b);
    auto lerp=[](V from,V to,float t){return from+(to-from)*t;};
    auto divide=[](V q,float d){return V{q.x/d,q.y/d,q.z/d};};
    V lo=lerp(g[0],g[1],u),hi=lerp(g[5],g[6],u);
    m[3]+=lerp(lo,hi,v);
    V i=V{1,0,0}+divide(lerp(g[1]-g[0],g[6]-g[5],v),6.5f);
    V j{0,1,0},k=V{0,0,1}+divide(hi-lo,5.25f);
    if(i.x*k.z-i.z*k.x<=.001f)return;
    i=divide(i,i.len());
    j=j-i*i.dot(j);
    j=divide(j,j.len());
    k=k-i*i.dot(k)-j*j.dot(k);
    k=divide(k,k.len());
    V basis[3]={i,j,k};
    for(int n=0;n<3;n++)m[n]=M(basis)*m[n];
}

// Input [tag,slot,ticks], current and previous drive poses, displacement,
// current pivot, [spin rate, gravity, _], then 5 vectors per live shape.
// Output header, union in position/size form, then the exact -52 triples.
inline void material(V *p,int n,const V *grid=nullptr){
    if(n<17 || (n-12)%5 || !(p[0].z>0 && p[0].y>=0 && p[0].y<256))return;
    V pose[12];
    std::copy_n(p,12,pose);
    const double dt=1.0/double(pose[0].z);
    const int count=(n-12)/5;
    Box all{};
    for(int i=0;i<count;i++){
        V *m=p+12+i*5;
        if(grid && m[4].x<0){
            m[4].x=-m[4].x;
            projected_pose(grid,m);
        }
        Box now=Box::world(pose+1,m);
        Box next{now.at+pose[9],now.size};
        Box swept=now.merge(next).merge(Box::world(pose+5,m));
        double reach=(now.at+now.size*.5f-pose[10]).len()+.5*now.size.len();
        double gravity=double(pose[11].y)+pose[11].z;
        float pad=float(reach*pose[11].x*dt+gravity*dt*dt+.001);
        V d{pad,pad,pad};
        swept.at=swept.at-d;
        swept.size=swept.size+d*2.f;
        all=all.solid()?all.merge(swept):swept;
        V *r=p+3+i*3;
        r[0]={pose[0].y,0,0};r[1]=swept.at;r[2]=swept.end();
    }
    p[0]={58,float(count),0};p[1]=all.at;p[2]=all.size;
}

inline bool overlaps(V lo,V hi,V minp,V maxp) {
    return hi.x>=minp.x && hi.y>=minp.y && hi.z>=minp.z &&
           lo.x<=maxp.x && lo.y<=maxp.y && lo.z<=maxp.z;
}
inline void solve(MaterialNet const &net,V *p,int total) {
    // [slot, airborne, has lower bearing], swept min and max. Foreign
    // sites use negative addresses, never the local connectivity graph.
    if(total<1 || (total-1)%3 || net.width<1 || net.width>16) return;
    int records=(total-1)/3;
    if(!(p->z>=0 && p->z<=records)) return;
    int n=p->z?int(p->z):records;
    int root[256],idx[256];
    for(int s=0;s<256;s++){ root[s]=s;idx[s]=-1; }
    auto find=[&](int i){
        while(root[i]!=i){root[i]=root[root[i]];i=root[i];}
        return i;
    };
    for(int j=0;j<n;j++) {
        V &key=p[1+j*3];
        if(key.x<0)continue;
        if(!(key.x>=0 && key.x<16*net.width))return;
        int s=int(key.x);
        if(idx[s]>=0)return;
        idx[s]=j;
    }
    // A cracked diaphragm can surround an independent bay on three
    // sides. Its swept envelope contains the entire hole. Append runs
    // of swept member boxes for local candidates, and descend into
    // these only after the carrier pair survives the broad pass.
    int first[256]{}, end[256]{};
    for(int j=n;j<records;j++){
        float x=p[1+3*j].x;
        if(!(x>=0 && x<256 && int(x)==x) || idx[int(x)]<0)return;
        int s=int(x);
        if(!end[s])first[s]=j;
        else if(end[s]!=j)return;
        end[s]=j+1;
    }
    auto narrow=[&](int a,int b){
        if(records==n)return true;
        int sa=int(p[1+3*a].x),sb=int(p[1+3*b].x);
        bool A=end[sa]!=0,B=sb>=0 && end[sb]!=0;
        for(int i=A?first[sa]:a, ie=A?end[sa]:a+1; i<ie; ++i){
            auto l=p+2+3*i;
            if(!overlaps(l[0],l[1],p[2+3*b],p[3+3*b]))continue;
            if(!B)return true;
            for(int j=first[sb];j<end[sb];++j)
                if(overlaps(l[0],l[1],p[2+3*j],p[3+3*j]))return true;
        }
        return false;
    };
    for(int i=0;i<256;i++)if(idx[i]>=0){
        V info=p[1+idx[i]*3];
        if(info.y<=0)continue;
        auto join=[&](int b) {
            if(b>=0 && idx[b]>=0 && p[1+idx[b]*3].y>0)
                root[find(i)]=find(b);
        };
        if(info.z>0)join(i-net.width);
        for(int k=0;k<net.sizes[i%net.width];++k){
            int a=net.cell(i,k);
            if(a%4!=3 && net.bonded[net.edge(a,a+1)])join(net.slot(a+1));
            if((a&15)<12 && net.bonded[net.edge(a,a+4)])join(net.slot(a+4));
        }
    }
    // The first sweep can request the receiver set as well. All possible
    // pairs are needed here: the first broad overlap may be an empty
    // region of a chipped slab. Do not stop after that pair.
    const bool pairs=p->y>0;
    bool receiver[256]{};
    int count=0;
    for(int a=0;a<n;++a) {
        V *r=p+1+a*3;
        r->z=0;
        if(r->x<0 || r->y<=0)continue;
        for(int b=0;b<n;++b){
            if(a==b)continue;
            V *s=p+1+b*3;
            if(!overlaps(r[1],r[2],s[1],s[2]))continue;
            if(s->x>=0 && find(int(s->x))==find(int(r->x)))continue;
            if(!narrow(a,b))continue;
            if(!r->z){r->z=1; ++count;}
            if(!pairs)break;
            if(s->x>=0 && s->y<=0)receiver[int(s->x)]=true;
        }
    }
    if(pairs && count)for(int s=0;s<256;++s)
        if(receiver[s])p[1+3*idx[s]].z=-1;
    p[0]={52.f,float(count),float(n)};
}
}
