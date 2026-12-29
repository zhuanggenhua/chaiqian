#pragma once

// Support.ground_contact runs before a supported bay becomes a Jolt body.
// Keep GDScript scalar arithmetic in double, vector arithmetic in float,
// and the original forward/reverse ordering, including coincident seats.
namespace office::ground {

inline V divide(V v,float s) { return {v.x/s,v.y/s,v.z/s}; }
inline bool zero(V v) { return v.x==0 && v.y==0 && v.z==0; }

struct Rotation {
    V v;
    float w;
};
inline Rotation rotation(V turn,float angle) {
    V axis=divide(turn,angle);
    return {axis*(std::sin(.5f*angle)/axis.len()),std::cos(.5f*angle)};
}

// The increment acts in world space. Match Support._rotate_world, including
// its small-angle logarithm and the original linear-turn diagnostic.
inline V rotate(V turn,V step,bool compose) {
    if(!compose || zero(turn) || zero(step))return turn+step;
    V cross=step.cross(turn);
    if(zero(cross))return turn+step;
    float a=turn.len(), b=step.len();
    if(double(a)+b<.005)return turn+(step+cross*.5f);
    auto [u,s]=rotation(step,b);
    auto [v,t]=rotation(turn,a);
    V q={s*v.x+u.x*t+u.y*v.z-u.z*v.y,
         s*v.y+u.y*t+u.z*v.x-u.x*v.z,
         s*v.z+u.z*t+u.x*v.y-u.y*v.x};
    float w=s*t-u.x*v.x-u.y*v.y-u.z*v.z;
    float inv=1.f/std::sqrt(q.dot(q)+w*w);
    q=q*inv;
    w*=inv;
    double sn=q.len();
    return q*float(sn>1.e-8?2.*std::atan2(sn,double(w))/sn:2.);
}

// Basis columns and translation, in the same convention as the office
// packet. Each penetration changes the pose seen by the very next point.
inline void publish(V *basis,V turn,V pivot,V offset) {
    float angle=turn.len();
    if(angle>.000001){
        auto [x,y,z]=divide(turn,angle);
        float c=std::cos(angle),s=std::sin(angle),d=1.f-c;
        float xy=x*y*d,xz=x*z*d,yz=y*z*d;
        basis[0]={x*x+c*(1.f-x*x),xy+z*s,xz-y*s};
        basis[1]={xy-z*s,y*y+c*(1.f-y*y),yz+x*s};
        basis[2]={xz+y*s,yz-x*s,z*z+c*(1.f-z*z)};
    }else{
        basis[0]={1,0,0};basis[1]={0,1,0};basis[2]={0,0,1};
    }
    basis[3]=pivot+offset-M(basis)*pivot;
}

struct Contact {
    V arm,impulse;
    double seat,normal,xx,zz,xz,inv;
    bool active;
};

// -67, count, compose; pivot/offset/turn/velocity/spin; pose (4);
// height/friction/levels flag, scalar low parts; local points, then
// optional packed seat heights (three per vector). No truncation.
inline void solve(V *p,int n) {
    constexpr int head=12;
    if(n==1){ p[0]={67,1,0};return; }
    if(n<=head || !(p->y>=1 && p->y<=n-head && p->y==int(p->y)))return;
    int count=int(p->y);
    bool compose=p->z!=0,levels=p[10].z!=0;
    if(n!=head+count+(levels?(count+2)/3:0))return;
    V pivot=p[1],offset=p[2],turn=p[3],velocity=p[4],spin=p[5];
    V *pose=p+6;
    const V *points=p+head;
    double height=double(p[10].x)+p[11].x;
    double friction=double(p[10].y)+p[11].y;
    Contact stack[16];
    std::vector<Contact> spill;
    if(count>16)spill.resize(count);
    Contact *c=count>16?spill.data():stack;
    // The contact arms do not change during the six velocity sweeps.
    // Assemble each normal and 2x2 tangent effective mass only once.
    for(int i=0;i<count;++i){
        auto &a=c[i];
        a.seat=height;
        if(levels){
            V row=points[count+i/3];
            a.seat=i%3==0?row.x:i%3==1?row.y:row.z;
        }
        a.arm=M(pose)*points[i]+pose[3]-pivot-offset;
        double x=a.arm.x,y=a.arm.y,z=a.arm.z;
        a.active=double(pivot.y)+offset.y+y<=a.seat+.001;
        if(!a.active)continue;
        a.normal=1.+(x*x+z*z)/18.;
        a.xx=1.+(y*y+z*z)/18.;
        a.zz=1.+(x*x+y*y)/18.;
        a.xz=-x*z/18.;
        a.inv=1./(a.xx*a.zz-a.xz*a.xz);
    }
    for(int pass=0;pass<6;++pass){
        for(int k=0;k<count;++k){
            auto &a=c[pass&1?count-k-1:k];
            if(!a.active)continue;
            V r=a.arm,last=a.impulse;
            V rel=velocity+spin.cross(r);
            double normal=max(0.,last.y-rel.y/a.normal);
            V change={0,float(normal-last.y),0};
            velocity+=change;
            spin+=divide(r.cross(change),18.f);
            rel=velocity+spin.cross(r);
            float x=last.x-float(a.zz*rel.x-a.xz*rel.z)*float(a.inv);
            float z=last.z-float(a.xx*rel.z-a.xz*rel.x)*float(a.inv);
            float radius=float(normal*friction),len=std::sqrt(x*x+z*z);
            if(len>0 && radius<len){
                x=x/len*radius;
                z=z/len*radius;
            }
            change={x-last.x,0,z-last.z};
            velocity+=change;
            spin+=divide(r.cross(change),18.f);
            a.impulse={x,float(normal),z};
        }
    }
    // Split penetration impulses use all contacts, even those initially
    // above the surface. They do not feed back into the velocity solve.
    bool moved=false;
    for(int pass=0;pass<6;++pass){
        double depth=0.;
        for(int k=0;k<count;++k){
            int i=pass&1?count-k-1:k;
            V point=M(pose)*points[i]+pose[3];
            double gap=point.y-c[i].seat;
            if(gap>=0)continue;
            V lever=(point-pivot-offset).cross({0,1,0});
            depth=max(depth,-gap);
            double d=-gap/(1.+lever.dot(lever)/18.);
            offset.y=float(offset.y+d);
            turn=rotate(turn,lever*float(d/18.),compose);
            publish(pose,turn,pivot,offset);
            moved=true;
        }
        if(depth<.0001)break;
    }
    p[2]=offset;p[3]=turn;p[4]=velocity;p[5]=spin;
    p[0]={67,float(count),float(moved)};
}
// -68: stable compaction of material corners before any Jolt rays. The
// second slot in each pair holds the projected point. No contact sorting,
// span simplification or selection by depth, even for coincident corners.
inline void candidates(V *p,int n) {
    if(n==1){p[0]={68,1,0};return;}
    bool grid=p[0].y!=0;
    int first=grid?38:13;
    if(n<first || (n-first)%2)return;
    M pose(p+1),frame(p+5);
    const V *g=p+13;
    double top=double(p[10].y)+p[11].y+.001;
    double loss=double(p[9].y)+p[12].x;
    double scale=loss!=0?1.-loss/double(p[9].z):1.;
    int out=first;
    for(int i=first;i<n;i+=2){
        V x=p[i];
        if(!grid && loss!=0)
            x.y=float(p[9].x+.5*loss+(double(x.y)-p[9].x)*scale);
        if(p[0].z!=0)x=frame*x+p[8];
        if(grid){
            double a=clamp(double(x.x)/6.5+2.,0.,4.);
            double b=clamp(double(x.z)/5.25+2.,0.,4.);
            int col=min(3,int(a)),row=min(3,int(b)),j=col+row*5;
            float u=float(a-col),v=float(b-row);
            V lo=g[j]+(g[j+1]-g[j])*u;
            V hi=g[j+5]+(g[j+6]-g[j+5])*u;
            x+=lo+(hi-lo)*v;
        }
        V point=pose*x+p[4];
        if(point.y>top || point.x<p[10].x || point.z<p[10].z ||
           point.x>p[11].x || point.z>p[11].z)continue;
        p[out++]=x;
        p[out++]=point;
    }
    p[0]={68,float((out-first)/2),float(first)};
}
} // namespace office::ground
