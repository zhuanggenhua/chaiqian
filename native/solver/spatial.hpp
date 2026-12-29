#pragma once
// Six-DOF XPBD, following Mueller et al. (2020), doi:10.1111/cgf.14105.
// World-space constraint impulses are returned to the owner of the pose.
// The predictor is scratch. Neither it nor a second gravity step is published.
namespace office_solver {
struct Spatial {
    struct State {
        V *q=nullptr;
        float inv=0;
        bool mobile=false;
        V dx{},dw{},linear{},angular{};
        M rot()const{return M(q);}
        V inertia(V a)const{return mobile?M(q+8)*a:a*(inv/18.f);}
        V move(V r)const{
            float a=dw.dot(dw);
            V cross=dw.cross(r);
            if(a<.0001f)return cross*(1-a/6)+dw.cross(cross)*(.5f-a/24);
            float t=std::sqrt(a);
            return cross*(std::sin(t)/t)+dw.cross(cross)*((1-std::cos(t))/a);
        }
        void predict(float dt){
            dx=q[5]*dt+q[11]*(dt*dt*inv);
            if(mobile)dx.y-=9.81f*dt*dt;
            dw=q[6]*dt+inertia(q[12])*(dt*dt);
        }
        void apply(V x,V w,V arm,float lambda){
            // Jolt and the support integrator consume this wrench about
            // their original COM. Return it at one common contact.
            linear+=x*lambda;angular+=arm*lambda;
            dx+=x*(lambda*inv);dw+=inertia(w)*lambda;
        }
    };
    // Indexed by material cell; stays put when a floor changes owner.
    MemberSway::Section section[256]{};
    struct Joint {
        int a,b;
        V anchor, gap, turn, k, kr;
        float lambda[6]{};
        bool post=false;
        float steel=0,slack=0,cover=1;
        V chord{};
        float coupling=0;
        float span=MemberSway::length;
    };
    struct Curve {
        int mid,stride;
        V point[3],set;
        float solid,lambda[2]{};
    };
    std::vector<Curve> curves;
    struct Bar {
        int a,b;
        V pin,span;
        float slack,k,yield,lambda=0;
    };
    std::vector<Bar> bars;
    State body[256]{};
    std::vector<Joint> joints;
    int frames=0,peak=0,bridges=0;
    long long projections=0;
    float dt=0;
    struct Fibre {
        float pulled=0,crushed=0,opening=0;
    };
    Fibre fibres[256]{};
    // The four quadrature points have independent crack, crush and
    // pull-out history. The condensed state above is carried through
    // changes of collision ownership, but never re-applied as a mean
    // strain to all four fibres.
    struct CrossSection {
        Fibre face[4]{};
        bool active=false;
    };
    CrossSection cross_section[256]{};
    // Static contact patch under combined axial force and bending.
    // Project onto the available compression reactions. Reallocating a
    // pressure pair spends the donor's reserve and preserves total load.
    // Only the residual couple reaches the flexural frame.
    V bearing_residual(const MaterialNet &net,int l,unsigned lanes,V *level,V arm,float reserve){
        if(!lanes || !(reserve>0) || arm.dot(arm)<1.e-10f)return arm;
        V p[16];float a[16],f[16],sum=0;int n=0;
        for(unsigned m=lanes;m;m&=m-1){
            int i=std::countr_zero(m);
            if(level[i].x<=0)continue;
            p[n]=net.piers[16*l+i];a[n]=level[i].x;sum+=a[n++];
        }
        if(n<=1)return arm;
        for(int i=0;i<n;i++)f[i]=a[i]/sum;
        for(int pass=0;pass<8;pass++){
            bool moved=false;
            for(int i=0;i<n;i++)for(int j=i+1;j<n;j++){
                V axis=p[j]-p[i];
                float d=axis.dot(axis);
                if(d<=.0001f)continue;
                float lo=max(-f[j],f[i]-a[i]*(1+reserve)/sum);
                float hi=min(f[i],a[j]*(1+reserve)/sum-f[j]);
                float transfer=clamp(arm.dot(axis)/d,lo,hi);
                if(std::abs(transfer)<1.e-7f)continue;
                f[i]-=transfer;f[j]+=transfer;arm=arm-axis*transfer;
                moved=true;
            }
            if(!moved)break;
        }
        return arm;
    }
    float area[256]{};
    float compression[256]{};
    float pressure[256]{};
    // The neutral axis already includes all surviving posts of the
    // carrier. Resolve internal load shifts there, before routing any
    // residual through the connected slab. The previous formulation
    // put the same eccentricity on both a post and its owner.
    void balance(V *level,const MaterialNet &net,int l,unsigned live,double *delta,V *packet,
                 const float *incoming,const float *demand,const V *local_first=nullptr){
        // Only imbalance of the entire connected diaphragm is an external
        // moment. A change in an internal axial reaction is not a cantilever
        // from the centre of every other unloading pier in this storey.
        while(live){
            unsigned part=live&-live,pending=part;
            while(pending){
                int i=std::countr_zero(pending);pending&=pending-1;
                for(int d:{-4,-1,1,4}){
                    int j=i+d;
                    if(j<0||j>=16||(std::abs(d)==1&&i/4!=j/4))continue;
                    if(!(live>>j&1)||(part>>j&1))continue;
                    V web=level[min(i,j)];
                    if((std::abs(d)==1?web.y:web.z)<=0)continue;
                    if(net.have_beam_frame && net.owner[i]!=net.owner[j] &&
                       !net.bonded[net.edge(l*16+i,l*16+j)])continue;
                    part|=1u<<j;pending|=1u<<j;
                }
            }
            live&=~part;
            // Project Blast's vertical reactions onto force and moment
            // equilibrium, independently in each connected diaphragm.
            // Only live seats have a compressive reserve. Keep any
            // unbalanced moment as actual bending on their carriers.
            V origin=net.piers[16*l+std::countr_zero(part)], arm[16]{},first{};
            float limit[16]{},load[16]{},support=0;
            unsigned active=0,owners=0;
            bool cut=false;
            bool eccentric=false;
            for(unsigned m=part;m;m&=m-1){
                int i=std::countr_zero(m);
                cut|=level[i].x<.999f;
                arm[i]=net.piers[16*l+i]-origin;
                arm[i].y=0;
                first+=arm[i]*float(-delta[i]);
                if(local_first && local_first[i].dot(local_first[i])>0){
                    first+=local_first[i];
                    eccentric=true;
                }
                load[i]=max(0.f,float(incoming[i]+delta[i]));
                support+=load[i];
                owners|=1u<<net.owner[i];
                if(level[i].x>0)active|=1u<<i;
            }
            if(support<=1.e-5f||(!eccentric&&(!cut||std::has_single_bit(owners))))continue;
            for(unsigned m=active;m;m&=m-1){
                int i=std::countr_zero(m);
                float capacity=level[i].x*incoming[i]/max(.0001f,demand[i]);
                limit[i]=max(load[i],capacity);
            }
            // Area-weighted least change in axial stress. Resolve the
            // two horizontal moments together. Saturated supports drop
            // from this solve, never from the physical connectivity.
            while(std::popcount(active)>1 && first.dot(first)>1.e-9f*support*support){
                V centre{};float sum=0;
                for(unsigned m=active;m;m&=m-1){
                    int i=std::countr_zero(m);
                    centre+=arm[i]*level[i].x;sum+=level[i].x;
                }
                centre=centre*(1/sum);
                float xx=0,xz=0,zz=0;
                for(unsigned m=active;m;m&=m-1){
                    int i=std::countr_zero(m);
                    V d=arm[i]-centre;
                    xx+=level[i].x*d.x*d.x;xz+=level[i].x*d.x*d.z;zz+=level[i].x*d.z*d.z;
                }
                float tr=xx+zz,det=xx*zz-xz*xz;
                if(tr<1.e-6f)break;
                V slope=det>1.e-6f*tr*tr ?
                    V{zz*first.x-xz*first.z,0,xx*first.z-xz*first.x}*(1/det): first*(1/tr);
                float change[16]{},fraction=1;
                int stop=-1;
                for(unsigned m=active;m;m&=m-1){
                    int i=std::countr_zero(m);
                    float d=change[i]=level[i].x*(arm[i]-centre).dot(slope);
                    if(d==0)continue;
                    float bound=((d>0?limit[i]:0)-load[i])/d;
                    if(bound<fraction){fraction=max(0.f,bound);stop=i;}
                }
                for(unsigned m=active;m;m&=m-1){
                    int i=std::countr_zero(m);
                    float d=change[i]*fraction;
                    delta[i]+=d;load[i]+=d;first=first-arm[i]*d;
                }
                if(stop<0)break;
                active&=~(1u<<stop);
            }
            V residual=first*(1/support);
            for(unsigned m=owners;m;m&=m-1){
                int q=std::countr_zero(m);
                packet[3+4*(l*net.width+q)]+=residual;
            }
        }
    }
    bool enabled=[]{
        auto *s=std::getenv("CQ_SPATIAL");
        return s && *s ? s[0]=='1' : selected()==blast;
    }();
    bool begin(V *p,int count){
        joints.clear();
        curves.clear();
        bars.clear();
        dt=p->x;
        bool live=false;
        for(int i=0;i<count;i++){
            V *q=p+1+13*i;
            State &s=body[i];
            s={};s.q=q;
            pressure[i]=0;
            compression[i]=0;
            if(q[12].x<=0)continue;
            s.mobile=q[7].z!=-1;
            s.inv=s.mobile?q[7].x:1/max(1.f,q[7].x);
            live|=s.inv>0;
        }
        return live;
    }
    bool linked(int a,int b)const{
        auto &x=body[a],&y=body[b];
        return x.inv>0 && y.inv>0;
    }
    // Convert the constitutive trial wrench at the ballistic predictor
    // into an XPBD residual. Plastic return and damage run once per tick,
    // outside the solver iterations. Reuse the local unloading tangent.
    void material(int a,int b,V point,V f,V torque,V k,V kr,float coupling=0){
        auto &x=body[a],&y=body[b];
        M frame=x.rot();
        V drift=Body{y.q}.speed(point)-Body{x.q}.speed(point);
        auto residual=[](V f,V k){
            return V{-f.x/k.x,-f.y/k.y,-f.z/k.z};
        };
        V gap=residual(frame.local(f),k)-frame.local(drift)*dt;
        // Section coordinates are B*rotation with Bxz=c. Torque lives
        // in the dual basis B^-T and projection uses the rows of B.
        V moment=frame.local(torque),rate=frame.local(y.q[6]-x.q[6]);
        moment.z-=coupling*moment.x;
        rate.x+=coupling*rate.z;
        V turn=residual(moment,kr)-rate*dt;
        joints.push_back({a,b,point,gap,turn,k,kr});
        joints.back().coupling=coupling;
    }
    // Across a detached column the compression face can close again.
    // Stretch is limited by the remaining bond of the longitudinal bars.
    void column(int a,int b,int id,V pin,V rest,V slip,float crush,float scale,float loss){
        auto &x=body[a],&y=body[b];
        M frame=x.rot();
        auto &history=fibres[id];
        // Shear acts in the chord frame at half span. The mean end
        // rotation is a rigid turn and must cost no shear energy.
        const auto shape=section[id];
        V middle=pin+V{0,shape.span*.5f,0};
        V gap=frame.local(Body{y.q}.relative({x.q},middle))-slip;
        // Resolve compression along the deformed chord and shear
        // relative to the average of the two end directors.
        V chord=Body{y.q}.relative({x.q},pin)+y.rot().y*shape.span;
        V turn=frame.local(frame_turn(frame,y.rot()))-rest;
        auto &cs=cross_section[id];
        // Two-point Gauss integration on each principal axis.
        // Sum A*r^2 = A*width^2/12 for either bending direction.
        const float half=shape.side*.2886751346f;
        V point=(Body{x.q}.point(middle)+Body{y.q}.point(middle))*.5f;
        float core=0,draw=0,compressed=0;
        for(int h=0;h<4;h++){
            V r{h&1?half:-half,0,h&2?half:-half};
            auto &f=cs.face[h];
            if(!cs.active){
                // Seed the cross section once on ownership transfer. On
                // subsequent steps the condensed shortening may already
                // contain plastic deformation from the other three faces.
                f=history;
                f.crushed=max(f.crushed,crush);
            }
            V arm=(frame*r+y.rot()*r)*.5f;
            V line=chord+y.rot()*r-frame*r;
            float extension=line.len()-shape.span-rest.cross(r).y;
            f.crushed=max(f.crushed,-extension-.12f);
            float axial_gap=extension+f.crushed;
            f.opening=max(f.opening,axial_gap);
            f.pulled=max(f.pulled,axial_gap-.065f);
            float confined=clamp(1-f.crushed/.43f,0.f,1.f);
            float steel=clamp(1-f.pulled/.62f,0.f,1.f);
            float cover=clamp(1-f.opening/.065f,0.f,1.f);
            float axial=.25f*2450*scale*confined;
            core+=min(confined,cover+.18f*(1-cover)*steel)*.25f;
            draw+=.25f*f.pulled;compressed+=.25f*f.crushed;
            if(axial>0)joints.push_back({a,b,point+arm,{0,axial_gap,0},{},{0,axial,0},{},{},
                true,.18f*axial*steel,f.pulled,cover,line,0,shape.span});
        }
        cs.active=true;
        history.crushed=max(history.crushed,compressed);
        history.pulled=max(history.pulled,draw);
        auto law=MemberSway::series(1050,2450*core,shape);
        float shear=law.k*scale*(1-clamp(loss,0.f,1.f));
        if(shear>0)joints.push_back({a,b,point,gap,turn,{shear,0,shear},{0,shear,0}});
    }
    void project(Joint &j,float dt2){
        auto &x=body[j.a],&y=body[j.b];
        V ra=j.anchor-x.q[4],rb=j.anchor-y.q[4];
        M R=x.rot();
        // The four axial fibres per pier have only one live direction.
        for(int h=j.post?1:0;h<(j.post?2:6);h++){
            bool angle=h>=3;
            int i=h%3;
            V n=i==0?R.x:i==1?R.y:R.z;
            if(h==3 && j.coupling!=0)n+=R.z*j.coupling;
            V stiffness=angle?j.kr:j.k;
            float k=i==0?stiffness.x:i==1?stiffness.y:stiffness.z;
            if(k<=0)continue;
            V pointA=angle?ra:ra+x.move(ra),pointB=angle?rb:rb+y.move(rb);
            V axis=n+x.move(n);
            if(j.post && h==1){
                V axis_at_end=j.chord+(y.dx-x.dx)+(pointB-rb)-(pointA-ra)
                    +(x.move(x.rot().y)+y.move(y.rot().y))*(j.span*.5f);
                if(axis_at_end.dot(axis_at_end)>1.e-6f)axis=axis_at_end.unit();
            }
            V along=angle?V{}:axis;
            V l=angle?axis:pointA.cross(axis),r=angle?axis:pointB.cross(axis);
            V error=angle?j.turn:j.gap;
            float C=i==0?error.x:i==1?error.y:error.z;
            C+=axis.dot(angle?y.dw-x.dw:y.dx-x.dx+(pointB-rb)-(pointA-ra));
            if(j.post && h==1 && C>0){
                // Cracked concrete no longer acts as an elastic tie.
                float cover=min(j.cover,clamp(1-C/.065f,0.f,1.f));
                k=k*cover+j.steel*(1-cover);
                C=clamp(C-j.slack,0.f,.065f);
            }
            float w=(angle?0:x.inv+y.inv)+l.dot(x.inertia(l))+r.dot(y.inertia(r));
            float &lambda=j.lambda[h];
            float delta=(-C*k*dt2-lambda)/(1+w*k*dt2);
            lambda+=delta;
            x.apply(along,l,angle?axis:ra.cross(axis),-delta);
            y.apply(along,r,angle?axis:rb.cross(axis),delta);
            ++projections;
        }
    }
    void project_curve(Curve &c,float dt2){
        // Difference of slip at the upper/lower interface, measured in
        // the moving middle frame. The middle director receives the
        // opposite couple, including after unequal shortening.
        State *s[]={body+c.mid-c.stride,body+c.mid,body+c.mid+c.stride};
        V arms[3];
        for(int i=0;i<3;i++)arms[i]=c.point[i]-s[i]->q[4];
        V kink=(c.point[0]-c.point[1])+(c.point[2]-c.point[1]);
        for(int h=0;h<2;h++){
            V axis=s[1]->q[h*2],n=axis+s[1]->move(axis);
            V shift=kink;
            float inv=0;
            V grad[3],angular[3];
            for(int i=0;i<3;i++){
                float m=i==1?-2:1;
                shift+=(s[i]->dx+s[i]->move(arms[i]))*m;
                grad[i]=n*m;
                angular[i]=arms[i].cross(grad[i]);
                if(i==1)angular[i]+=n.cross(kink);
                inv+=s[i]->inv*m*m+angular[i].dot(s[i]->inertia(angular[i]));
            }
            // The discrete curvature at the middle joint is kink/L^2.
            // Its energy is 1/2 EI/L^3 * kink^2. The series flexural
            // branch uses 12 EI/L^3. Do not add a mass-normalised
            // straightening spring independent of the column section.
            const auto shape=section[c.mid];
            const float slender=shape.side/shape.span;
            const float curvature_k=2450.f*slender*slender/12.f;
            float k=curvature_k*c.solid*dt2/s[1]->inv;
            // set stores lower minus upper slip, opposite to the geometric kink.
            float error=n.dot(shift)+axis.dot(c.set);
            float &lambda=c.lambda[h];
            float dl=(-error*k-lambda)/(1+inv*k);
            lambda+=dl;
            for(int i=0;i<3;i++)s[i]->apply(grad[i],angular[i],angular[i],dl);
            ++projections;
        }
    }
    void project_bar(Bar &bar,float dt2){
        auto &x=body[bar.a],&y=body[bar.b];
        V ra=bar.pin-x.q[4],rb=bar.pin-y.q[4];
        V a=ra+x.move(ra),b=rb+y.move(rb);
        V span=bar.span+(y.dx-x.dx)+(b-rb)-(a-ra);
        V normal=x.rot().y+x.move(x.rot().y);
        span=span-normal*min(0.f,span.dot(normal));
        float length=span.len();
        if(length<1.e-7f && !bar.lambda)return;
        V axis=length<1.e-7f?bar.span.unit():span*(1/length);
        V l=a.cross(axis),r=b.cross(axis);
        float w=x.inv+y.inv+l.dot(x.inertia(l))+r.dot(y.inertia(r));
        float k=bar.k*dt2;
        float dl=(-k*(length-bar.slack)-bar.lambda)/(1+w*k);
        float next=clamp(bar.lambda+dl,-bar.yield*k,0.f);
        dl=next-bar.lambda;bar.lambda=next;
        x.apply(axis,l,ra.cross(axis),-dl);
        y.apply(axis,r,rb.cross(axis),dl);
        ++projections;
    }
    void solve(int count,int width=0){
        if(joints.empty() && bars.empty())return;
        frames++; peak=max(peak,int(joints.size()));
        for(int i=0;i<count;i++)if(body[i].inv>0)body[i].predict(dt);
        float dt2=dt*dt;
        for(int pass=0;pass<6;pass++){
            for(size_t i=0;i<joints.size();i++)
                project(joints[pass%2?joints.size()-1-i:i],dt2);
            for(auto &curve:curves)project_curve(curve,dt2);
            for(auto &bar:bars)project_bar(bar,dt2);
        }
        for(auto &bar:bars)if(bar.lambda<0)++bridges;
        for(const auto &j:joints){
            if(j.post && j.cover==0 && j.lambda[1]<0)++bridges;
            if(pressure[j.b]&&j.b-j.a==width)
                compression[j.b]+=max(0.f,j.lambda[1]/dt2);
        }
        for(int i=0;i<count;i++){
            auto &s=body[i];
            if(!s.inv)continue;
            s.q[11]+=s.linear*(1/dt2);
            s.q[12]+=s.angular*(1/dt2);
        }
    }
};
}
