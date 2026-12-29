#pragma once
// Short-lived rows only. No RID or script-object references cross a step.
namespace office {
inline void rotation(V axis,float angle,V *r) {
    float c=std::cos(angle),s=std::sin(angle);
    auto rotate=[&](V v){return v*c+axis.cross(v)*s+axis*(axis.dot(v)*(1-c));};
    r[0]=rotate({1,0,0});r[1]=rotate({0,1,0});r[2]=rotate({0,0,1});
}

// Godot MultiMesh has three rows of four floats per 3D instance.
// Fill a whole batch in native memory instead of making one server call
// for each of the two legs of each exposed bar.
inline void bars(V *packet,int count,int capacity) {
    int cursor=0;
    V buffer[3072*4];
    auto segment=[&](V a,V b) {
        if(cursor==capacity)return;
        V y=b-a,mid=(a+b)*.5f;
        float length=y.len();
        if(length<.01f)return;
        V axis=y*(1/length);
        V x=std::abs(axis.z)<.98f?V{axis.y,-axis.x,0}.unit():V{0,axis.z,-axis.y}.unit();
        V z=x.cross(axis);y=axis*(length+.021f);
        V *r=buffer+cursor++*4;
        r[0]={x.x,y.x,z.x};r[1]={mid.x,x.y,y.y};
        r[2]={z.y,mid.y,x.z};r[3]={y.z,z.z,mid.z};
    };
    for(int i=0;i<count&&cursor<capacity;i++) {
        const V *r=packet+1+i*7;
        const auto [length,seed,broken]=r[6];
        float bow=clamp((length-(r[1]-r[0]).len())*.42f,.025f,.59f);
        // One record per physical fibre, with its own anchors and yield.
        {
            float skew=std::sin(seed*3.73f);
            V a=r[0],b=r[1];
            if(broken>0){
                V u=a+r[4]*(.49f+.13f*skew),v=b+r[5]*(.45f-.16f*skew);
                segment(a,u);segment(u,u+V{0,-.22f,0}+r[2]*(.24f*skew));
                segment(b,v);segment(v,v+V{0,-.31f,0}-r[3]*(.18f*skew));
            }else{
                V m=a+(b-a)*(.41f+.12f*skew)+V{0,-bow,0}+r[2]*(bow*skew*.6f);
                segment(a,m);segment(m,b);
            }
        }
    }
    std::copy_n(buffer,4*capacity,packet+1);
    packet[0].x=float(cursor);
}

// Return mapping in one angular DOF. Plastic travel belongs to the
// material, so a handoff must keep the state even when the RID changes.
inline void folds(V *p,int n,float dt) {
    for(int i=1;i<n;i+=8){
        V *r=p+i;
        auto [angle,omega,impulse]=r[0];
        auto [section,length,stroke]=r[1];
        auto [rest,travel,work]=r[2];
        V axis=r[3],pin=r[4];
        float limit=.036f+.029f*section,k=185*section;
        float e=clamp(angle-rest,-limit,limit),slip=angle-rest-e;
        rest+=slip;travel+=std::abs(slip);work+=std::abs(slip)*k*limit;
        bool failed=travel>.11f+.26f*section;
        float target=clamp(stroke/max(.001f,length),-.65f,.65f);
        float drive=std::abs(stroke)>.001f?340.f:0.f;
        omega+=impulse;
        omega+=dt*((failed?0.f:-e*k)+drive*(target-angle)-(drive+k)*omega*dt)/(1+dt*dt*drive);
        angle+=omega*dt;
        bool torn=failed||std::abs(angle)>.32f*section+.068f;
        bool changed=torn||std::abs(angle-r[5].x)>=.0006f;
        r[0]={angle,omega,float(torn)};
        r[1]={float(changed),float(failed),0};
        r[2]={rest,travel,work};
        if(changed){rotation(axis,angle,r+3); r[6]=pin-M(r+3)*pin;}
    }
}

// A new fragment receives its share of spin AND orbital angular momentum.
// Inputs are world centre, velocity, spin, dimensions and mass per part.
inline void transfer(V *p,int n) {
    M axes(p+1);
    V pivot{},velocity{},moment{},inertia{};
    float total=0;
    for(int j=4;j<n;j+=5){
        float mass=p[j+4].x;
        pivot+=p[j]*mass;velocity+=p[j+1]*mass;total+=mass;
    }
    if(total<=.01f){p[0]={};return;}
    pivot=pivot*(1/total);velocity=velocity*(1/total);
    auto polar=[](V v){return V{1,1,1}*v.dot(v)-V{v.x*v.x,v.y*v.y,v.z*v.z};};
    for(int j=4;j<n;j+=5){
        V arm=axes.local(p[j]-pivot),spin=axes.local(p[j+2]);
        V self=polar(p[j+3])*(1.f/12);
        float mass=p[j+4].x;
        inertia+=(self+polar(arm))*mass;
        moment+=(arm.cross(axes.local(p[j+1]-velocity))+V{self.x*spin.x,self.y*spin.y,self.z*spin.z})*mass;
    }
    p[0]={total,0,0}; p[1]=velocity;p[2]=pivot;
    p[3]=axes*V{moment.x/max(.001f,inertia.x),moment.y/max(.001f,inertia.y),moment.z/max(.001f,inertia.z)};
}

// Each column row contains the undeformed centre, top, bottom and
// bottom carried by the top deck. Return pole rotation and wall drift.
inline void posts(V *p,int n) {
    M rel(p+1);
    for(int i=5;i<n;i+=6){
        V centre=p[i],top=p[i+1],foot=rel*p[i+2]+p[4],slip=foot-p[i+3];
        float h=p[i+4].x;
        V d=top-foot;
        float length=d.len();
        if(!(length>.001f)){p[i+4]={};continue;}
        V y=d*(1/length);
        V x= y.y>-.99998f? V{1,0,0}-(y+V{0,1,0})*(y.x/(1+y.y)) : y.cross({0,0,1}).unit();
        V z=x.cross(y).unit();x=y.cross(z);
        p[i]=x;p[i+1]=y;p[i+2]=z;
        p[i+3]=top-M(p+i)*(centre+V{0,h*.5f,0});
        // Seat compression is less damaging than opening. The tangential
        // component acts even if the post's total length has not changed.
        float opening=max(0.f,-slip.y);
        float rack=std::sqrt(opening*opening+.44f*(slip.x*slip.x+slip.z*slip.z))+.32f*max(0.f,slip.y);
        float travel=slip.len();
        int stage=rack>.64f||travel>1.12f?3:rack>.32f?2:rack>.14f?1:0;
        // The consumer needs the engagement bit only, not the raw length.
        // The core can shorten, but does not stretch across an open
        // joint beyond the cover separation of the fibre section.
        p[i+4]={length,h-min(length,h+.065f),travel<.008f?-1.f:float(stage)};
        p[i+5]=slip;
    }
}

// Compact column kit. Unfolded endpoints are computed in material
// coordinates. Fit the top and foot using the same constitutive path as
// mode -8, then return a single conservative envelope per carrier.
inline void columns(V *p,int n) {
    for(int j=5;j<n;j+=6){
        V half{0,.5f*p[j+4].x,0};
        if(!p[j+5].x){p[j+1]=p[j]+half;p[j+3]=p[j]-half;}
        if(!p[j+5].y)p[j+2]=p[j]-half;
    }
    V lo{},hi{};
    bool first=true;
    for(int j=5;j<n;j+=6){
        V mid=p[j],dims=p[j+4];
        V row[11];
        std::copy_n(p,5,row);
        std::copy_n(p+j,6,row+5);
        posts(row,11);
        std::copy_n(row+5,6,p+j);
        float height=p[j+4].x;
        if(!(height>0))continue;
        V at=M(p+j)*(mid+V{0,.5f*p[j+4].y,0})+p[j+3];
        auto abs3=[](V v){return V{std::abs(v.x),std::abs(v.y),std::abs(v.z)};};
        V half=(abs3(p[j])*dims.y+abs3(p[j+1])*height+abs3(p[j+2])*dims.z)*.5f;
        V a=at-half,b=at+half;
        if(first){lo=a;hi=b;first=false;}
        else {
            lo={min(lo.x,a.x),min(lo.y,a.y),min(lo.z,a.z)};
            hi={max(hi.x,b.x),max(hi.y,b.y),max(hi.z,b.z)};
        }
    }
    p[1]=lo;p[2]=hi;p[0].y=float(!first);
}

// Four independent vertical tributaries. Only surplus bearing may be
// loaned laterally. Revoke a departing neighbour before the next pass.
inline void credit(V *p,int n) {
    int height=(n-3)/16;
    int start[4]={int(p[1].x),int(p[1].y),int(p[1].z),int(p[2].x)};
    float weakest=p[0].y;
    int worst=-1;
    bool changed;
    do{
        changed=false;
        for(int i=0;i<height*4;i++){
            V *r=p+3+i*4;
            int q=i%4,level=i/4;
            if(r[1].z<1 || start[q]<=level)continue;
            float cap=r[0].x;
            for(int axis:{1,2}){
                V *other=p+3+(i^axis)*4;
                if(other[1].z>=0 && start[q^axis]>level)
                    cap+=other[0].z*(axis==1?min(r[1].x,other[1].x):min(r[1].y,other[1].y));
            }
            float margin=1-min(3.f,r[0].y/max(.01f,cap));
            r[3]={margin,max(0.f,cap-r[0].y+r[2].x),1};
            if(margin<=0){start[q]=level;changed=true;}
            if(margin<weakest){worst=i;weakest=margin;}
        }
    }while(changed);
    p[0]={float(worst),weakest,0};
    p[1]={float(start[0]),float(start[1]),float(start[2])};
    p[2].x=float(start[3]);
}
}
