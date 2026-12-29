#pragma once
namespace office {
// Input: old/new relative frames, occupied sender corners, optional 5x5
// displacement field, then receiver pane boxes. Return indices in source
// order. Never replace the actual query: opaque members can hide a pane.
inline void window_candidates(V *p,int n) {
    if(n<9 || !(p->y>=0 && p->y<=n-9) || !(p->z==0 || p->z==25))return;
    const int points=int(p->y),grid=int(p->z),first=9+points+grid;
    if(first>n || (n-first)%2)return;
    float pad=.012f;
    if(grid){
        auto norm=[](V a){return max(std::abs(a.x),max(std::abs(a.y),std::abs(a.z)));};
        float amp=0,dx=0,dz=0;
        const V *r=p+9+points;
        for(int i=0;i<25;i++){
            amp=max(amp,norm(r[i]));
            if(i%5)dx=max(dx,norm(r[i]-r[i-1]));
            if(i>=5)dz=max(dz,norm(r[i]-r[i-5]));
        }
        // Bound ALL inverse chords, including intermediate Newton steps.
        // For |D| <= A, ||J_D|| <= L, a Newton step from an offset x
        // has offset <= (A + L |x|)/(1-L), hence <= A/(1-2L).
        // Large folds or a bad packet fall back to the unfiltered query.
        float L=dx/6.5f+dz/5.25f;
        if(!(L<.45f))return;
        pad+=amp/(1-2*L);
    }
    const M from(p+1),to(p+5);
    const V a=p[4],b=p[8];
    int count=0;
    for(int i=0;i<points;i++){
        V u=from*p[9+i]+a,v=to*p[9+i]+b;
        V lo{min(u.x,v.x)-pad,min(u.y,v.y)-pad,min(u.z,v.z)-pad};
        V hi{max(u.x,v.x)+pad,max(u.y,v.y)+pad,max(u.z,v.z)+pad};
        for(int j=first;j<n;j+=2){
            V l=p[j],h=p[j+1];
            if(lo.x>h.x||lo.y>h.y||lo.z>h.z||hi.x<l.x||hi.y<l.y||hi.z<l.z)continue;
            p[++count]={float(i),0,0};
            break;
        }
    }
    *p={float(count),0,57};
}

// Synchronous snapshot for a set of cursor or mount rays. A record holds
// world-to-local rows (stored as columns), translation, and min/max. Sort
// bays by entry so an opaque near face can cull expensive inverse warps.
// Loose fragments already have their exact collision box in this packet.
inline void candidates(V *p,int n) {
    const float limit=p[0].y;
    const bool rubble=p[0].z!=0;
    p[0]={};
    if(n<3 || (n-3)%6 || !(limit>0))return;
    const V origin=p[1],direction=p[2];
    int count=0;
    float closest=limit;
    for(int i=3;i<n;i+=6){
        const V *r=p+i;
        V a=M(r)*origin+r[3],b=M(r)*direction,lo=r[4],hi=r[5];
        float enter=0,leave=closest;
        auto clip=[&](float x,float d,float l,float h) {
            if(d==0)return l<=x&&x<=h;
            float t0=(l-x)/d,t1=(h-x)/d;
            enter=max(enter,min(t0,t1)); leave=min(leave,max(t0,t1));
            return enter<=leave;
        };
        if(!clip(a.x,b.x,lo.x,hi.x)||!clip(a.y,b.y,lo.y,hi.y)||!clip(a.z,b.z,lo.z,hi.z))continue;
        float id=float((i-3)/6);
        if(rubble){
            if(enter>=closest || (a.x>=lo.x&&a.y>=lo.y&&a.z>=lo.z&&a.x<hi.x&&a.y<hi.y&&a.z<hi.z))continue;
            closest=enter;
            p[1]={id,enter,0};p[2]=a+b*enter;
            count=1;
        }else p[++count]={id,enter,0};
    }
    if(count>1)std::sort(p+1,p+count+1,[](V a,V b){return a.y==b.y?a.x<b.x:a.y<b.y;});
    p[0].x=float(count);
}

// Invert the same blended displacement as PlateField.unproject. Two
// fixed-point steps are sufficient at small strain. Newton handles folds.
inline V unwarp(const V *r,V world){
    M dx(r),dz(r+4),dc(r+8);
    V q=world;
    for(int i=0;i<6;i++){
        float tx=min(1.f,std::abs(q.x)/6.5f),tz=min(1.f,std::abs(q.z)/5.25f);
        float x=1-tx*tx*(3-2*tx),z=1-tz*tz*(3-2*tz);
        float wx=x*(1-z),wz=z*(1-x),wc=x*z;
        V a=dx*q+r[3],b=dz*q+r[7],c=dc*q+r[11];
        V e=world-(q+a*wx+b*wz+c*wc);
        if(e.dot(e)<1.e-10f)break;
        if(i>=2){
            V u=V{1,0,0}+dx.x*wx+dz.x*wz+dc.x*wc;
            V v=V{0,1,0}+dx.y*wx+dz.y*wz+dc.y*wc;
            V w=V{0,0,1}+dx.z*wx+dz.z*wz+dc.z*wc;
            u+=(a*(1-z)+(c-b)*z)*(-6*tx*(1-tx)*std::copysign(1.f,q.x)/6.5f);
            w+=(b*(1-x)+(c-a)*x)*(-6*tz*(1-tz)*std::copysign(1.f,q.z)/5.25f);
            float det=u.dot(v.cross(w));
            if(det>=.001f)e=V{e.dot(v.cross(w)),e.dot(w.cross(u)),e.dot(u.cross(v))}*(1/det);
        }
        q+=e;
    }
    return q;
}
inline V net_unwarp(const V *r,V world){
    V q=world;
    for(int i=0;i<6;i++){
        V dx,dz;
        V e=world-q-net_sample(r,q,&dx,&dz);
        if(e.dot(e)<1.e-10f)break;
        V u=V{1,0,0}+dx,v={0,1,0},w=V{0,0,1}+dz;
        float det=u.dot(v.cross(w));
        if(i>=2&&det>.001f)e=V{e.dot(v.cross(w)),e.dot(w.cross(u)),e.dot(u.cross(v))}*(1/det);
        q+=e;
    }
    return q;
}
inline void pick(V *p,int n,bool network){
    auto inverse=network?net_unwarp:unwarp;
    float t=p->y,end=p->z;
    p->x=-1;
    if(n<(network?37:24)||!(end>t&&end-t<1000.f))return;
    float speed=p[2].len();
    if(!(speed>.00001f&&speed<2.f))return;
    V from=inverse(p+3,p[1]+p[2]*t);
    while(t<end){
        float next=min(end,t+.7f/speed);
        if(next<=t)return;
        V to=inverse(p+3,p[1]+p[2]*next);
        float closest=1,part=-1;
        V hit{},normal{};
        for(int s=network?28:15;s<n;){
            if(s+9>n||!(p[s].x>=s+9&&p[s].x<=n))return;
            int stop=int(p[s].x);
            V start[2],dir[2];
            for(int i=0;i<2;i++){
                V *f=p+s+1+i*4;
                start[i]=M(f)*from+f[3];dir[i]=M(f)*(to-from);
            }
            for(int j=s+9;j<stop;){
                auto [id,wall,count]=p[j++];
                if(!(count>=0&&count<=(stop-j)/2))return;
                V a=start[wall!=0],d=dir[wall!=0];
                for(int box=0;box<int(count);box++,j+=2){
                    V lo=p[j],hi=p[j+1];
                    float near=0,far=closest;
                    auto clip=[&](float v,float dv,float l,float h){
                        if(dv==0)return v>=l&&v<=h;
                        float x=(l-v)/dv,y=(h-v)/dv;
                        near=max(near,min(x,y));far=min(far,max(x,y));
                        return near<=far;
                    };
                    if(!clip(a.x,d.x,lo.x,hi.x)||!clip(a.y,d.y,lo.y,hi.y)||!clip(a.z,d.z,lo.z,hi.z))continue;
                    if(near==0&&a.x>lo.x&&a.x<hi.x&&a.y>lo.y&&a.y<hi.y&&a.z>lo.z&&a.z<hi.z)continue;
                    hit=a+d*near;part=p[s].y+id;closest=near;
                    V r=hit-(lo+hi)*.5f,margin=(hi-lo)*.5f-V{std::abs(r.x),std::abs(r.y),std::abs(r.z)};
                    normal=margin.x<margin.y&&margin.x<margin.z?V{std::copysign(1.f,r.x),0,0}:
                        margin.y<margin.z?V{0,std::copysign(1.f,r.y),0}:V{0,0,std::copysign(1.f,r.z)};
                }
            }
            s=stop;
        }
        if(part>=0){p[0]={part,t+(next-t)*closest,0};p[1]=hit;p[2]=normal;return;}
        from=to;t=next;
    }
}
}
