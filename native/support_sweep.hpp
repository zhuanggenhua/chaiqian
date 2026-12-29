#pragma once
// Implicit axial response of supports which have not yet gone to Jolt.
// The pressure in each row acts at one common point. Adjacent rows share
// one moving body, so J M^-1 J^T is tridiagonal down each column line.
// Use the same undamped spring compliance 1/(k dt^2) as Jolt SpringPart.
// Solve for the *correction* to the trial pressure after all diaphragm
// forces have arrived. No additional gravity or handoff impulse.
struct SupportSweep {
    float column_k[256]{};
    struct Row {
        V at,axis;
        float k,trial,closing,weight,budget,crush,gap,gauge,shear;
        float pivot,below,rhs;
    };
    Row rows[256];
    // Distributed Jenkins sliders (parallel elastoplastic fibres).
    // Local X/Z curvature only. The monotone backbone already includes
    // the fibres' first loading, so subtract that reversible envelope.
    // For every closed rotation path the envelope contributes zero work;
    // each slider consumes k_i * yield_i * |plastic increment|. No global
    // velocity term or sleep timer. The remainder has positive stiffness.
    struct CyclicJoint { V slip[3]{}; };
    CyclicJoint joints[256]{},struts[256]{};
    // Iwan parallel spring-sliders. A joint can oscillate around a
    // non-zero equilibrium without ever crossing the unloading envelope.
    // Sample three ranges of slip on the clamped face of the bearing.
    // A force at the yield surface consumes exactly k * limit * |dplastic|.
    // There is no dependence on elapsed time or on the building's velocity.
    struct Interface {
        float plastic[3]{};
        float force(float x,float k,double &work){
            constexpr float yield[]={.000024f,.000096f,.000384f};
            float result=0;
            for(int j=0;j<3;++j){
                float trial=x-plastic[j];
                float f=clamp(trial,-yield[j],yield[j]);
                if(f!=trial){
                    float next=x-f;
                    work+=double(k)*yield[j]*std::abs(next-plastic[j]);
                    plastic[j]=next;
                }
                result+=f;
            }
            return result*k;
        }
    } micro[256][2]{};
    bool microslip=[]{
        auto *s=std::getenv("CQ_MICRO");
        return !s || s[0]!='0';
    }();
    float micro_k[256]{};
    int cyclic_enabled=[]{
        auto *m=std::getenv("CQ_CYCLIC");
        return m && *m>='0' && *m<='8' ? *m-'0' : 8;
    }();
    bool axial_cycle=[]{
        auto *m=std::getenv("CQ_AXIAL_CYCLE");
        return !m || *m!='0';
    }();
    bool return_steel=[]{
        auto *m=std::getenv("CQ_RETURN_STEEL");
        return !m || *m!='0';
    }();
    // Generalized Maxwell solid, cf. MOOSE GeneralizedMaxwellBase.
    // Only the recoverable core is divided into equilibrium and
    // transient branches. Crack, plasticity and friction stay separate.
    struct ArmState {V history[2]{},previous{};};
    struct PointState {ArmState motion{},turn{};V bend[2]{};};
    PointState viscous[256]{};
    int maxwell=[]{
        auto *s=std::getenv("CQ_MAXWELL");
        return s && (*s=='1' || *s=='2') ? *s-'0':0;
    }();
    float relaxing_share=.25f;
    float keep[2]{1,1};
    double relaxation_work=0;
    bool relaxes() const {return maxwell && return_steel && cyclic_enabled==8;}
    void begin_relaxation(float dt){
        // Exact evolution of a Maxwell spring held for one interval.
        // Characteristic times in seconds, independent of physics Hz.
        // Mode 2 puts the two loss-modulus peaks at the measured
        // orthogonal sway frequencies. omega*tau = 1 for a Maxwell
        // arm. Same static and instantaneous stiffness as mode 1.
        constexpr float tau=.1591549431f; // 1/(2*pi)
        keep[0]=std::exp(-dt/(maxwell==2?tau/.30f:.30f));
        keep[1]=std::exp(-dt/(maxwell==2?tau/.27f:1.10f));
    }
    // Exact relaxation during a hold, followed by the instantaneous
    // strain increment. The history offset is independent of this
    // step's velocity, leaving the existing implicit tangent intact.
    V relax(ArmState &a,V x,V k){
        V result{};
        float w=.5f*relaxing_share;
        for(int j=0;j<2;j++){
            V e=a.previous-a.history[j];
            V f={k.x*e.x,k.y*e.y,k.z*e.z};
            relaxation_work+=.5*double(w)*f.dot(e)*(1.-double(keep[j])*keep[j]);
            a.history[j]+=e*(1-keep[j]);
            V z=a.history[j];
            result+=V{k.x*z.x,k.y*z.y,k.z*z.z}*w;
        }
        a.previous=x;
        return result;
    }
    // Polar second moments / area of the current bearing group. A
    // removed column cannot contribute an axial couple after a re-solve.
    V radii[256]{};
    // XZ of the same pressure centre used for radii, in material space.
    // Y stores the surviving area. An absent row has no attachment.
    V bearing_origin[256]{};
    // Unit centre of mass relative to its material pivot. Only populated
    // for single-cell diaphragms that submit an actual mass distribution.
    V gravity_arm[256]{};
    bool has_centroid[256]{};
    bool air_centroid=[]{
        const auto *s=std::getenv("CQ_AIR_CENTROID");
        return s && s[0]=='1';
    }();
    float tangent[256]{};
    V flex_k[256]{};
    bool section_axes=[]{
        auto *s=std::getenv("CQ_SECTION_AXES");
        return !s || s[0]!='0';
    }();
    bool bend_slip=[]{
        const char *s=std::getenv("CQ_BEND_SLIP");
        return s && *s=='1';
    }();
    // Same first sliding stroke as the bearing face, measured at the
    // outer fibre of a 1.8 m half-storey section.
    static constexpr float bend_limit=.000024f/1.8f;
    bool reclosure=[]{
        const char *s=std::getenv("CQ_RECLOSURE");
        return !s || *s!='0';
    }();
    // A small reversal of one moving tile is not a frame unloading
    // cycle. Project the momentum of the loaded mass along the initial
    // sway, and bracket successive nested peaks of the same footprint.
    struct Excursion {
        V axis{};
        float previous=0,peak=0,range=0,speed=0;
        float low=0,high=0;
        int reversals=0;
        bool returning=false;
        void sample(float x,float v){
            if(v==0)return;
            if(returning && x>=low && x<=high){
                previous=x;
                speed=v;
                return;
            }
            if(returning){
                returning=false;
                reversals=0;
            }
            if(speed*v<0){
                float span=std::abs(previous-peak);
                if(reversals && span>range)reversals=0;
                range=span;
                low=min(peak,previous);
                high=max(peak,previous);
                peak=previous;
                ++reversals;
                returning=reversals>=3;
            }
            previous=x;
            speed=v;
        }
    } sway;
    float footprint[256]{},tributary[256]{};
    // Standard linear solid in the clamped return path. The entire
    // preload is retained in the equilibrium arm. Branches engage at
    // zero strain relative to the *current* state, even for a leaning
    // column. They cannot jump back to the original unloaded pose.
    struct ReturnArm {
        V slide{},angle{};
        bool active=false;
        V advance(V u,V &reference,V k,float keep,double &work){
            V d=u-reference;
            V f{k.x*d.x,k.y*d.y,k.z*d.z};
            work+=.5*double(1-keep*keep)*double(f.dot(d));
            reference+=d*(1-keep);
            return f*keep;
        }
        void engage(V x,V e){
            if(active)return;
            slide=x;angle=e;active=true;
        }
    } returning[256]{};
    float retention=1;
    bool detached_mass=false;
    void cycle(const V *p,int n){
        V offset{},velocity{};
        float total=0;
        bool changed=detached_mass;
        for(int i=0;i<n;i++){
            auto q=p+1+13*i;
            float area=q[7].z==-1?q[7].y:0;
            changed|=area!=footprint[i];
            footprint[i]=area;
            float mass=area>0?q[7].x:0;
            changed|=mass!=tributary[i];
            tributary[i]=mass;
            if(!area || q[12].z<=0)continue;
            float m=q[7].x;
            offset+=(q[4]-q[8])*m;
            velocity+=q[5]*m;
            total+=m;
        }
        if(changed || total==0)sway={};
        if(total<=0){
            for(auto &arm:returning)arm.active=false;
            return;
        }
        velocity.y=0;
        if(sway.axis.dot(sway.axis)==0 && velocity.len()>total*bend_limit*1.8f/p->x)
            sway.axis=velocity.unit();
        sway.sample(sway.axis.dot(offset)/total,sway.axis.dot(velocity)/total);
        // A backward Euler Maxwell branch. The loss peak is centred on
        // the observed .27-.33 Hz sway of the office asset.
        retention=1.f/(1.f+6.28318530718f*.30f*p->x);
        if(!sway.returning)
            for(int i=0;i<n;i++)returning[i].active=false;
    }
    // K = B^T diag(kx,kz) B, B = [[1,c],[0,1]]. Unlike a scalar
    // secant along the current curvature this depends on the surviving
    // section only. The fibre loads and their Jacobians use the same B.
    struct Axes {
        float kx=0,c=0,kz=0;
        float dx=0,dz=0;
        V strain(V e)const{return {e.x+c*e.z,0,e.z};}
        V couple(V m)const{return {m.x,0,m.z+c*m.x};}
        V compliance(V m)const{
            float z=(m.z-c*m.x)/kz;
            return {m.x/kx-c*z,0,z};
        }
    } axes[256]{};
    bool local_tangent=[]{
        auto *s=std::getenv("CQ_LOCAL_TANGENT");
        // The branch derivative is experimental. A step can cross from
        // free play to loading. Use the conservative upper slope by default.
        return s && s[0]=='1';
    }();
    // 1 keeps the conservative bend tangent. 2 follows the individual
    // fibre branches. Both use the same simultaneous point and couple
    // equations. Leave the sequential solver available for A/B captures.
    int coupled=[]{
        auto *s=std::getenv("CQ_COUPLED_SWEEP");
        return s?std::clamp(std::atoi(s),0,2):1;
    }();
    bool use_axes()const{
        return section_axes && coupled==1 && cyclic_enabled==8 && return_steel && !maxwell;
    }
    bool committed_history=[]{
        const char *s=std::getenv("CQ_COMMITTED_HISTORY");
        return s && *s=='1';
    }();
    // Keep reversible trial state separate from the accepted material
    // history. The current block solve corrects the predicted Euler step
    // after all slab loads arrive. A trial crossing of a yield surface
    // must not spend slip work a second time on its way back.
    struct Trial {
        V at,displacement,angle;
        CyclicJoint strut,bend;
        Interface slide[2];
        float scale,shear;
        bool axial;
    };
    std::vector<Trial> trials;
    double committed_work=0;
    bool begin_trial(int count,int step){
        if(!committed_history || !use_axes() || step<=0 || count>step*16)return false;
        trials.resize(count);
        for(auto &t:trials)t.scale=0;
        committed_work=slip_work;
        return true;
    }
    void save_foot(int i,V at,V displacement,float scale,float shear,bool axial){
        auto &t=trials[i];
        t.at=at;t.displacement=displacement;
        t.scale=scale;t.shear=shear;t.axial=axial;
        t.strut=struts[i];
        t.slide[0]=micro[i][0];t.slide[1]=micro[i][1];
    }
    void save_bend(int i,V angle){
        auto &t=trials[i];
        t.bend=joints[i];t.angle=angle;
    }
    bool twist_loop=[]{
        auto *s=std::getenv("CQ_TWIST_LOOP");
        return !s || *s!='0';
    }();
    // Transverse strain is measured at the SAME material point on the
    // upper and lower carrier. A common rigid motion has zero Jacobian.
    int lateral=[]{
        auto *s=std::getenv("CQ_SLIP_SWEEP");
        return s?std::clamp(std::atoi(s),0,2):2;
    }();
    V lateral_axis[256][2]{};
    float shear_k[256][2]{};
    // Section is an area relative to the reference pier. Wider piers
    // already multiply the full stiffness by that area. Only a fraction
    // of this stiffness may unload plastically, even in an oversized pier.
    static float strut_share(float section,int cycle){
        return clamp(section,0.f,1.f)*(cycle==8?.85f:.65f);
    }
    void set_shear(int i, V x,V z,float k,V stroke,float section){
        lateral_axis[i][0]=x; lateral_axis[i][1]=z;
        for(int j=0;j<2;++j){
            float derivative=1;
            if(cyclic_enabled>=6 && lateral==2) {
                float f=j==0?struts[i].slip[1].x:struts[i].slip[1].z;
                float u=j==0?stroke.x:stroke.z;
                float share=strut_share(section,cyclic_enabled);
                derivative+=share*((f==u?1.f:f==0?0.f:cyclic_enabled==6?2.f:3.f)-1.f);
            }
            shear_k[i][j]=k*derivative+3*micro_k[i];
        }
    }
    double slip_work=0;
    // By default each compression fibre unloads to zero stress before
    // the gap closes, then the other face takes load.
    // Inspired by the envelope and zero-tension unloading in Concrete01.
    // Simplified secant law for game joints, not Karsan-Jirsa parameters.
    float face(float x,float &last,float &stress,float k,float slope){
        if(return_steel && cyclic_enabled==8)return return_face(x,last,stress,k,slope);
        if(x==last)return x-stress;
        float old=stress;
        float trial=old+slope*(x-last);
        if(x*last<=0)trial=x;
        stress=clamp(trial,min(x,0.f),max(x,0.f));
        // The free energy of this fibre is K stress^2/(2 slope).
        // On the compressive envelope the remaining work is plastic.
        float start=(x*last<=0)?0.f:last+(last-old)/(slope-1.f);
        if(x*last<=0 || (trial!=stress && stress!=0.f))
            slip_work+=.5*k*(1.f-1.f/slope)*max(0.f,x*x-start*start);
        last=x;
        return x-stress;
    }
    // Passive sliding of reinforcement through an unloading joint.
    // The reverse bound decreases to zero as the opening closes. The
    // trial stress + two yield surfaces follow the Steel01 return map,
    // with a closing-dependent bound in place of fixed yield force.
    // This is a local game model, not a calibrated structural material.
    float return_face(float x,float &last,float &stress,float k,float slope){
        if(x==last)return x-stress;
        // Trial ratio from the socket's reversible bending stroke
        // (1/12 of peak opening). With axial/shear fibre shares of
        // .75/.85 this never reverses the whole axial or shear force.
        constexpr float mu=1.f/12.f;
        // The force uses float arithmetic just like the existing solver.
        // Accumulate sliding work in double: differencing successive
        // squared openings otherwise loses energy on long, small steps.
        const double intercept=double(last)*slope-stress;
        const double sq=double(x)*x;
        const float trial=stress+slope*(x-last);
        const bool crossing=(last*x<=0.f);
        const float back=-mu*x;
        // Free energy k s^2/(2 slope). The trial segment is elastic.
        // On a sliding segment with s=c x, integrate k s (dx-ds/slope)
        // exactly. A zero crossing can traverse both sliding segments.
        if(crossing || (x>0 ? trial<=back : trial>=back)){
            const double begin=intercept/(double(slope)+mu);
            slip_work+=.5*k*mu*(1.+double(mu)/slope)*max(0.,begin*begin-(crossing?0.:sq));
            stress=back;
        }else stress=trial;
        if(crossing || (x>0 ? trial>=x : trial<=x)){
            const double begin=crossing?0.:intercept/(slope-1.);
            slip_work+=.5*k*(1.-1./slope)*max(0.,sq-begin*begin);
            stress=x;
        }
        last=x;
        return x-stress;
    }
    // The two opposite bearing faces carry most of the incremental
    // bending stiffness around a nonzero lean. Their Maxwell springs
    // pass through the same yielding envelope as the equilibrium arm.
    float bend_fibre(int i,bool z,float x,float &last,float &stress,float k,float slope){
        if(!relaxes())return face(x,last,stress,k,slope);
        float old=last;
        float base=return_face(x,last,stress,k*(1-relaxing_share),slope);
        float result=base;
        for(int j=0;j<2;j++){
            V &arm=viscous[i].bend[j];
            float &q=z?arm.z:arm.x;
            double before=double(q)*q;
            q*=keep[j];
            float w=.5f*relaxing_share;
            relaxation_work+=.5*double(w)*k*(before-double(q)*q)/slope;
            float start=old;
            float part=return_face(x,start,q,k*w,slope);
            result+=w*(part-base);
        }
        return result;
    }
    // Two connected columns resist sway by opposite changes in axial
    // load, even if neither section rotates relative to its neighbour.
    // Apply the unloading loop to that strain about the gravity-loaded
    // equilibrium as well. The two signs are incremental load / relief.
    // Keep the recoverable core in parallel. No absolute velocity term.
    float axial(int index,float strain,float &tangent_k){
        constexpr float share=.75f, slope=3.f;
        auto &history=struts[index].slip;
        float branch=tangent_k*share;
        float &stress=history[1].y;
        float relief=face(strain,history[0].y,stress,branch,slope);
        // The unilateral branch has a zero-force gap. On the steel
        // return surface use the conservative elastic slope for all
        // implicit rows: a reversal can re-engage within the step.
        float derivative=stress==strain?1.f:stress==0.f?0.f:slope;
        tangent_k+=branch*(derivative-1);
        return relief*branch;
    }
    // A relative floor twist translates each pier tangentially by
    // theta x r. Condense the same reversible compression struts as in
    // lateral translation: sum k_j |r_j|^2 about the surviving centroid.
    // Only attribute the available torsional stiffness to those struts.
    // A single concentric post has no orbital shear contribution.
    float torsional(int i,float angle,float scale,float section){
        auto &s=joints[i].slip;
        float polar=radii[i].x+radii[i].z;
        if(!(polar>0))return 0;
        float share=strut_share(section,cyclic_enabled);
        float slope=cyclic_enabled==6?2.f:3.f;
        float k=share*scale*min(14500.f,1050.f*polar);
        float relief=face(angle,s[0].y,s[1].y,k,slope);
        float derivative=s[1].y==angle ? 1.f : s[1].y==0.f ? 0.f : slope;
        flex_k[i].y=14500*scale+k*(derivative-1);
        return k*relief;
    }
    // Fixed fibre projection and its transpose, as in a fibre section.
    // For any closed sub-yield cycle, m.de = sum(s_i du_i) even when
    // x and z unload differently about a permanent lean.
    void section_frame(int i,V K){
        auto &a=axes[i];
        float c=K.y/K.x;
        if(a.kx>0 && c!=a.c){
            // The centroid and product of inertia can change on damage.
            // Re-express the history in the new frame at zero extra slip.
            auto &h=joints[i].slip;
            float x=h[0].x+(c-a.c)*h[0].z;
            float s=h[1].x+(c-a.c)*h[1].z;
            h[0].x=x;
            h[1].x=clamp(s,min(x,-x/12),max(x,-x/12));
            // When damage replaces this fibre, initialise its slider
            // on the virgin envelope. Do not preload the new surface.
            if(bend_slip)h[2].x=x-clamp(x,-bend_limit,bend_limit);
        }
        a={K.x,c,K.z-c*K.y};
    }
    // Parallel Jenkins slider with its virgin (already counted) envelope
    // removed. q=x-p, |q|<=L. Passive storage divided by k is
    // q^2/2 + L*|p| - min_v ((x-v)^2/2 + L*|v|) >= 0.
    // D/k=L*(|dp|+|p_old|-|p_new|) >= 0 by the triangle inequality.
    // This also makes D=0 on first loading, including large excursions.
    float bend_slider(float x,float &p,float k,float &tangent_delta){
        constexpr float L=bend_limit;
        float trial=x-p;
        float q=clamp(trial,-L,L);
        if(trial!=q){
            const float next=x-q;
            slip_work+=double(k)*L*max(0.,std::abs(double(next)-p)+
                                        std::abs(double(p))-std::abs(double(next)));
            p=next;
        }
        tangent_delta=k*(int(std::abs(trial)<L)-int(std::abs(x)<L));
        return q-clamp(x,-L,L);
    }
    V section_cycle(int i,V elastic,float backbone){
        auto &a=axes[i];
        auto &h=joints[i].slip;
        V u=a.strain(elastic);
        float kx=.99f*a.kx,kz=.99f*a.kz;
        tangent[i]=12*backbone;
        V relief={kx*return_face(u.x,h[0].x,h[1].x,kx,12),0,
                  kz*return_face(u.z,h[0].z,h[1].z,kz,12)};
        if(bend_slip){
            relief.x-=kx*bend_slider(u.x,h[2].x,kx,a.dx);
            relief.z-=kz*bend_slider(u.z,h[2].z,kz,a.dz);
        }
        return a.couple(relief);
    }
    V cyclic(int index,V elastic,float k){
        if(!cyclic_enabled || !(k>0))return {};
        if(cyclic_enabled>=4){
            auto &history=joints[index].slip;
            float slope=cyclic_enabled==4?6.f:12.f;
            float branch=k*(cyclic_enabled==4?.98f:.99f);
            tangent[index]=k*slope;
            V relief={bend_fibre(index,false,elastic.x,history[0].x,history[1].x,branch,slope),0,
                      bend_fibre(index,true,elastic.z,history[0].z,history[1].z,branch,slope)};
            // A closing face, its unloaded gap and its envelope all have
            // different slopes. Torsion sees only the elastic backbone.
            auto t=[&](float x,float stress){
                float derivative=stress==x?1.f:stress==0.f?0.f:slope;
                return k+branch*(derivative-1.f);
            };
            flex_k[index]={t(elastic.x,history[1].x),k,t(elastic.z,history[1].z)};
            return relief*branch;
        }
        // Game material, not calibrated engineering values. Thresholds
        // span first cracking to reinforced-section yield. Convert fibre
        // strain to a joint angle at the same 1.8 m extreme-fibre gauge.
        constexpr float yields[]={.0001f,.0005f,.002f};
        // 2 compares a cracked section with a shorter effective
        // lever arm to the original 1.8 m section. Both use positive
        // backbone stiffness even if every parallel branch slips.
        float gauge=cyclic_enabled>=2?.9f:1.8f;
        float branch=k*(cyclic_enabled>=2?.20f:.15f);
        V correction{};
        elastic.y=0;
        for(int i=0;i<3;i++){
            float radius=yields[i]*(3.6f/gauge);
            V &set=joints[index].slip[i];
            V trial=elastic-set;
            V restoring=trial;
            if(trial.dot(trial)>radius*radius){
                restoring=trial.cap(radius);
                V new_set=elastic-restoring;
                slip_work+=branch*radius*(new_set-set).len();
                set=new_set;
            }
            correction+=(elastic.cap(radius)-restoring)*branch;
        }
        return correction;
    }
    static float couple(const Row &a,const Row &b,const V *p) {
        auto arm=[&](const Row &r){return (r.at-p[4]).cross(r.axis);};
        return (a.axis.dot(b.axis)+arm(a).dot(arm(b))/18.f)/max(1.f,p[7].x);
    }
    static float acceleration(const Row &r,const V *p){
        auto arm=(r.at-p[4]).cross(r.axis);
        return (r.axis.dot(p[11])+arm.dot(p[12])/18.f)/max(1.f,p[7].x);
    }
    // Two tridiagonal socket solves, projected into the current
    // corotated basis. Only translate the incremental force, so a
    // detached storey cannot receive restraint from an absent neighbour.
    void transverse(V *p,int count,int step,int lane) {
        Row band[256];
        const float dt2=p->x*p->x;
        for(int i=step;i<count;++i){
            if(!(rows[i].k>0))continue;
            auto &r=band[i];
            r.at=rows[i].at;
            r.axis=lateral_axis[i][lane];
            auto top=p+1+13*i;
            auto bottom=top-13*step;
            r.pivot=1.f/(shear_k[i][lane]*dt2)+couple(r,r,top)+couple(r,r,bottom);
            r.rhs=acceleration(r,bottom)-acceleration(r,top);
            r.below=0;
            if(i>=2*step && rows[i-step].k>0){
                auto &prev=band[i-step];
                r.below=-couple(r,prev,bottom);
                float l=r.below/prev.pivot;
                r.pivot-=l*r.below;
                r.rhs-=l*prev.rhs;
            }
        }
        for(int i=count-1;i>=step;--i){
            if(!(rows[i].k>0))continue;
            auto &r=band[i];
            float correction=r.rhs/r.pivot;
            auto top=p+1+13*i;
            V f=r.axis*correction;
            Body{top}.add(r.at,f,{});
            Body{top-step*13}.add(r.at,-f,{});
            if(r.below)band[i-step].rhs-=r.below*correction;
        }
    }
    void angular(V *p,int count,int step,int lane){
        // Project the couple onto each socket's material axes. Keep
        // the neighbouring-axis dot product in the Schur complement.
        const V axes[3]={{1,0,0},{0,1,0},{0,0,1}};
        const float dt2=p->x*p->x;
        float rhs[256],pivot[256],below[256];
        V axis[256];
        auto inv=[](V *r){return 1.f/(18.f*max(1.f,r[7].x));};
        for(int i=0;i<count;++i){
            if(tangent[i]<=0)continue;
            auto top=p+1+13*i;
            auto base=i>=step ? top-step*13 : nullptr;
            bool attached=base && base[7].z==-1;
            axis[i]=attached?base[lane]:axes[lane];
            float k=flex_k[i].dot(axes[lane]);
            pivot[i]=1.f/(dt2*k)+inv(top);
            rhs[i]=-top[12].dot(axis[i])*inv(top);
            below[i]=0;
            if(!attached)continue;
            float m=inv(base);
            pivot[i]+=m;
            rhs[i]+=base[12].dot(axis[i])*m;
            if(tangent[i-step]<=0)continue;
            below[i]=-m*axis[i].dot(axis[i-step]);
            float l=below[i]/pivot[i-step];
            pivot[i]-=l*below[i];
            rhs[i]-=l*rhs[i-step];
        }
        for(int i=count-1;i>=0;--i){
            if(tangent[i]<=0)continue;
            float f=rhs[i]/pivot[i];
            V correction=axis[i]*f;
            auto top=p+1+13*i;
            top[12]+=correction;
            if(i>=step && top[7-13*step].z==-1){
                top[12-13*step]+=-correction;
                if(below[i])rhs[i-step]-=below[i]*f;
            }
        }
    }
    // Jolt PointConstraintPart effective mass extended with three
    // rotational rows. A force at a shifted seat also changes angular
    // acceleration. Solving the angular rows before the translational
    // ones misses that response. Adjacent joints share only one body,
    // so factor this as a symmetric block tridiagonal Cholesky system.
    // No ground impulse is introduced for the explicit base reaction.
    void coupled_solve(V *p,int count,int step) {
        struct Block {
            int n;
            V f[6],m[6],top[6],base[6];
            float diag[6][6],prev[6][6],v[6],inv[6];
        };
        Block band[16];
        constexpr V world[3]={{1,0,0},{0,1,0},{0,0,1}};
        const float dt2=p->x*p->x;
        for(int j=0;j<step;j++){
            int depth=0;
            for(int i=j;i<count;i+=step,++depth){
                Block &a=band[depth];
                a.n=0;
                auto &r=rows[i];
                if(!(r.k>0 || tangent[i]>0))continue;
                auto q=p+1+13*i;
                auto lower=depth && q[7-13*step].z==-1 ? q-13*step : nullptr;
                float ma=1/max(1.f,q[7].x),mb=lower ? 1/max(1.f,lower[7].x):0;
                V arm_a=r.at-q[4],arm_b=lower?r.at-lower[4]:V{};
                auto push=[&](V force,V torque,float k){
                    if(!(k>0))return;
                    int h=a.n++;
                    a.f[h]=force;a.m[h]=torque;
                    a.top[h]=arm_a.cross(force)+torque;
                    a.base[h]=arm_b.cross(force)+torque;
                    a.diag[h][h]=1.f/(dt2*k);
                };
                // Axial correction is always the first row if present.
                push(r.axis,{},r.k);
                if(r.k>0 && lateral)
                    for(int h=0;h<2;h++)push(lateral_axis[i][h],{},shear_k[i][h]);
                if(tangent[i]>0 && use_axes() && axes[i].kx>0){
                    auto b=axes[i];
                    auto basis=lower?lower:world;
                    push({},basis[0]+basis[2]*b.c,12*b.kx+b.dx);
                    push({},basis[1],tangent[i]);
                    push({},basis[2],12*b.kz+b.dz);
                }else if(tangent[i]>0)for(int h=0;h<3;h++){
                    float k=coupled==2 ? flex_k[i].dot(world[h]):tangent[i];
                    push({},lower?lower[h]:world[h],k);
                }
                auto prev=lower ? &band[depth-1]:nullptr;
                int n=prev ? prev->n:0;
                for(int h=0;h<a.n;h++){
                    auto f=a.f[h],t=a.top[h],b=a.base[h];
                    float rhs=-ma*(f.dot(q[11])+t.dot(q[12])/18.f);
                    if(lower)rhs+=mb*(f.dot(lower[11])+b.dot(lower[12])/18.f);
                    // Eliminate the shared body against the lower row.
                    for(int l=0;l<n;l++){
                        float x=-mb*(f.dot(prev->f[l])+b.dot(prev->top[l])/18.f);
                        for(int u=0;u<l;u++)x-=a.prev[h][u]*prev->diag[l][u];
                        a.prev[h][l]=x*prev->inv[l];
                        rhs-=a.prev[h][l]*prev->v[l];
                    }
                    for(int l=0;l<=h;l++){
                        float x=(ma+mb)*f.dot(a.f[l])+
                            (ma*t.dot(a.top[l])+mb*b.dot(a.base[l]))/18.f;
                        for(int u=0;u<n;u++)x-=a.prev[h][u]*a.prev[l][u];
                        for(int u=0;u<l;u++)x-=a.diag[h][u]*a.diag[l][u];
                        if(l==h){
                            a.inv[h]=1.f/std::sqrt(a.diag[h][h]+x);
                            a.v[h]=rhs*a.inv[h];
                        }else{
                            a.diag[h][l]=x*a.inv[l];
                            rhs-=a.diag[h][l]*a.v[l];
                        }
                    }
                }
            }
            while(depth){
                Block &a=band[--depth];
                if(!a.n)continue;
                int i=j+depth*step;
                auto q=p+1+13*i;
                auto lower=depth && q[7-13*step].z==-1 ? q-13*step : nullptr;
                auto &r=rows[i];
                V force{},torque{};
                for(int h=a.n-1;h>=0;--h){
                    float x=a.v[h]*a.inv[h];
                    for(int l=0;l<h;l++)a.v[l]-=a.diag[h][l]*x;
                    if(lower)for(int l=0;l<band[depth-1].n;l++)
                        band[depth-1].v[l]-=a.prev[h][l]*x;
                    if(h==0 && r.k>0)r.rhs=x;
                    force+=a.f[h]*x;torque+=a.m[h]*x;
                }
                Body{q}.add(r.at,force,torque);
                if(lower)Body{lower}.add(r.at,-force,-torque);
            }
        }
        if(committed_history)commit_trial(p,count,step);
        std::fill_n(tangent,count,0.f);
    }
    void commit_trial(V *p,int count,int step){
        if(trials.empty() || int(trials.size())!=count)return;
        const float dt2=p->x*p->x;
        slip_work=committed_work;
        for(int i=0;i<count;i++){
            const auto &t=trials[i];
            if(t.scale<=0)continue;
            V *q=p+1+13*i;
            auto base=i>=step && q[7-13*step].z==-1 ? q-13*step : nullptr;
            V linear{},angular{};
            auto correction=[&](V *node,float sign){
                float inv=sign*dt2/max(1.f,node[7].x);
                V turn=node[12]*(inv/18.f);
                angular+=turn;
                linear+=node[11]*inv+turn.cross(t.at-node[4]);
            };
            // A prescribed foundation with no row did not participate in
            // this implicit step. Its explicitly sampled face cannot slip
            // under a remote reaction before its own next displacement.
            if(rows[i].k>0 || tangent[i]>0){
                correction(q,1);
                if(base){
                    correction(base,-1);
                    linear=M(base).local(linear);
                    angular=M(base).local(angular);
                }
            }
            const V u=t.displacement+linear,e=t.angle+angular;
            const float section=q[7].y;
            struts[i]=t.strut;joints[i]=t.bend;
            if(t.axial){
                float k=2450.f*t.scale;
                axial(i,u.y,k);
            }
            section_cycle(i,e,(column_k[i]>0?column_k[i]:14500.f)*t.scale);
            tangent[i]=0;
            float ks=t.shear*t.scale*strut_share(section,cyclic_enabled);
            auto &h=struts[i].slip;
            face(u.x,h[0].x,h[1].x,ks,3);
            face(u.z,h[0].z,h[1].z,ks,3);
            if(micro_k[i]>0){
                micro[i][0]=t.slide[0];micro[i][1]=t.slide[1];
                micro[i][0].force(u.x,micro_k[i],slip_work);
                micro[i][1].force(u.z,micro_k[i],slip_work);
            }
            if(twist_loop)torsional(i,e.y,t.scale,section);
        }
        trials.clear();
    }
    void solve(V *p,int count,int step) {
        if(coupled && step>0 && count<=step*16){
            coupled_solve(p,count,step);
            for(int i=0;i<count;i++)
                if(rows[i].k>0)resolve_pressure(rows[i],rows[i].rhs,p+1+13*i);
            return;
        }
        sequential(p,count,step);
    }
    void sequential(V *p,int count,int step) {
        float dt=p->x;
        if(cyclic_enabled>=4 && local_tangent){
            for(int axis=0;axis<3;axis++)angular(p,count,step,axis);
            std::fill_n(tangent,count,0.f);
        }else if(cyclic_enabled>=4) {
            // Condense the steep unloading tangent with the same
            // backward predictor as the vertical compression rows.
            // Adjacent joints share one angular degree of freedom.
            V rhs[256];
            float pivot[256],below[256];
            for(int i=0;i<count;i++){
                auto q=p+1+13*i;
                if(tangent[i]<=0)continue;
                auto inv=[](V *b){return 1.f/(18.f*max(1.f,b[7].x));};
                float m=inv(q);
                rhs[i]=-q[12]*m;
                pivot[i]=1.f/(dt*dt*tangent[i])+m;
                below[i]=0;
                if(i<step)continue;
                auto lower=q-13*step;
                if(lower[7].z!=-1)continue;
                float n=inv(lower);
                rhs[i]+=lower[12]*n;
                pivot[i]+=n;
                if(tangent[i-step]<=0)continue;
                below[i]=-n;
                float l=-n/pivot[i-step];
                pivot[i]+=l*n;
                rhs[i]=rhs[i]-rhs[i-step]*l;
            }
            for(int i=count-1;i>=0;--i){
                if(tangent[i]<=0)continue;
                V correction=rhs[i]*(1.f/pivot[i]);
                auto q=p+1+13*i;
                q[12]+=correction;
                if(i>=step && q[7-13*step].z==-1){
                    q[12-13*step]+= -correction;
                    if(below[i])rhs[i-step]+=correction*(-below[i]);
                }
                tangent[i]=0;
            }
        }
        if(lateral){
            transverse(p,count,step,0);
            transverse(p,count,step,1);
        }
        for(int i=0;i<count;i++){
            auto &r=rows[i];
            if(!(r.k>0))continue;
            V *top=p+1+13*i;
            r.pivot=1/(r.k*dt*dt)+couple(r,r,top);
            r.rhs=-acceleration(r,top);
            r.below=0;
            if(i<step)continue;
            V *bottom=top-13*step;
            r.pivot+=couple(r,r,bottom);
            r.rhs+=acceleration(r,bottom);
            auto &prev=rows[i-step];
            if(!(prev.k>0))continue;
            r.below=-couple(r,prev,bottom);
            float l=r.below/prev.pivot;
            r.pivot-=l*r.below;
            r.rhs-=l*prev.rhs;
        }
        for(int i=count-1;i>=0;i--){
            auto &r=rows[i];
            if(!(r.k>0))continue;
            V *top=p+1+13*i;
            float correction=r.rhs/r.pivot;
            V f=r.axis*correction;
            Body{top}.add(r.at,f,{});
            if(i>=step){
                Body{top-13*step}.add(r.at,-f,{});
                if(r.below)rows[i-step].rhs-=r.below*correction;
            }
            resolve_pressure(r,correction,top);
        }
    }
    static void resolve_pressure(const Row &r,float correction,V *top) {
            float bearing=max(0.f,r.trial+correction);
            float closure=max(0.f,r.closing+correction/r.k);
            float stroke=3.6f*(.044f+.066f*top[7].y);
            float axial=.14f*bearing/max(.001f,r.weight);
            float overload=max(0.f,axial-max(.12f,r.budget));
            float crush=min(stroke,r.crush+min(closure,overload*r.weight/(.14f*r.k)));
            float stress=axial+.14f*top[8].y/(11.2f*max(.001f,r.weight));
            float demand=min(stress,.60f*r.budget)+crush/stroke*(.41f*r.budget+.04f);
            if(crush>=stroke)demand=max(demand,r.budget+.50f);
            float opening=r.gap+crush;
            float pull=clamp((opening+r.gauge-.16f)/.52f,0.f,1.f);
            float loss=clamp((r.gauge-opening-.24f)/.49f,0.f,1.f);
            top[8]={bearing,top[8].y,closure};
            top[9]={crush,demand,max({r.shear,pull,loss})};
    }
};
