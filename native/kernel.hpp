#pragma once
#include <algorithm>
#include <unordered_map>
#include <array>
#include <vector>
#include <cmath>
#include <bit>
#include <cstring>
#include <cstdint>
#include <cstdlib>
using std::min;
using std::max;
using std::clamp;
struct V {
    float x=0,y=0,z=0;
    V operator+(V b)const{return {x+b.x,y+b.y,z+b.z};}
    V operator-(V b)const{return {x-b.x,y-b.y,z-b.z};}
    V operator-()const{return {-x,-y,-z};}
    V operator*(float s)const{return {x*s,y*s,z*s};}
    V &operator+=(V b){return *this=*this+b;}
    float dot(V b)const{return x*b.x+y*b.y+z*b.z;}
    V cross(V b)const{return {y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x};}
    float len()const{return std::sqrt(dot(*this));}
    V unit()const{return *this*(1.f/max(1.e-12f,len()));}
    V cap(float n)const{return dot(*this)>n*n?unit()*n:*this;}
};
static_assert(sizeof(V)==12);
struct M {
    V x,y,z;
    explicit M(const V*p):x(p[0]),y(p[1]),z(p[2]){}
    V operator*(V a)const{return x*a.x+y*a.y+z*a.z;}
    V local(V a)const{return {x.dot(a),y.dot(a),z.dot(a)};}
};
// Log(Rb Ra^T), expressed in the world frame. The skew part alone
// collapses to zero as the relative rotation approaches a half turn.
inline V frame_turn(M a,M b) {
    V skew=(a.x.cross(b.x)+a.y.cross(b.y)+a.z.cross(b.z))*.5f;
    float c=clamp((a.x.dot(b.x)+a.y.dot(b.y)+a.z.dot(b.z)-1.f)*.5f,-1.f,1.f);
    if(c>.99999f)return skew;
    float s=skew.len();
    if(c>0 || s>1.e-4f)return skew*(std::atan2(s,c)/max(s,1.e-12f));
    V axis=a.x+b.x;
    for(auto v:{a.y+b.y,a.z+b.z})if(v.dot(v)>axis.dot(axis))axis=v;
    if(axis.dot(skew)<0)axis=-axis;
    return axis.unit()*std::atan2(s,c);
}
#include "batch.hpp"
#include "plumes.hpp"
#include "material_net.hpp"
#include "solver/graph.hpp"
#include "air_contact.hpp"
#include "diaphragm_bond.hpp"
#include "rc_span.hpp"
#include "picking.hpp"
struct Body {
    V *p;
    M basis() const{return M(p);}
    V point(V a)const{return basis()*a+p[3];}
    // Subtract frames before multiplying by the 16-storey lever arm.
    // Two world-space points near the roof can round to the same float
    // even when the two column ends are still moving relative to one another.
    V relative(Body b,V at)const{
        return (p[0]-b.p[0])*at.x+(p[1]-b.p[1])*at.y+
               (p[2]-b.p[2])*at.z+(p[3]-b.p[3]);
    }
    V speed(V a)const{return p[5]+p[6].cross(a-p[4]);}
    void add(V a,V force,V couple){p[11]+=force;p[12]+=(a-p[4]).cross(force)+couple;}
};
#include "support_sweep.hpp"
#include "member_sway.hpp"
#include "solver/spatial.hpp"
struct Plastic {
    RcSpan span_law{};
    DiaphragmBond bond{};
    DiaphragmStrip strip{};
    V set{},slip{};
    float turn=0,travel=0,spent=0,work=0,neck=0,crush=0,bar_set=0;
    bool cracked=false,broken=false,yielded=false;
    float damage[4]{},shortened[4]{},pullout[4]{};
    float first_tip=0;
    bool split=false, contact_open=false;
    V hinge(V angle,float k,float solid) {
        V elastic=angle-set;
        float limit=.036f+.029f*solid;
        V e=elastic-elastic.cap(limit);
        set+=e; turn+=e.len();
        float loss=k*limit*e.len();
        spent+=loss; work+=loss;
        yielded=turn>.11f+.26f*solid;
        return yielded?V{}:(e-elastic)*k;
    }
};
// The buffer layout is shared with native_frame.gd. Edges are keyed by
// material index, never the transient body RID or position in a work queue.
struct Kernel {
    // Committed by gravity_net, read by subsequent elastic steps. Entries
    // are addressed by material slot, never by the transient Jolt body ID.
    struct Equilibrium {
        struct Seat { V eccentric; float load, budget, section; };
        Seat seats[256]{};
        int count=0;
        void publish(const V *packet,int rows,const float *sections) {
            count=rows;
            for(int i=0;i<rows;i++){
                const V *r=packet+1+i*4;
                float load=float(9.81*double(r[3].y));
                seats[i]={r[2].cross({0,-1,0})*max(0.f,load),load,r[3].x,sections[i]};
            }
        }
        void bind(V *packet,int rows)const{
            for(int i=0;i<min(rows,count);i++){
                V *q=packet+1+13*i;
                // Nonnegative areas are explicit standalone
                // inputs. A retired or released deck owns its own inertia.
                if(q[7].z!=-1 || q[7].y!=-1)continue;
                auto &seat=seats[i];
                q[7].y=seat.section;
                q[9]=seat.eccentric;
                q[11].y=seat.budget;
                q[12].z=seat.load;
            }
        }
    } equilibrium;
    // Read once, before dispatching the structural worker.
    bool rc_bays=[]{
        const char *mode=std::getenv("CQ_RC_BAYS");
        return !mode || mode[0]!='0';
    }();
    bool cohesive=[]{
        const char *mode=std::getenv("CQ_COHESION");
        return !mode || mode[0]!='0';
    }();
    int shear_model=[]{
        auto *mode=std::getenv("CQ_WEB_MODEL");
        return mode?std::atoi(mode):4;
    }();
    bool hanging[256]{};
    // Return one event for an actual transition, or a load that the
    // GDScript damage front can use. The constitutive solve still runs
    // on every strip, including the elastic core of a cracked panel.
    bool sparse_events=[]{
        auto *s=std::getenv("CQ_STRIP_EVENTS");
        return !s || s[0]!='0';
    }();
    uint8_t sent_rim[512]{};
    bool span_law=[]{
        auto *s=std::getenv("CQ_SPAN_LAW");
        return !s || s[0]!='0';
    }();
    bool implicit_support=[]{
        const char *mode=std::getenv("CQ_SUPPORT_SWEEP");
        return !mode || mode[0]!='0';
    }();
    bool route_load=[]{
        const char *mode=std::getenv("CQ_ROUTE_LOAD");
        return !mode || mode[0]!='0';
    }();
    bool local_release=[]{
        const char *mode=std::getenv("CQ_LOCAL_RELEASE");
        return !mode || mode[0]!='0';
    }();
    SupportSweep support_sweep{};
    // Fraction of vertical load carried by the column under each end.
    // The anchorage and the web share shear in series, independently
    // of the surface traction law. Zero preload is a free strip.
    float bearing_share[256]{};
    bool socket_failure=[]{
        const char *mode=std::getenv("CQ_SOCKET");
        return !mode || mode[0]!='0';
    }();
    bool socket_field=[]{
        const char *mode=std::getenv("CQ_SOCKET_FIELD");
        return !mode || mode[0]!='0';
    }();
    bool inner_lip=[]{
        const char *mode=std::getenv("CQ_INNER_LIP");
        return !mode || mode[0]!='0';
    }();
    bool series_anchor=[]{
        const char *mode=std::getenv("CQ_SERIES");
        return !mode || mode[0]!='0';
    }();
    struct Draw {uint64_t mesh;int64_t index;V scale;};
    std::unordered_map<uint64_t,Draw> draws;
    // One CPU shadow per live 128-slot rubble batch. Sleeping transforms
    // stay here so a moving sibling cannot overwrite the parked slot.
    struct RubblePage {
        std::array<float,128*16> words{};
        std::array<uint64_t,128> owners{};
        std::array<V,128> scales{};
        std::array<int,128> order{}, offsets{};
        int active=0;
        bool dirty=false; // final park/retirement can leave zero active rows
        void set(int i,uint64_t id,V scale){
            if(id && !owners[i]){
                offsets[i]=active;
                order[active++]=i;
            }else if(!id && owners[i]){
                int next=order[--active];
                order[offsets[i]]=next;
                offsets[next]=offsets[i];
            }
            owners[i]=id;
            scales[i]=scale;
        }
    };
    std::unordered_map<uint64_t,RubblePage> rubble_pages;
    // Written during PhysicsServer flush_queries, drained before the
    // structural jobs start. No Object*, RID or direct state escapes.
    std::vector<V> rubble_hits;
    // A slow body still participates in the Jolt solver. Only the copy
    // of its manifold to gameplay is redundant. Save the original report
    // capacity and the best hit seen from a moving counterpart this tick.
    std::unordered_map<uint64_t,int> reduced;
    struct MirroredHit {
        size_t offset;
        // Same strongest-first, lexicographic tie break as Contacts::before.
        struct Key {
            std::array<float,19> fields{};
            int64_t local_shape{},other_shape{};
            uint64_t sender{};
            auto operator<=>(const Key &) const = default;
        };
        Key hit{},strike{};
    };
    std::unordered_map<uint64_t,MirroredHit> reciprocal_hits;
    uint64_t reciprocal_count=0;
    // Only the main thread writes these, during Jolt query flush and
    // the subsequent physics tick. No Body, state or Variant survives.
    std::vector<V> deck_hits,deck_scratch;
    std::unordered_map<uint64_t,int> deck_tiles;
    // The pile publishes a parked object's identity until it wakes or
    // returns to its pool. Keep only values, never a body or direct state.
    struct BedTarget {
        V birth;
        bool grid;
        uint64_t visit=0;
        size_t offset=0;
        double sum=0;
    };
    std::unordered_map<uint64_t,BedTarget> bed_targets;
    std::vector<V> bed_hits;
    uint64_t bed_visit=0;
    // Manifold lifetime belongs to this site's released stream. A driven
    // seat can already touch something before its first released callback.
    std::unordered_map<uint64_t,bool> deck_touching;
    // Mirrors the insertion order of the gameplay pool, not the
    // nondeterministic order of Jolt's contact callbacks.
    struct LiveRock {
        uint64_t id;float reach; double age=0,quiet=0,hot=0;float mass=0;
        int reports=0;
        float still=0;
        float overburden=0;
    };
    std::vector<LiveRock> rocks;
    // Only live rubble pressed against a lower support participates. The
    // value is the mass on the opposite face, never a velocity correction.
    float bed_fraction=0;
    std::unordered_map<uint64_t,float> bed_load;
    std::unordered_map<uint64_t,float> bed_impulse_scale;
    // Filled only at the active-pool barrier, never while contact listeners
    // run. The deck and chip see the same incoming twist in either order.
    struct Incident {
        V center{},v{},w{};
        float mass=0;
        V at(V point)const{return v+w.cross(point-center);}
    };
    struct LooseState {
        V pose[4]{},v{},w{},world{};
        bool asleep=false,pending=false,external=false;
        Incident incoming{};
        void publish(float mass,float dt){
            incoming={world,v+V{0,-9.81f*dt,0},w,external?0.f:mass};
            external=false;
        }
    };
    std::unordered_map<uint64_t,LooseState> loose_states;
    const Incident *incident(uint64_t id)const{
        auto it=loose_states.find(id);
        if(it==loose_states.end()||it->second.incoming.mass<=0)return nullptr;
        return &it->second.incoming;
    }
    static float impact_speed(float raw,V axis,V a,V b,const Incident *self,const Incident *other,
                              V local_point,V other_point,float &available){
        // A penetration correction cannot provide new fracture work.
        // Compare relative point speeds, not centre speed or world height.
        if(self)a=self->at(local_point);
        if(other)b=other->at(other_point);
        float closing=max(0.f,(b-a).dot(axis));
        if(closing>=raw)return raw;
        float inverse=(self?1.f/self->mass:0.f)+(other?1.f/other->mass:0.f);
        if(inverse>0)available=min(available,closing/inverse);
        return closing;
    }
    // One pile per kernel. Static, translation-only sites can consume
    // Jolt's poses directly until a script actually needs the Node3D.
    V pile_origin{};
    bool lazy_pile=false;
    // Rendering uses scaled columns. The physics shape also needs the
    // unscaled rotation to project off-centre boxes on a cut pillar.
    struct Post {
        V axis[3],base,loaded;
        bool valid;
        V frame[4];
        float loss, epoch;
    };
    int post_epoch=0;
    Post posts[256]{};
    MaterialNet net;
    office_solver::Graph graph_solver;
    office_solver::Spatial spatial;
    int bodies=64,start=833;
    static constexpr int body_size=13, stride=14;
    std::array<Plastic,256> uprights{};
    struct BearingHinge {
        V rest{},slip{},plastic_step{};
        float work=0,damage=0,friction=0;
        float tensile[4]{};
        float shortening=0,sliding=0;
        bool attached=false;
    };
    std::array<BearingHinge,256> sockets{};
    // Endpoint histories use stable material lanes. A failed socket must
    // neither cut the floor web nor spend work on the other three feet.
    // Evaluate only after the axial sweep and all Body::speed() queries.
    void socket_response(V *data) {
        V ground[4]={{1,0,0},{0,1,0},{0,0,1},{}};
        for(int i=0;i<bodies;++i){
            V *q=data+1+body_size*i;
            if(q[7].z!=-1)continue;
            float peak=q[9].z;
            float loss[4]={peak,peak,peak,peak};
            Body top{q},bottom{i<net.width?ground:q-body_size*net.width};
            if(section_return&1){
                auto &joint=sockets[i];
                joint.attached=i>=net.width && bottom.p[7].z==-1 && mask[i] && q[7].y>0;
                joint.shortening=q[9].x;
                joint.sliding=clamp(1.f-q[7].y,0.f,1.f);
            }
            if(socket_field && mask[i] && q[7].y>0 &&
               (i<net.width || bottom.p[7].z==-1)){
                auto &hinge=sockets[i];
                V axis=bottom.basis().y;
                float lift[4]{},max_lift=0;
                peak=0;
                V centre{};
                if(hinge.plastic_step.dot(hinge.plastic_step)>0){
                    for(int k=0;k<4;++k)if(mask[i]>>k&1)
                        centre+=net.piers[net.cell(i,k)];
                    centre=centre*(1.f/std::popcount(unsigned(mask[i])));
                }
                for(int k=0;k<4;++k){
                    loss[k]=0;
                    if(!(mask[i]>>k&1))continue;
                    int id=net.cell(i,k);
                    V pin=net.piers[id];
                    // Simultaneous rigid rotation cancels. A uniform
                    // translation gives every column exactly the same gap.
                    V gap=top.relative(bottom,pin+V{0,3.6f*(id>>4),0});
                    float axial=gap.dot(axis),opening=axial+q[9].x;
                    float drift=(gap-axis*axial).len();
                    loss[k]=clamp(max({(drift-.18f)/.49f,(opening-.16f)/.52f,
                                      (-opening-.24f)/.49f}),0.f,1.f);
                    // In the lower material frame a plastic rotation
                    // stretches only the tensile side. Compression is
                    // measured above at its actual, shortened endpoint.
                    lift[k]=hinge.plastic_step.cross(pin-centre).y;
                    max_lift=max(max_lift,lift[k]);
                }
                float increment=hinge.plastic_step.len();
                for(int k=0;k<4;++k)if(mask[i]>>k&1){
                    float share=max_lift>0?max(0.f,lift[k])/max_lift:1.f;
                    hinge.tensile[k]=min(1.f,hinge.tensile[k]+increment*share);
                    loss[k]=max(loss[k],hinge.tensile[k]);
                    peak=max(peak,loss[k]);
                }
            }
            // q[9].z remains the old section result for A/B diagnostics.
            // These input-only rows are no longer used by advance().
            q[10]={loss[0],loss[1],loss[2]};
            q[6]={loss[3],peak,-3612.f};
        }
    }
    std::array<Plastic,512> beams{};
    // Extra slip at the four slab corners is carried by the material
    // graph, including the connection to the column above the crack.
    // The next solve reads the completed history, never a partially
    // updated neighbour. Damage cannot spread across a vacant seat.
    float unbraced[256]{};
    int cell(int slot,int i) const {
        if(net.live)return net.cell(slot,i);
        return (slot/4)*16+(slot&1)*2+(slot&2)*4+(i&1)+(i&2)*2;
    }
    // A patch carries the non-rigid part of the displacement in deck
    // coordinates. The rigid resultant still goes to the two Jolt bodies.
    // Never derive strain from the absolute world position of a floor.
    struct Patch {
        V deflection{},velocity{},drive{};
        float scar=0;
    };
    Patch patch[256]{};
    // Bits 0/1 are inner X/Z ligaments, 2/3 are their outer strips.
    int links[256]{};
    struct Fit { V a,b,c; bool active=false; };
    Fit fit[256]{};
    V field[256][12]{};

    // Same smoothstep field and derivative used to bend the visible slab.
    // Return one rotation and centre per shape including all voxel boxes.
    void project(V *p,int n) const {
        if(!(p->y>=0&&p->y<bodies))return;
        if(net.live){
            const auto &grid=net.grid[int(p->y)];
            for(int i=1;i<n;i+=4){
                V dx,dz;
                p[i]+=office::net_sample(grid,p[i],&dx,&dz);
                V x=V{1,0,0}+dx,z=V{0,0,1}+dz;
                if(x.cross(V{0,1,0}).dot(z)<.001f)continue;
                x=x.unit(); V y=z.cross(x).unit();z=x.cross(y);
                for(int j=i+1;j<i+4;j++)p[j]=x*p[j].x+y*p[j].y+z*p[j].z;
            }
            return;
        }
        const V *r=field[int(p->y)];
        M dx(r),dz(r+4),dc(r+8);
        for(int i=1;i<n;i+=4){
            V point=p[i];
            float tx=min(1.f,std::abs(point.x)/6.5f),tz=min(1.f,std::abs(point.z)/5.25f);
            float x=1-tx*tx*(3-2*tx),z=1-tz*tz*(3-2*tz);
            float wx=x*(1-z),wz=z*(1-x),wc=x*z;
            V a=dx*point+r[3],b=dz*point+r[7],c=dc*point+r[11];
            V u=V{1,0,0}+dx.x*wx+dz.x*wz+dc.x*wc;
            V v=V{0,1,0}+dx.y*wx+dz.y*wz+dc.y*wc;
            V w=V{0,0,1}+dx.z*wx+dz.z*wz+dc.z*wc;
            u+=(a*(1-z)+(c-b)*z)*(-6*tx*(1-tx)*std::copysign(1.f,point.x)/6.5f);
            w+=(b*(1-x)+(c-a)*x)*(-6*tz*(1-tz)*std::copysign(1.f,point.z)/5.25f);
            if(u.dot(v.cross(w))<.001f){u={1,0,0};v={0,1,0};w={0,0,1};}
            else{
                u=u.unit();v=(v-u*u.dot(v)).unit();w=u.cross(v);
            }
            p[i]=point+a*wx+b*wz+c*wc;
            for(int j=i+1;j<i+4;j++)p[j]=u*p[j].x+v*p[j].y+w*p[j].z;
        }
    }
    // Jolt rebuilds a compound for every set_shape_transform. Compare
    // the full corner displacement to the LAST SUBMITTED box, not to
    // the previous tick, so cumulative slip can never be discarded.
    struct CollisionBox {
        V axes[3]{}, at{};
        bool valid=false;
        // Prove *all* eight corners lie inside the old 3 mm error
        // budget. The triangle inequality is only an early-out bound.
        bool covers(const V *r,V size) const {
            V d=r[0]-at;
            constexpr float tol2=.003f*.003f;
            if(d.dot(d)>=tol2)return false;
            V x=(r[1]-axes[0])*(.5f*size.x);
            V y=(r[2]-axes[1])*(.5f*size.y);
            V z=(r[3]-axes[2])*(.5f*size.z);
            // Opposite corners have squared distances |d|²+|v|² ± 2 d.v
            float mean=d.dot(d)+x.dot(x)+y.dot(y)+z.dot(z);
            if(mean>=tol2)return false;
            if(mean<.25f*tol2)return true;
            for(V v:{x+y+z,x+y-z,x-y+z,x-y-z})
                if(d.dot(d)+v.dot(v)+2*std::abs(d.dot(v))>=tol2)return false;
            return true;
        }
    };
    bool exact_corners=[]{
        auto *s=std::getenv("CQ_CORNERS");
        return s && *s=='1';
    }();
    std::vector<CollisionBox> mounted[256];
    void refit(V *p,int n) {
        if(!(p->y>=0 && p->y<bodies))return;
        int slot=int(p->y), count=(n-1)/5;
        auto &last=mounted[slot];
        if(p->z<0 || int(last.size())!=count)last.assign(count,{});
        int changed=0;
        for(int i=0;i<count;i++){
            V *r=p+1+5*i;
            if(r[4].x<0)continue;
            V size=r[4];
            if(size.z<0) {
                size.z=-size.z;
                // Apply the exact same projection as kernel mode -5.
                V row[5]={{0,float(slot),0},r[0],r[1],r[2],r[3]};
                project(row,5);
                std::copy_n(row+1,4,r);
            }
            auto &prev=last[i];
            if(prev.valid && exact_corners){
                if(prev.covers(r,size))continue;
            }else if(prev.valid) {
                float travel=(r[0]-prev.at).len()+.5f*((r[1]-prev.axes[0]).len()*size.x+
                    (r[2]-prev.axes[1]).len()*size.y+(r[3]-prev.axes[2]).len()*size.z);
                if(travel<.003f) continue;
            }
            prev.valid=true;prev.at=r[0];
            std::copy_n(r+1,3,prev.axes);
            V *result=p+1+5*changed++;
            result[0]=prev.at;
            std::copy_n(prev.axes,3,result+1);
            result[4]={float(i),0,0};
        }
        p->x=float(changed);
    }
    // A compound's rest boxes remain fixed until its material changes.
    // Each run has one current material transform regardless of the number
    // of surviving voxel boxes. Expand here rather than crossing the script
    // boundary per box. The owner holds the layout, never a cached RID.
    std::vector<V> proxy_rows;
    // A moving deck submits only the immutable rest centres and the
    // physical slot index. Validate the entire edit before issuing any
    // server calls. A section cut or a non-batched fit can revoke it.
    int moving_posts(const V *p,int n){
        if(n<4 || n%3!=1 || !(p->z>0))return -1;
        int count=(n-1)/3;
        proxy_rows.resize(1+5*count);
        for(int k=0;k<count;k++){
            const V *q=p+1+3*k;
            if(!(q[0].x>=0 && q[0].x<256 && q[0].y>=0 && q[0].y<20000 && q[0].z>0 && q[2].y>0))return -1;
            const auto &post=posts[int(q[0].x)];
            if(!post.valid || post.epoch!=p->z)return -1;
            // Match the double-precision scalar math in Part.deformed_point
            // before rounding back to Godot's single-precision Vector3.
            V point=q[1];
            double scale=1.-double(post.loss)/q[2].y;
            if(post.loss!=0)point.y=float(q[2].x+.5*post.loss+(double(point.y)-q[2].x)*scale);
            V *r=proxy_rows.data()+1+5*k;
            r[0]=M(post.frame)*point+post.frame[3];
            r[1]=post.frame[0];r[2]=post.frame[1]*float(max(.01/q[0].z,scale));r[3]=post.frame[2];
            r[4]={q[0].y,0,0};
        }
        proxy_rows[0]={float(count),0,0};
        return count;
    }
    int expand_boxes(const V *p,int n){
        if(n<2 || !(p[1].x>=1 && p[1].x<20000))return -1;
        int count=int(p[1].x), requested=0;
        proxy_rows.resize(1+5*count);
        proxy_rows[0]={-12,p->y,p->z};
        int index=0;
        for(int j=2;j<n;){
            if(j+6>n || !(p[j].x>=1 && p[j].x<=count-index))return -1;
            int length=int(p[j].x);
            if(j+6+length*2>n)return -1;
            // member controls, rest y / height / plate, then 3 axes and origin
            auto meta=p[j+1];
            float loss=p[j].z;
            bool enabled=p[j].y>0;
            const V *axes=p+j+2;
            if(meta.z<=-2 && p[1].z>0){
                if(meta.z< -257)return -1;
                const auto &post=posts[int(-2-meta.z)];
                if(!post.valid || post.epoch!=p[1].z)return -2;
                enabled=true;
                axes=post.frame;
                loss=post.loss;
            }
            j+=6;
            for(int k=0;k<length;++k,++index,j+=2){
                V *r=proxy_rows.data()+1+index*5;
                if(!enabled){r[4]={-1,0,0};continue;}
                V point=p[j];
                if(loss!=0 && meta.z<=0 && meta.y>0)
                    point.y=meta.x+.5f*loss+(point.y-meta.x)*(1.f-loss/meta.y);
                r[0]=M(axes)*point+axes[3];
                std::copy_n(axes,3,r+1);
                r[4]=p[j+1];
                // Negative kind marks an axial member on its rest box.
                // Keep rotation separate from stretch when locating the center.
                if(meta.z<0 && meta.y>0 && r[4].y>0)
                    r[2]=r[2]*std::max(.01f/r[4].y,1.f-loss/meta.y);
                if(p[1].y>0 && meta.z>0)r[4].z=-r[4].z;
                ++requested;
            }
        }
        return index==count ? requested : -1;
    }
    // Texture layout consumed by facade.gdshader. Snapshot all rows in a
    // single pass, sharing the gradient used for collision refits. A row
    // contains a deck origin, three affine gradients, four fold frames
    // and four bottom rail offsets. Never alias the next frame's upload.
    static constexpr int texture_floats=64*26*4;
    std::vector<float> pixels;
    void surface_map(V *p) {
        int cols=net.live?51:26;
        pixels.resize(4*cols*bodies);
        for(int i=0;i<bodies;++i) {
            const V *in=p+1+25*i;
            float *row=pixels.data()+i*4*cols;
            auto pixel=[&](int col,V v,float w) {
                float *d=row+4*col;
                d[0]=v.x; d[1]=v.y; d[2]=v.z; d[3]=w;
            };
            auto matrix=[&](int col,const V *f){
                pixel(col,{f[0].x,f[1].x,f[2].x},f[3].x);
                pixel(col+1,{f[0].y,f[1].y,f[2].y},f[3].y);
                pixel(col+2,{f[0].z,f[1].z,f[2].z},f[3].z);
            };
            pixel(0,in[0],float(fit[i].active));
            if(net.live)for(int j=0;j<25;j++)pixel(26+j,net.grid[i][j],0);
            for(int m=0;m<3;m++)matrix(1+3*m,field[i]+4*m);
            for(int lane=0;lane<4;lane++){
                matrix(10+3*lane,in+1+4*lane);
                pixel(22+lane,in[17+2*lane],in[18+2*lane].x);
            }
        }
        std::memcpy(static_cast<void*>(p),pixels.data(),pixels.size()*sizeof(float));
    }
    void resolve_panels(V *data) {
        // Positions and Jacobians use the same affine displacement field
        // as the facade shader. All output rows are disjoint from inputs.
        for(int s=0;s<bodies;s++){
            V *pose=data+1+4*s;
            V *out=data+257+13*s;
            auto &last=fit[s];
            int link=links[s];
            if(!link){
                out[0]={0,0,float(last.active)};
                std::fill_n(field[s],12,V{});
                last={};continue;
            }
            auto rel=[&](int axis,V *dst){
                M m(pose);
                V *other=data+1+4*(s^axis);
                dst[0]=m.local(other[0])-V{1,0,0};
                dst[1]=m.local(other[1])-V{0,1,0};
                dst[2]=m.local(other[2])-V{0,0,1};
                dst[3]=m.local(other[3]-pose[3]);
            };
            // A connected path through the diagonal can hold a corner
            // after its direct edge has torn. The rim stays independent.
            bool diag=((link&1)&&(links[s^1]&2))||((link&2)&&(links[s^2]&1));
            bool x=(link&1)||(diag&&(links[s^3]&2));
            bool z=(link&2)||(diag&&(links[s^3]&1));
            float inv=1.f/(1+int(x)+int(z)+int(diag));
            V rx[4],rz[4],rd[4];
            rel(1,rx);rel(2,rz);rel(3,rd);
            for(int i=0;i<4;i++){
                out[1+i]=rx[i]*((link&4)?.5f:0.f);
                out[5+i]=rz[i]*((link&8)?.5f:0.f);
                out[9+i]=(rx[i]*float(x)+rz[i]*float(z)+rd[i]*float(diag))*inv;
            }
            V hub={0,(s/4+1)*3.6f-.17f,0};
            float reach=0;
            for(int j:{1,5,9}){
                M m(out+j);
                float slope=m.x.len()*6.5f+m.y.len()*4+m.z.len()*5.25f;
                reach=max(reach,(m*hub+out[j+3]).len()+slope);
            }
            V px=M(out+1)*(hub+V{0,0,(s&2)?10.5f:-10.5f})+out[4];
            V pz=M(out+5)*(hub+V{(s&1)?13.f:-13.f,0,0})+out[8];
            V pc=M(out+9)*hub+out[12];
            bool active=reach>.0001f;
            bool changed=last.active!=active || max({(px-last.a).len(),(pz-last.b).len(),(pc-last.c).len()})>=.04f;
            if(changed)last={px,pz,pc,active};
            if(active)std::copy_n(out+1,12,field[s]);
            else std::fill_n(field[s],12,V{});
            out[0]={float(link),active?reach:0.f,float(changed)};
        }
    }
    // Each seam keeps a material ID through removals and reordering.
    // Geometry and scale are immutable. Every input frame still supplies
    // current fractions, both fold frames, occupancy and effective mass.
    struct StripGeometry {
        V address{}, local{}, direction{}, stops{}, dimensions{};
        bool live=false;
    };
    StripGeometry strips[512]{};
    float masses[256]{};
    bool hydrate(V *edge) const {
        float encoded=-edge->x-1;
        if(!(encoded>=0 && encoded<512))return false;
        const auto &s=strips[int(encoded)];
        if(!s.live)return false;
        int left=int(s.address.x),right=int(s.address.y);
        if(!mask[left] || !mask[right])return false;
        edge[2]={edge->y,edge->z,s.dimensions.y};
        edge[4]={masses[left],masses[right],edge[1].x};
        edge[18]={s.dimensions.x,edge[1].y,s.dimensions.z};
        edge[0]=s.address;edge[1]=s.local;
        edge[3]=s.direction;edge[17]=s.stops;
        return true;
    }
    int mask[256]{};
    void begin(V *data) {
        for(int s=0;s<bodies;s++){
            V *q=data+1+s*body_size;
            masses[s]=q[12].y;
            float bits=q[12].x;
            mask[s]=bits>=1&&bits<=15?int(bits):0;
            for(int i=0;i<4;i++){
                auto &r=patch[cell(s,i)];
                if(net.live && i>=net.sizes[s%net.width])continue;
                if(mask[s]>>i&1)r.drive={};
                else r={};
            }
        }
    }
    void advance(V *data,float dt) {
        // Internal edge tractions are pairwise and accumulated from a
        // snapshot. Only genuine neighbours that still own material share load.
        for(int s=0;s<bodies;s++){
            if(!mask[s])continue;
            V *q=data+1+s*body_size;
            V mean{};
            int live=std::popcount(unsigned(mask[s]));
            for(int i=0;i<4;i++)if(mask[s]>>i&1){
                int id=cell(s,i);
                auto &r=patch[id];
                mean+=r.drive;
                for(int j=i+1;j<4;j++)if(mask[s]>>j&1){
                    int other=cell(s,j);
                    if(std::abs(other%4-id%4)+std::abs(other/4-id/4)!=1)continue;
                    auto &o=patch[other];
                    float k=350*(1-.74f*max(r.scar,o.scar));
                    // Pairwise damage scales both reactions by the
                    // surviving cross section. A severed web transmits
                    // nothing even when both cells still share a body.
                    if(net.intra_active)k*=1.f-net.missing[net.edge(id,other)]*(1.f/16.f);
                    V shear=(o.deflection-r.deflection+(o.velocity-r.velocity)*dt)*k;
                    r.drive+=shear; o.drive+=-shear;
                }
            }
            mean=mean*(1.f/live);
            float peak=0,tilt=0;
            int index=-1;
            V centroid{},vbar{};
            for(int i=0;i<4;i++)if(mask[s]>>i&1){
                int id=cell(s,i);
                auto &r=patch[id];
                float k=545*(1-.76f*r.scar);
                r.velocity=(r.velocity+(r.drive-mean-r.deflection*k)*dt)*(1/(1+dt*dt*k));
                r.deflection+=r.velocity*dt;
                centroid+=r.deflection;vbar+=r.velocity;
            }
            for(int i=0;i<4;i++)if(mask[s]>>i&1){
                int id=cell(s,i);
                auto &r=patch[id];
                r.deflection+=centroid*(-1.f/live);
                r.velocity+=vbar*(-1.f/live);
                float excursion=r.deflection.len();
                if(excursion>.055f){
                    float strain=(excursion-.055f)*(.9f+unbraced[id]);
                    r.scar=max(r.scar,min(1.f,strain*2.7f));
                }
                if(excursion>.45f){
                    // Plastic return at exhausted travel absorbs outward
                    // work. Internal energy cannot grow after a free cut.
                    V axis=r.deflection.unit();
                    r.velocity+=axis*(-max(0.f,axis.dot(r.velocity)));
                    r.deflection=axis*.45f;
                }
                float movement=r.deflection.y;
                if(std::abs(movement)>std::abs(peak)){
                    peak=movement;index=id;tilt=r.scar;
                }
            }
            q[7]={float(index),peak,tilt};
        }
    }
    // The individual post pass predicts an isolated pair. Back-substitute
    // the simultaneous joint reactions along each live line, so a rocking
    // impulse can cross several floors in one tick. Work in world space
    // about shared points, never rotate a deck to a prescribed pose.
    struct SectionLoad {
        V point,force,couple,extra;
        float axial,lateral;
    };
    SectionLoad transmitted[256]{};
    bool suspended_span[256]{},developed[256]{};
    void couple(V *p,int rows,float dt) {
        // Sweep both ways. A broken link is an open boundary, even while
        // script-side island retirement is waiting for a voxel job.
        for(int pass=0;pass<2;pass++)for(int j=0;j<rows;j++){
            V *e=p+start+(pass?rows-1-j:j)*stride;
            if(!(e[13].x>=1 && e[13].x<=bodies))continue;
            int id=int(e[13].x)-1;
            if(id<net.width||id>=bodies||uprights[id].broken)continue;
            // Isolated strings are already integrated in vertical().
            // A free diaphragm introduces a second simultaneous dynamic
            // load path. Only those sockets need the coupled correction.
            if(!suspended_span[id] && !suspended_span[id-net.width])continue;
            Body b{p+1+body_size*id},a{b.p-body_size*net.width};
            auto &d=transmitted[id];
            V ra=d.point-a.p[4],rb=d.point-b.p[4];
            M ia(a.p+8),ib(b.p+8),frame=a.basis();
            float inv=a.p[7].x+b.p[7].x;
            // The two contributions from this joint are already in its
            // implicit denominator. Solve only for changes at other joints.
            V f=d.force+d.extra;
            V aa=ia*(a.p[12]+ra.cross(f)+d.couple);
            V ab=ib*(b.p[12]-rb.cross(f)-d.couple);
            V acc=(b.p[11]-f)*b.p[7].x-(a.p[11]+f)*a.p[7].x+
                  ab.cross(rb)-aa.cross(ra);
            // Supported bodies already include their weight, dynamic
            // bodies receive it inside Jolt. Common free fall cancels.
            if(b.p[7].z==-1 && hanging[id])acc.y+=9.81f;
            auto axis=[&](V u,float k){
                V x=ra.cross(u),z=rb.cross(u);
                float w=inv+x.dot(ia*x)+z.dot(ib*z);
                float s=dt*dt*k;
                return u*(-acc.dot(u)*s/((1+s)*max(w,1.e-6f)));
            };
            V correction=axis(frame.x,d.lateral)+axis(frame.y,d.axial)+axis(frame.z,d.lateral);
            // Corrections replace the previous iterate. Preserve the
            // original force in d.force until the second sweep is over.
            V delta=correction-d.extra;
            d.extra=correction;
            a.add(d.point,-delta,{}); b.add(d.point,delta,{});
        }
    }
    bool fiber_bend=[]{
        auto *mode=std::getenv("CQ_FIBER_BEND");
        return !mode || mode[0]!='0';
    }();
    // A/B bits: support plasticity, differential compaction, implicit
    // curvature, face softening and column bending in series.
    int section_return=[]{
        auto *mode=std::getenv("CQ_SECTION_RETURN");
        return mode?std::atoi(mode):15;
    }();
    // Mobile column shear model. Zero preserves the former constitutive
    // law. 1 tests elastic span compliance, 2 adds end yielding.
    // 3 computes the bending stiffness of the cracked column ends.
    int member_flex=[]{
        const auto *s=std::getenv("CQ_MEMBER_FLEX");
        return s?clamp(std::atoi(s),0,3):1;
    }();
    MemberSway member_sway[256]{};
    // Positive shortening at an eccentric column leaves curvature about
    // the transverse axis. Project the increment onto a plane through
    // the effective centroid. A common shortening contributes no bend.
    struct Wedge {
        float area=0,x=0,z=0,xx=0,xz=0,zz=0,s=0,xs=0,zs=0;
        void add(V pin,float stroke){
            float w=pin.y;
            float a=pin.z,b=-pin.x;
            area+=w;x+=w*a;z+=w*b;
            xx+=w*a*a;xz+=w*a*b;zz+=w*b*b;
            s+=w*stroke;xs+=w*a*stroke;zs+=w*b*stroke;
        }
        V fit(float width=.69f)const{
            if(!(area>0 && s>0))return {};
            const float pier=width*width/12;
            float a=xx-x*x/area+area*pier,b=xz-x*z/area,c=zz-z*z/area+area*pier;
            float u=xs-x*s/area,v=zs-z*s/area,det=a*c-b*b;
            if(!(det>0))return {};
            return {(c*u-b*v)/det,0,(a*v-b*u)/det};
        }
    };
    struct Tangent {
        // Condensed section response about the surviving neutral axis.
        // The first moment removes the effect of an arbitrary pin origin.
        float area=0,first=0,second=0;
        void add(float x,float a,float width=.69f){
            const float pier=width*width/12;
            area+=a;first+=a*x;second+=a*(x*x+pier);
        }
        float inertia() const{return max(0.f,second-first*first/max(1.e-6f,area));}
    };
    struct FlexState { float bending=1,shear=1; V rest{},rock{}; };
    FlexState section_state[256]{};
    // Peak opening is attached to the individual pier, independent of
    // the current lower-side pressure centroid. The tensile envelope
    // softens between formation of a crack and the anchorage opening.
    // Closure restores compression, while the crack stays in memory.
    float cracked_face[256]{};
    float face_loss(int id,float opening,float solid,float exposed){
        if(!(opening>0))return 0;
        // Use the same game crack strain as the neighbouring floor web.
        float first=.036f*(3.6f/6.5f)*(1-.5f*exposed);
        float end=.11f+.21f*solid;
        float &damage=cracked_face[id];
        if(opening>first)
            damage=max(damage,min(1.f,end*(opening-first)/(opening*(end-first))));
        // The intact reinforcing chord remains in parallel.
        return .75f*damage;
    }
    void vertical(V *p,Body a,Body b,Plastic &h,float dt,office_solver::Spatial *space=nullptr) {
        int slot=int(p[0].y);
        const auto shape=spatial.section[slot];
        if(net.live && (section_return&1) && sockets[slot].attached){
            // Same material edge, new integrator. The supported hinge
            // stores its plastic set in the lower socket basis. It is
            // already the frame used by the mobile joint. Surface loss
            // is in the input seat areas. Do not spend that damage twice.
            auto &prior=sockets[slot];
            h.set={prior.rest.x,0,prior.rest.z};
            h.slip=prior.slip*prior.sliding;
            h.crush=prior.shortening;
            for(int i=0;i<4;++i)h.shortened[i]=prior.shortening;
            prior.attached=false;
        }
        if(net.live && spatial.enabled){
            for(int i=0;i<net.sizes[slot%net.width];i++){
                auto &fibre=spatial.fibres[cell(slot,i)];
                h.shortened[i]=max(h.shortened[i],fibre.crushed);
                h.pullout[i]=max(h.pullout[i],fibre.pulled);
                fibre.pulled=h.pullout[i];
            }
        }
        p[13]={};
        auto m=a.basis(),n=b.basis();
        V pa=a.point(p[1]),pb=b.point(p[1]),at=(pa+pb)*.5f;
        V ra=at-a.p[4],rb=at-b.p[4];
        V gap=m.local(pb-pa),rate=m.local(b.speed(at)-a.speed(at));
        V up=m.local(n.y),swing={up.z,0,-up.x};
        float twist=std::atan2(m.x.dot(n.z)-m.z.dot(n.x),m.x.dot(n.x)+m.z.dot(n.z));
        float bend=std::atan2(swing.len(),up.y);
        float area=p[2].x,polar=.24f+.76f*p[2].y,impact=p[2].z;
        float solid=clamp(area*(1-.72f*impact),.04f,1.f);
        V slide={gap.x,0,gap.z};
        float compression=max(0.f,-gap.y),limit=.066f+.115f*solid;
        float advance=max(h.crush,compression-limit);
        V diff=slide-h.slip,drift=diff-diff.cap(.085f+.095f*solid);
        M ia(a.p+8),ib(b.p+8);
        auto rot=[&](V v){return v.dot(ia*v+ib*v);};
        // Resolve load about the actual bending axis. Using the weaker
        // principal axis in both directions erased the strong-axis response
        // of long, thin carriers. Twist has its own polar compliance.
        V axis=swing.len()>1.e-6f?m*swing.unit():m.x;
        bool asymmetric=net.live && net.sizes[slot%net.width]<4;
        float inertia=1/max(.0001f,asymmetric?rot(axis):max(rot(m.x),rot(m.z)));
        float torsion=asymmetric?1/max(.0001f,rot(m.y)):inertia;
        auto compliance=[&](V v){
            V x=ra.cross(v),z=rb.cross(v);
            return max(1e-8f,a.p[7].x+b.p[7].x+x.dot(ia*x)+z.dot(ib*z));
        };
        // Surviving contacts about the pressure centroid. A crushed edge
        // cannot regain its original stiffness on unloading. Integrate a
        // correction to the mean section, so rigid tilt does no work.
        float weight=0,loss=0,worst=0,crushing=0;
        V local_stroke[4]{};
        V eccentric{},local_moment{};
        int hot=-1;
        float normal=4400*solid, k=normal/compliance(m.y);
        const bool fibers=fiber_bend && net.live;
        const bool wedge=fibers && (section_return&2);
        const bool cover=fibers && (section_return&8);
        const bool crack_sway=cover && member_flex==3;
        float cracked_area=0;
        float tensile[4]{},cover_loss=0;
        Wedge increments{};
        Tangent gross{},residual{};
        V normal_axis=fibers?m.local(axis):V{};
        for(int i=0;i<4;i++){
            V f=p[3+i];
            if(f.y<=0)continue;
            V arm={f.x,0,f.z};
            V local=gap+m.local(n*arm)-arm;
            float opening=local.y;
            float x=f.x*(m.y.dot(n.x)+gap.x/3.6f);
            float z=f.z*(m.y.dot(n.z)+gap.z/3.6f);
            local_stroke[i]={-gap.y-x-z,float(std::abs(x)>std::abs(z)),0};
            int id=cell(slot,i);
            auto &cap=patch[id];
            auto &seat=patch[max(0,id-16)];
            if(id>=16 && (mask[slot]>>i&1) && (mask[slot-net.width]>>i&1)){
                // Series compliance of the two embedded column ends.
                V sag=m.local(n*cap.deflection)-seat.deflection;
                opening+=sag.y;
                local_stroke[i].x+=seat.deflection.y-cap.deflection.y;
                if(!h.split && !h.broken){
                    V force=(local+sag)*(-310.f*f.y*(1-.75f*h.damage[i]));
                    cap.drive+=n.local(m*force);
                    seat.drive+=-force;
                }
            }
            float edge=unbraced[id];
            if(id>=16)edge=max(edge,.72f*unbraced[id-16]);
            float end_strain=0;
            if(crack_sway){
                // Racking two parallel decks bends a post. It does not
                // shorten the outer pier by bay_width*drift/height. Use
                // its actual axial gap for panel damage, and the extreme
                // fibre of the individual post for end cracking.
                float sides=std::abs(local.x)+std::abs(local.z);
                end_strain=sides*(3*shape.side/shape.span);
                x=f.x*m.y.dot(n.x);
                z=f.z*m.y.dot(n.z);
                local_stroke[i].x=-opening;
            }
            float damage=max(cap.scar,seat.scar*.62f);
            if(spatial.enabled && net.live)damage=max(damage,clamp(p[7+i].x,0.f,1.f));
            float compressive_limit=limit*(1-.29f*edge-.28f*damage);
            float stroke=max(h.shortened[i],-opening-compressive_limit);
            float rupture=clamp(max(stroke/(.20f+.33f*solid),
                (opening+stroke)/(.11f+.21f*solid)),0.f,1.f);
            float distortion=min(1.f,(std::abs(opening)+std::abs(x)+std::abs(z)+slide.len())/.39f);
            h.damage[i]=max(h.damage[i],min(1.f,rupture*rupture+.46f*edge*distortion+.73f*damage));
            float absorbed=.22f*k*compressive_limit*(stroke-h.shortened[i])*f.y;
            crushing+=absorbed;h.work+=absorbed;
            if(wedge)increments.add(f,stroke-h.shortened[i]);
            h.shortened[i]=stroke;
            local_stroke[i].z=h.damage[i];
            float lost=f.y*h.damage[i];
            if(cover){
                // The moving face rotates about the centre of the pin.
                // Include the outer fibre even on a single isolated post.
                float extreme=.345f*(std::abs(m.y.dot(n.x))+std::abs(m.y.dot(n.z)));
                float stretch=opening+stroke+extreme+slide.dot(slide)/(2*3.6f)+end_strain;
                tensile[i]=face_loss(id,stretch,solid,max(edge,damage));
                cover_loss+=(f.y-lost)*tensile[i];
                if(crack_sway)cracked_area+=f.y*cracked_face[id];
            }
            if(fibers){
                float lever=normal_axis.z*f.x-normal_axis.x*f.z;
                gross.add(lever,f.y,shape.side);
                residual.add(lever,(f.y-lost)*(1-tensile[i]),shape.side);
            }
            weight+=f.y; loss+=lost;
            eccentric+=arm*(-lost);
            local_moment+=arm.cross({0,1,0})*(f.y*(1-h.damage[i])*(1-tensile[i])*
                (opening-gap.y+stroke-advance));
            if(h.damage[i]>worst){worst=h.damage[i]; hot=i;}
        }
        loss/=max(.001f,weight);
        float remaining=max(.08f,1-.77f*loss);
        // A section that has lost its lateral restraint has a smaller
        // second moment than another section with the same solid area.
        float bracing=0;
        int lanes=net.live?net.sizes[slot%net.width]:4;
        for(int i=0;i<lanes;i++)bracing+=unbraced[cell(slot,i)]/lanes;
        float flexural=remaining*remaining*max(.26f,1-.95f*bracing);
        // OpenSees-style fibre tangent, with game damage at each physical
        // seat. Keep the isolated pier's own inertia about its section.
        if(fibers && weight>0 && (loss>0 || cover_loss>0)){
            float ratio=residual.inertia()/max(.000001f,gross.inertia());
            flexural=min(flexural,clamp(ratio,0.f,1.f));
        }
        V rotation=swing.unit()*bend;
        float rotation_k=inertia*1250*solid*flexural;
        float member=1;
        if(fibers && (section_return&16) && weight>.0001f && rotation_k>0){
            // Static condensation of the elastic column and the two
            // end seats. Under a pure moment the column adds L/(E I)
            // compliance, with E I/L=(E A/L)*(I/A) in the bending
            // direction. Include the own inertia of a lone pier and
            // only the tensile area remaining after the cover opens.
            // Keep the pin shear independent of this rotation: a smooth
            // chain with coincident faces must have zero shear.
            // A Timoshenko member with transverse tangent K_s satisfies
            // K_s <= 12 E I / L³. Honour the existing dowel shear path
            // as a lower bound on that same rigidity, not a second
            // spring in parallel. Use the tangent normal to the bend.
            V transverse=axis.cross(m.y);
            float shear_k=1750*solid*remaining/compliance(transverse);
            float section_k=max(k*residual.inertia()/weight,shear_k*(3.6f*3.6f/12));
            member=section_k/(rotation_k+section_k);
            rotation_k*=member;
        }
        if(wedge && increments.s>0 && !h.split && !h.broken){
            // Return towards the plane of the compacted bearing faces.
            // Only the part already loaded in this direction can become
            // permanent. Plastic work is the lost elastic bending energy.
            V plastic=increments.fit(shape.side),elastic=rotation-h.set;
            float squared=plastic.dot(plastic);
            if(squared>1.e-14f){
                plastic=plastic*clamp(elastic.dot(plastic)/squared,0.f,1.f);
                float work=rotation_k*plastic.dot(elastic-plastic*.5f);
                h.set+=plastic;
                section_state[slot].rock+=plastic;
                h.work+=work;h.spent+=work;
            }
        }
        V torque=h.hinge(rotation,rotation_k,solid*(1-.52f*loss));
        if(fibers && section_return && h.set.dot(h.set)>0){
            // The compression term already includes the differential
            // shortening. Remove the remaining steel set from the axial
            // couple as well, otherwise a relaxed hinge straightens again.
            V steel=h.set-section_state[slot].rock;
            float length=steel.len();
            if(length>1.e-7f)steel=steel*(std::sin(length)/length);
            for(int i=0;i<4;++i){
                V pin=p[3+i];
                V lever={-pin.z,0,pin.x};
                local_moment+=lever*(-lever.dot(steel)*pin.y*(1-h.damage[i])*(1-tensile[i]));
            }
        }
        if(fibers){
            auto &state=section_state[slot];
            state.bending=h.yielded?0.f:flexural*member;
            state.shear=(1-loss)*(h.yielded?.18f:1.f);
            state.rest={};
            if(h.turn>0 || (section_return && h.set.dot(h.set)>0)){
                // The three-storey stencil uses sin(relative angle) in
                // world space. Transport permanent bend into that frame.
                float a=h.set.len();
                if(a>1.e-7f)state.rest=m*(h.set*(std::sin(a)/a));
            }
        }
        crushing+=k*limit*(advance-h.crush);
        h.work+=k*limit*(advance-h.crush);
        h.crush=advance; h.slip+=drift; h.travel+=drift.len();
        V strain=slide-h.slip; strain.y=gap.y+h.crush;
        float demand=max({strain.y/(.11f+.21f*solid),h.crush/(.20f+.33f*solid),
            h.travel/(.19f+.30f*solid),h.turn/(.11f+.26f*solid),
            std::abs(twist)/(.22f+.31f*solid*std::sqrt(max(.01f,polar)))});
        // Losing one corner shifts the next reaction. Wholesale failure
        // requires a spent section or exhausted steel, not one cracked lip.
        // Tensile survival depends on the uncrushed side, never on a
        // timer or world height. A fully severed joint has no reserve.
        // Longitudinal bars remain anchored on the uncrushed side
        // after cover spalling. Anchorage deteriorates under pull-out.
        float bridge=solid*(1-loss)*(1-bracing);
        if(net.live){
            float spine=solid*max(0.f,1-loss)*max(0.f,1-h.travel/.65f);
            bridge+=.75f*spine*(1-.5f*bracing)*max(0.f,1-h.crush/.20f);
        }
        demand=demand*(1+1.5f*impact)/(1+.46f*bridge)+.17f*loss*loss;
        // Once the concrete section has split, keep the individual
        // tension paths. Axial pull-out and dowel slip use the opening
        // at each anchor, not the angle or average gap at the centroid.
        h.split|=demand>=1;
        bool tethered=false;
        if(net.live && h.split && !h.broken && area>=.01f && weight>0){
            // Tension can survive loss of ALL overlapping footprints.
            // Once unseated, let Jolt resolve every future compressive
            // contact without creating a second reaction on re-entry.
            bool overlap=false;
            V bearing_force{},bearing_moment{};
            for(int i=0;i<lanes;i++){
                V seat=p[3+i];
                if(seat.y<=0)continue;
                V arm={seat.x,0,seat.z};
                V pinA=pa+m*arm,pinB=pb+n*arm;
                V pin=(pinA+pinB)*.5f;
                V bar=m.local(pinB-pinA);
                // Each column ends at its own crushed length. Using the
                // mean shortening here released bars on the tension side
                // when only the opposite face was being crushed.
                float crush=h.shortened[i];
                float share=seat.y/weight;
                float closure=-bar.y-crush;
                const float width=shape.side;
                float cover=max(0.f,1-std::abs(bar.x)/width)*max(0.f,1-std::abs(bar.z)/width);
                float core=max(0.f,1-crush/(.20f+.33f*solid));
                overlap|=cover>0 && core>0;
                if(closure>0 && !h.contact_open){
                    V axis=m.y;
                    V r1=(pin-a.p[4]).cross(axis),r2=(pin-b.p[4]).cross(axis);
                    float inv=a.p[7].x+b.p[7].x+r1.dot(ia*r1)+r2.dot(ib*r2);
                    float tangent=normal*share*cover*core;
                    float approach=axis.dot(a.speed(pin)-b.speed(pin));
                    float pressure=tangent*clamp(closure+dt*approach,0.f,limit)
                                 /(max(.0001f,inv)*(1+dt*dt*tangent));
                    V reaction=axis*pressure;
                    bearing_force+=reaction;
                    bearing_moment+=(pin-at).cross(reaction);
                }
                // Buckled reinforcement on a crushed face cannot
                // carry compressive load after loss of confinement.
                float bond=solid*(1-.6f*bracing)*max(0.f,1-crush/(.12f+.19f*solid));
                bar.y=max(0.f,bar.y+crush);
                float length=bar.len(),yield=.052f;
                float plastic=max(h.pullout[i],length-yield);
                float capacity=.32f+.62f*bond;
                // A yielding bar retains its tensile plateau until the
                // anchorage is almost exhausted. Cover loss still reduces
                // its force and development length before the final slip.
                float draw=plastic/capacity;
                float grip=bond*max(0.f,1-draw);
                if(rc_bays && net.width==16)
                    grip=bond*clamp((1.f-draw)/(1.f-RcSpan::rupture/RcSpan::last),0.f,1.f);
                V direction=m*bar.unit(),x=(pin-a.p[4]).cross(direction),z=(pin-b.p[4]).cross(direction);
                float inv=a.p[7].x+b.p[7].x+x.dot(ia*x)+z.dot(ib*z);
                float spring=1700*share*grip/max(.0001f,inv);
                h.work+=spring*yield*(plastic-h.pullout[i]);
                h.pullout[i]=plastic;
                if(grip<=.005f)continue;
                tethered=true;
                if(space){
                    // Each strand can pull at its own lever, never push or
                    // transmit a free couple across the open crack.
                    space->bars.push_back({int(p[0].x),int(p[0].y),pin,pinB-pinA+m.y*crush,plastic,spring,yield});
                    continue;
                }
                float extension=length-plastic+(b.speed(pin)-a.speed(pin)).dot(direction)*dt;
                V tension=direction*(spring*clamp(extension,0.f,yield)/(1+spring*inv*dt*dt));
                a.add(pin,tension,{}); b.add(pin,-tension,{});
            }
            h.contact_open|=!overlap;
            if(tethered && !h.contact_open){
                a.add(at,-bearing_force,-bearing_moment);
                b.add(at,bearing_force,bearing_moment);
            }
        }
        h.broken|=area<.01f||(h.split&&!tethered);
        p[0]={compression,slide.len(),bend}; p[1]={h.work,h.spent,h.turn};
        p[2]={twist,demand,float(h.broken)};p[3]=at;p[4]=h.set;
        p[5]={rate.len(),h.crush,h.travel};p[6]=h.slip;p[7]={float(hot),worst,loss};
        p[12]={float(h.yielded),crushing,float(h.contact_open)};
        for(int i=0;i<4;i++)p[8+i]=local_stroke[i];
        if(h.split||h.broken||(a.p[7].y&&b.p[7].y))return;
        float lat=1750*solid*remaining;
        if(fibers && member_flex && weight>0){
            // Condense the post before the pair predictor, neighbour
            // sweep and curvature stencil. Otherwise either of the last
            // two puts the old rigid-column shear stiffness back in.
            auto law=MemberSway::series(lat,normal*remaining,shape);
            if(crack_sway){
                // Do not soften direct compression. The bending branch
                // alone loses outer fibres after tensile end cracking.
                float residual=1-MemberSway::cover*clamp(cracked_area/weight,0.f,1.f);
                law=MemberSway::series(lat,normal*remaining*residual,shape);
            }
            lat=law.k;
            section_state[slot].shear*=law.ratio;
            if(member_flex==2){
                float lateral=2*lat/(compliance(m.x)+compliance(m.z));
                strain+=-member_sway[slot].return_map(slide-h.slip,drift,law.ratio,lateral,h.work);
            }
        }
        float den=1+lat*dt*dt;
        float x=lat/compliance(m.x),z=lat/compliance(m.z);
        h.work+=std::abs(drift.x*strain.x)*x+std::abs(drift.z*strain.z)*z;
        p[1].x=h.work;
        V pred=strain+rate*dt;
        V force=m*V{-x*pred.x/den,-k*remaining*pred.y/(1+normal*remaining*dt*dt),-z*pred.z/den};
        torque.y=-twist*torsion*650*solid*polar*remaining;
        torque=torque-local_moment*(.105f*k*flexural/max(.01f,weight));
        V spin=m.local(b.p[6]-a.p[6]);
        V impulse=spin*inertia;
        if(asymmetric)impulse={spin.x/max(.0001f,rot(m.x)),spin.y*torsion,spin.z/max(.0001f,rot(m.z))};
        if(member!=1){
            // The same reduced tangent enters the backward prediction.
            // Twist retains its original polar stiffness.
            V theta=(torque-impulse*(solid*dt*1100*member))*(1/(1+dt*dt*1100*solid*member));
            theta.y=(torque.y-impulse.y*(solid*dt*1100))/(1+dt*dt*1100*solid);
            torque=m*theta;
        }else torque=m*((torque-impulse*(solid*dt*1100))*(1/(1+dt*dt*1100*solid)));
        if(weight>.0001f)at+=m*(eccentric*(.67f/max(.25f*weight,weight*(1-loss))));
        a.add(at,-force,-torque); b.add(at,force,torque);
        if(net.live && int(b.p-a.p)==body_size*net.width){
            transmitted[slot]={at,force,torque,{},normal*remaining,lat};
            p[13].x=float(slot+1);
        }
    }

    // Resolve both lips at the centroid of the *remaining* concrete.
    // Rows 5..10 and 11..16 are local slab frames, pins and angular velocities.
    // Assemble in a scratch buffer because input and output share storage.
    static void section(V *e,Body lhs,Body rhs) {
        V local=e[1], dim=e[18];
        auto [fa,fb,scale]=e[2];
        auto [ma,mb,coverage]=e[4];
        unsigned mask=(coverage>=0&&coverage<=65535)?unsigned(coverage):0u;
        float ratio=std::popcount(mask)/16.f;
        V at=local;
        if(mask && mask!=65535u) {
            float sum=0;
            for(auto bits=mask;bits;bits&=bits-1) sum+=std::countr_zero(bits)-7.5f;
            float shift=sum/(16*std::popcount(mask));
            if(std::abs(e[3].x)>.5f) at.z+=shift*dim.z;
            else at.x+=shift*dim.x;
        }
        float strength=min(fa,fb)*scale*ratio, mass=ma*mb/max(1.f,ma+mb);
        int fitted=(dim.y>=0&&dim.y<=3)?int(dim.y):0;
        e[4]={strength,mass,float(fitted)};
        e[18]={strength,mass,ratio};
        if(!fitted){e[1]=e[2]=at;return;}
        V r[8]{};
        for(int k=0;k<2;k++){
            M frame=(k?rhs:lhs).basis();
            V *f=e+5+k*6;
            bool live=fitted&(1<<k);
            e[1+k]=live?M(f)*at+f[3]:at;
            for(int j=0;j<3;j++)r[k*3+j]=live?frame*f[j]:(j==0?frame.x:j==1?frame.y:frame.z);
            if(live) {
                float sign=k?-1.f:1.f;
                // The velocity and force must refer to the same surviving
                // ligament. The uncut midpoint creates false slip when a
                // chipped lip rotates about the new centre of traction.
                static const bool centroid=[]{
                    auto *v=std::getenv("CQ_LIGAMENT");
                    return v && *v=='1';
                }();
                V point=centroid?e[1+k]:M(f)*local+f[3];
                r[6]+=frame*f[5].cross(point-f[4])*sign;
                r[7]+=frame*f[5]*sign;
            }
        }
        std::copy_n(r,8,e+5);
    }
    bool patch_work=[]{
        auto *s=std::getenv("CQ_PATCH_WORK");
        return !s || *s!='0';
    }();
    // Return the same traction that sampled this patch's translation.
    // A patch has no independent angular DOF. Bending couples act on
    // the two carriers, whose angular velocities enter the edge law.
    // Use the same mass per occupied patch as the series compliance.
    // advance() removes the mean, exactly annihilating this mode for n=1.
    void patch_reaction(Body body,int slot,int id,V traction){
        int live=std::popcount(unsigned(mask[slot]));
        if(!live)return;
        float cell_mass=masses[slot]/live;
        patch[id].drive+=body.basis().local(traction)*(1/max(.001f,cell_mass));
    }
    void transverse(V *p,Body a,Body b,Plastic &h,float dt) {
        V line=a.point(p[1]),far=b.point(p[2]),delta=line-far,at=(line+far)*.5f;
        if(implicit_support && net.live)delta=a.relative(b,p[2])+a.basis()*(p[1]-p[2]);
        M l=a.basis(),r=b.basis();
        V speed=a.speed(at)-b.speed(at),spin=a.p[6]-b.p[6];
        if(p[4].z>0){l=M(p+5);r=M(p+8);speed+=p[11];spin+=p[12];}
        float ca=p[13].x,cb=p[13].y;
        bool coupled=ca>=0&&ca<256&&cb>=0&&cb<256&&ca!=cb;
        const bool paired=patch_work && net.live && coupled;
        if(coupled){
            auto &left=patch[int(ca)],&right=patch[int(cb)];
            delta+=a.basis()*left.deflection-b.basis()*right.deflection;
            speed+=a.basis()*left.velocity-b.basis()*right.velocity;
        }
        V gap=r.local(delta);
        V x=r.local(l.x),y=r.local(l.y),z=r.local(l.z);
        V axis={y.z-z.y,z.x-x.z,x.y-y.x};
        float bend=std::atan2(axis.len(),x.x+y.y+z.z-1);
        // A cracked web transfers shear through the uncrushed chord.
        // The edge loses this reserve as it necks and slides.
        float s=p[4].x,m=p[4].y;
        float previous=h.work;
        bool was_cracked=h.cracked;
        // An embedded end and a freely rotating end act in series.
        // A bearing limits shear transfer to its own yield load.
        // A carrier release changes the inertial boundary conditions,
        // not the material properties of the continuous slab above it.
        const bool use_bond=cohesive && net.live && coupled;
        const bool rc=use_bond && rc_bays && net.width==16;
        float share=use_bond?bearing_share[int(p[0].x)]+bearing_share[int(p[0].y)]:0.f;
        // One web and two anchored lips. Solve the elastic series
        // compliance; use the same fraction for dowel and bar stiffness.
        float span=use_bond?1.f/(1.f+2.f*share):(a.p[7].z==-1||b.p[7].z==-1)?0.f:1.f;
        float web=span*clamp(s*(1-h.neck-.28f*h.travel),0.f,1.f);
        // Vertical shear through an intact edge is carried by both the
        // web and dowels. Sliding of a cracked lip unloads the web. The
        // same traction is applied to the moving and supported halves.
        // For an embedded edge the unbraced bearing is in series:
        // it yields before the parallel dowels reach full shear strength.
        // Coupled plates develop shear across their full remaining depth.
        // Compensate for the reduced tributary mass of compact carriers.
        float section_gain=net.live && span ? 1+span*(clamp(20.f/max(m,.1f),1.f,1.75f)-1):1.f;
        // A still-supported slab develops shear on the suspended side of
        // its dowels too. Both reactions share one yielding socket.
        float socket=0;
        if(net.live && !span && (a.p[7].z!=b.p[7].z)){
            // The supported end is a deformable bearing. Series
            // compliance reduces transfer as that bearing sheds area.
            float bearing=clamp(a.p[7].z==-1?a.p[7].y:b.p[7].y,0.f,1.f);
            socket=.16f;
            // Development on the free end requires another uncut
            // suspended bay. Read the previous complete connectivity
            // rather than depending on the traversal order this tick.
            int free_end=int(a.p[7].z==-1?p[0].y:p[0].x);
            if(developed[free_end])socket+=.46f*bearing/(bearing+max(.2f,s));
        }
        web+=socket*clamp(s*(1-h.neck-.28f*h.travel),0.f,1.f);
        float dowel=(35.f*(span+socket)+43.f*web)*s*m*section_gain;
        float k=(98+66*web)*s*m*section_gain,rigidity=(410+145*web)*m*s*section_gain;
        V moment=use_bond&&h.yielded?V{}:h.hinge(axis.unit()*bend,rigidity,s);
        V elastic=gap-h.slip;
        h.cracked|=elastic.len()>.036f*s||bend>.036f;
        float limit=.034f+.010f*s,ductility=.85f+(2.05f+.43f*span)*s;
        V left_axis=l*p[3],right_axis=r*p[3];
        float residual;
        V force;
        V strip_moment{},strip_roll{},strip_yaw{};
        if(use_bond){
            // Co-rotated mean frame: reversing the two lips reverses
            // the force, not its magnitude or the damage history.
            V n=(left_axis+right_axis).unit();
            V up=l.y+r.y;
            up=(up-n*n.dot(up)).unit();
            V axes[3]={n,up,n.cross(up)};
            M mid(axes);
            V jump=mid.local(delta);
            float shear=dowel/(1+dt*dt*dowel/max(m,.001f));
            // A long strip can bridge a gap after yielding, but its
            // anchored end cannot outlast the receiving concrete. Use
            // the same opening and diagonal slip strokes as bearings().
            float lip=socket_failure?max({1.e-5f,bearing_share[int(p[0].x)],bearing_share[int(p[0].y)]}):1.e-5f;
            float end_n=min(.13f+.81f*s,(.16f+.52f*s)/lip);
            float end_t=min(limit+ductility,(.18f+.49f*s)/lip);
            int ia=int(p[0].x),ib=int(p[0].y);
            if(shear_model && (hanging[ia] || hanging[ib] || shear_model==3)){
                // The gravity graph expresses web capacity per *pier*. A
                // carrier may hold one through four piers. Using the reduced
                // mass of the carrier made comparable connections weaker
                // whenever the neighbouring plate happened to be smaller.
                float cell_a=masses[ia]/max(1,std::popcount(unsigned(mask[ia])));
                float cell_b=masses[ib]/max(1,std::popcount(unsigned(mask[ib])));
                float cell=min(cell_a,cell_b);
                float peak=cell*9.81f*s*.29f/.035f;
                // Joint compliance in series with the two slab patches.
                // A one-patch carrier has no internal deflection mode.
                float compliance=limit/max(.001f,peak);
                if(shear_model>=4){
                    // Patch deflection is measured relative to the moving
                    // carrier. advance() projects out the mean and couples
                    // neighbouring squares by springs. Condense those
                    // modes into the series flexibility seen by a lip.
                    auto patch_compliance=[&](int i,float weight){
                        int n=std::popcount(unsigned(mask[i]));
                        if(n<=1)return 0.f;
                        if(shear_model==4)return (1-1.f/n)/(545.f*weight);
                        // Mean diagonal of the projected inverse. The
                        // connected 2x2 subsets are an edge, a path of
                        // length two or a four-cycle. Exclude translation.
                        float inverse=n==4?2.f/1245+1.f/1945:
                            n==3?1.f/895+1.f/1595:1.f/1245;
                        return inverse/(n*weight);
                    };
                    compliance+=patch_compliance(ia,cell_a)+patch_compliance(ib,cell_b);
                }else if(shear_model!=2){
                    if(cell_a<masses[ia])compliance+=1.f/(545.f*cell_a);
                    if(cell_b<masses[ib])compliance+=1.f/(545.f*cell_b);
                }
                float tangent=1/max(.000001f,compliance);
                float inv_a=1/max(.001f,cell_a),inv_b=1/max(.001f,cell_b);
                float implicit=tangent/(1+dt*dt*tangent*(inv_a+inv_b));
                shear=max(shear,implicit-k);
            }
            if((net.bond_law || graph_solver.flex || rc) && s>=.02f && k>0){
                // The old centreline spring cannot see a strip twisting
                // about its centre. Integrate two material points instead.
                bool across_x=std::abs(p[3].x)>.5f;
                V t0=across_x?l.z:l.x,t1=across_x?r.z:r.x;
                float width=across_x?5.23f:6.48f;
                float variance=h.strip.variance<0?width*width/12.f:h.strip.variance;
                // Match the intact angular tangent. The same rotational
                // stiffness must not be charged by the hinge a second time.
                float arm2=min(variance,rigidity/(k+shear));
                float arm=std::sqrt(arm2);
                V offset=(t0+t1)*(.5f*arm);
                V gradient=mid.local(t0-t1)*arm;
                V arm_rate=mid.local(spin.cross(offset)),rate=mid.local(speed);
                V f[2];
                for(int i=0;i<2;i++){
                    float sign=i?1.f:-1.f;
                    V relative=jump+gradient*sign,relative_rate=rate+arm_rate*sign;
                    auto& fibre=h.strip.ends[i];
                    V reaction=fibre.traction(relative,relative_rate,
                            {1,0,0},dt,limit,end_n,end_t,k*.5f,shear*.5f,h.work);
                    f[i]=mid*reaction;
                    if(graph_solver.flex && reaction.dot(reaction)>1.e-10f){
                        V direction=f[i].unit(),pin=at+offset*sign;
                        auto inverse=[&](Body body){
                            auto q=body.p;
                            V arm=(pin-q[4]).cross(direction);
                            if(q[7].z==-1)return (1.f+arm.dot(arm)/18.f)/max(1.f,q[7].x);
                            return q[7].x+arm.dot(M(q+8)*arm);
                        };
                        // Compliance of the remaining ligament in the
                        // current loading direction. Use the work-conjugate
                        // trial displacement so crushing cannot pull a gap.
                        float stroke=-(relative+relative_rate*dt).dot(mid.local(direction));
                        if(stroke>1.e-6f){
                            f[i]=direction*office_solver::pull(stroke,inverse(a)+inverse(b),reaction.len()/stroke,dt);
                            graph_solver.constraints++;
                        }
                    }
                }
                auto &lo=h.strip.ends[0],&hi=h.strip.ends[1];
                h.bond.damage=(lo.damage+hi.damage)*.5f;
                h.bond.advance=(lo.advance+hi.advance)*.5f;
                float tip=hi.advance-lo.advance;
                if(std::abs(tip)>std::abs(h.first_tip))h.first_tip=tip;
                force=f[0]+f[1];
                strip_moment=offset.cross(f[1]-f[0]);
                strip_roll=n*std::sqrt(clamp(arm2*(k+shear)/rigidity,0.f,1.f));
                strip_yaw=up*std::sqrt(clamp(arm2*k/rigidity,0.f,1.f));
            }else{
                force=mid*h.bond.traction(jump,mid.local(speed),{1,0,0},dt,limit,
                    end_n,end_t,k,shear,h.work);
            }
            h.travel=max(h.travel,max(0.f,(jump-V{min(0.f,jump.x),0,0}).len()-limit));
            residual=1-h.bond.advance;
        }else{
            V excess=elastic-elastic.cap(limit);
            h.slip+=excess;h.travel+=excess.len();h.work+=excess.len()*k*limit;
            residual=h.cracked?1-.72f*h.travel/ductility:1;
            V predictor=(gap-h.slip+r.local(speed)*dt).cap(limit);
            V traction=predictor*(-k*residual);
            traction.y-=dowel*predictor.y*residual/(1+dt*dt*dowel/max(m,.001f));
            h.work+=dowel*std::abs(excess.y*(gap.y-h.slip.y));
            force=r*traction;
        }
        // A sliding construction joint loses aggregate interlock before
        // the long bars spanning both bays pull out. Resolve the dowel on
        // the mean normal so either bank may be the rotating one. Unlike
        // concrete slip, the steel has its own yield displacement. Return
        // the reaction at the common contact, including on a standing bay.
        if(rc && h.cracked && !h.broken){
            // Condense both half-spans onto the surviving seam. Blend out
            // the web's vertical traction as bearing concrete crushes. The
            // original in-plane, torsional and axial reactions remain.
            V normal=(l.y+r.y).unit();
            float length=std::abs(p[3].x)>.5f?6.5f:5.25f;
            float slip=normal.dot(delta);
            float scale=m/RcSpan::bay_tonnes;
            float section=s*clamp(1-h.neck/(.64f+.17f*span),0.f,1.f);
            float reaction=h.span_law.response(slip,length,section)*scale;
            float ratio=clamp(h.span_law.reached/RcSpan::peak,0.f,1.f);
            float blend=ratio*ratio*(3-2*ratio);
            force+=normal*((-reaction-force.dot(normal))*blend);
        }else if(coupled && h.cracked && (use_bond||!(a.p[7].z==-1 && b.p[7].z==-1))){
            V normal=(a.basis().y+b.basis().y).unit();
            float offset=normal.dot(delta)-h.bar_set;
            float travel=offset-clamp(offset,-.34f,.34f);
            h.bar_set+=travel;
            float reserve=s*clamp(1-h.neck/(.64f+.17f*span),0.f,1.f);
            // The socket of an embedded end has a single shear
            // capacity shared by the web and the bar, not two parallel
            // reactions. The free span has both developed bar ends.
            float stiffness=(1.6f+8.9f*(span+socket))*m*reserve*section_gain;
            if(!span){
                float web_force=force.dot(normal);
                force+=normal*(-web_force*clamp(std::abs(offset)/.34f,0.f,1.f)*.16f);
            }
            float extension=clamp(offset-travel+dt*normal.dot(speed),-.34f,.34f);
            force+=normal*(-stiffness*extension/(1+dt*dt*stiffness/max(.001f,m)));
            h.work+=stiffness*.34f*std::abs(travel);
        }
        // Developed bars at opposite skins see different extension as
        // the joint opens. Integrate both fibres about the same mid-plane.
        // Forces at their true offsets produce a rocking couple. The
        // compression face unloads, and pullout exhausts each bar separately.
        V bar_traction{};
        if(net.live && coupled && h.cracked && !h.broken && s>0 && (span||socket>.16f)){
            for(int i=0;i<2;i++){
                float z=i?.19f:-.19f;
                V left=l.y*z+left_axis*.43f,right=r.y*z-right_axis*.43f;
                V offset=(left+right)*.5f;
                V direction=delta+(left-right);
                float extension=direction.len()-.86f;
                if(extension<=0)continue;
                V u=direction.unit();
                float plastic=max(0.f,extension-h.shortened[i]-.065f);
                h.shortened[i]+=plastic;
                float intact=clamp(1-h.shortened[i]/(.75f*s),0.f,1.f);
                float strain=clamp(extension-h.shortened[i]+dt*u.dot(speed+spin.cross(offset)),0.f,.065f);
                float kbar=68.f*s*m*intact*(span+socket);
                if(rc)kbar*=h.span_law.remaining();
                V pull=u*(-kbar*strain/(1+dt*dt*kbar/max(.001f,m)));
                // The condensed test reaction already includes the
                // vertical component of catenary tension.
                if(rc){
                    V normal=(l.y+r.y).unit();
                    pull+=normal*(-normal.dot(pull));
                }
                h.work+=kbar*.065f*plastic;
                a.add(at+offset,pull,{});b.add(at+offset,-pull,{});
                if(paired)bar_traction+=pull;
            }
        }
        V torque=h.yielded?V{}:(r*moment-spin*(dt*rigidity))*residual;
        if((net.bond_law||graph_solver.flex||rc) && use_bond)
            torque+=strip_moment-strip_roll*strip_roll.dot(torque)-strip_yaw*strip_yaw.dot(torque);
        float gauge=use_bond?(std::abs(p[3].x)>.5f?6.5f:5.25f):5.6f;
        V chord=delta+(left_axis+right_axis)*(.5f*gauge);
        float extension=chord.len()-gauge;
        if(extension>h.neck){
            float plastic=max(0.f,extension-h.neck-.13f);
            h.neck+=plastic;h.work+=plastic*m*8*s;
            V along=chord.unit();
            // As the two skins fold the chord no longer goes through the
            // web centre. Its rotated ends define both the rate of opening
            // and the lever arm. The axial couple survives hinge yielding.
            V offset=(left_axis-right_axis)*(.25f*gauge);
            float rate=along.dot(speed+spin.cross(offset));
            float tension=clamp((extension-h.neck+dt*rate)*63.f,0.f,8.f);
            V pull=along*(-tension*m*s);
            if(rc){
                V normal=(l.y+r.y).unit();
                pull=(pull-normal*pull.dot(normal))*h.span_law.remaining();
            }
            force+=pull;
            torque+=offset.cross(pull);
        }
        // The web may still have a long mixed-mode softening tail.
        // A spent span must not remain in the gravity or weld graph.
        h.broken|=s<.02f||(rc && h.span_law.remaining()==0.f)||(use_bond?h.bond.advance>=1.f:
            h.neck>(.64f+.17f*span)*s||h.travel>=ductility);
        if(!h.broken){
            a.add(at,force,torque);b.add(at,-force,-torque);
            if(coupled && !paired){
                auto react=[&](Body body,int id,V f,V t){
                    float inv=body.p[7].z==-1?1/max(1.f,body.p[7].x):body.p[7].x;
                    V arm=at-body.p[4];
                    V drive=f+t.cross(arm)*(1/max(1.f,arm.dot(arm)));
                    patch[id].drive+=body.basis().local(drive)*(4*inv);
                };
                react(a,int(ca),force,torque);react(b,int(cb),-force,-torque);
            }
        }
        if(paired){
            // Bars may have transmitted their final load on the same
            // step as web failure. Keep exactly what reached Body::add.
            V traction=h.broken?bar_traction:force+bar_traction;
            patch_reaction(a,int(p[0].x),int(ca),traction);
            patch_reaction(b,int(p[0].y),int(cb),-traction);
        }
        // Publish only work increments and actionable opening events.
        // Grain is the fractional part of the outer lane tag.
        float tag=p[13].z,grain=tag-std::floor(tag);
        V lip{};
        if((tag>=1||inner_lip)&&h.cracked&&coupled) {
            // Measure opening at the surviving ligament, even after
            // the load path moves off the original panel centre.
            V base=(p[1]+p[2])*.5f;
            float stroke=tag>=1?.5f*(a.basis().y+b.basis().y).dot(b.point(base)-a.point(base)):
                -.5f*(l.y+r.y).dot(delta);
            if(tag<1)grain=.5f;
            float split=.38f+.24f*grain;
            // Dowel slip and plastic pullout consume part of the motion
            // before the rest reaches the cantilever on either side.
            float release=clamp(.14f*h.travel+.32f*h.neck,0.f,.38f);
            stroke*=1.f-release;
            float slip=(h.travel+bend*3.6f+h.neck)*(.78f+.47f*grain);
            lip={stroke*split*(a.p[7].z<0?.39f+.37f*grain:1.f),
                -stroke*(1-split)*(b.p[7].z<0?.76f-.37f*grain:1.f),
                tag<1?0.f:h.broken||slip>1.32f?3.f:slip>.43f?2.f:slip>.095f?1.f:0.f};
        }
        p[9]=lip;
        p[10]={h.work-previous,float(h.cracked&&!was_cracked),
            std::abs((at-a.p[4]).cross(force).dot(a.basis().y))};
        float wake=h.broken?1.f:min(1.f,h.travel/ductility+h.turn/(.11f+.26f*s));
        for(float id:{p[13].x,p[13].y}) if(id>=0&&id<256)
            unbraced[int(id)]=max(unbraced[int(id)],wake);
        p[0]={bend,std::abs(gap.y),h.travel}; p[1]={h.neck,h.work,speed.len()};
        p[2]={float(h.cracked),float(h.broken),delta.dot(delta)};
        p[3]=at;p[4]=force;p[5]=torque;p[6]=h.slip;p[7]=h.set;p[8]={h.spent,h.turn,float(h.yielded)};
    }
    // Curvature energy of consecutive, connected columns. The two
    // end torques and the opposite pair at the centre balance exactly.
    // A common rotation or constant turning per storey produces no load.
    struct Tensor {
        V x{},y{},z{};
        Tensor operator+(Tensor b)const{return {x+b.x,y+b.y,z+b.z};}
        Tensor operator-(Tensor b)const{return {x-b.x,y-b.y,z-b.z};}
        Tensor operator*(float k)const{return {x*k,y*k,z*k};}
        V operator*(V v)const{return x*v.x+y*v.y+z*v.z;}
        Tensor operator*(Tensor b)const{return {*this*b.x,*this*b.y,*this*b.z};}
        Tensor transpose()const{return {{x.x,y.x,z.x},{x.y,y.y,z.y},{x.z,y.z,z.z}};}
        Tensor inverse_spd()const{
            // Positive definite Schur complement. Use only one
            // triangle, so roundoff cannot introduce a skew couple.
            V a=y.cross(z),b=z.cross(x),c=x.cross(y);
            float det=x.dot(a);
            if(!(det>0))return {};
            return Tensor{a,{a.y,b.y,b.z},{a.z,b.z,c.z}}*(1.f/det);
        }
    };
    struct Curve { V strain{};float k=0; };
    // The material curvature is the difference of the rotations at
    // two adjacent hinges. Explicit three-storey springs scale with
    // mass, but their fastest mode depends on *rotational inertia*.
    // Solve (K^-1/dt² + J I^-1 J^T) M = d/dt² + J(w/dt + I^-1 T)
    // for J=[1 -2 1]. The three nonzero blocks per row produce a
    // symmetric pentadiagonal system. Elimination and substitution
    // are linear in the number of intact joints; no scene queries.
    void solve_curve(V *p,const Curve *curves){
        int step=net.width;
        float dt=p->x;
        struct Row {Tensor inv,first,second;V rhs;};
        auto inertia=[](V *q){return Tensor{q[8],q[9],q[10]};};
        for(int j=0;j<step;j++){
            Row rows[16];
            unsigned live=0;
            for(int i=j+step,idx=1;i+step<bodies;i+=step,++idx){
                if(!(curves[i].k>0))continue;
                auto c=p+1+body_size*i,l=c-body_size*step,h=c+body_size*step;
                Tensor a=inertia(l),b=inertia(c),d=inertia(h);
                V rhs=curves[i].strain+(l[6]+h[6]-c[6]*2)*dt+
                      (a*l[12]+d*h[12]-(b*c[12])*2)*(dt*dt);
                float inv_k=max(1.f,rhs.len()/.072f)/(curves[i].k*dt*dt);
                Tensor diag=a+b*4+d+Tensor{{inv_k,0,0},{0,inv_k,0},{0,0,inv_k}};
                Tensor first=(a+b)*(-2);
                rhs=rhs*(1/(dt*dt));
                if(idx>=2 && (live>>(idx-2)&1)){
                    auto &prev=rows[idx-2];
                    Tensor m=a*prev.inv;
                    diag=diag-m*a;
                    rhs=rhs-m*prev.rhs;
                    if(live>>(idx-1)&1)first=first-m*rows[idx-1].first.transpose();
                }
                if(live>>(idx-1)&1){
                    auto &prev=rows[idx-1];
                    Tensor m=first*prev.inv;
                    diag=diag-m*first.transpose();
                    rhs=rhs-m*prev.rhs;
                }
                rows[idx]={diag.inverse_spd(),first,a,rhs};
                live|=1u<<idx;
            }
            while(live){
                int idx=31-std::countl_zero(live);
                live^=1u<<idx;
                auto &r=rows[idx];
                V moment=r.inv*r.rhs;
                if(live>>(idx-1)&1)rows[idx-1].rhs+=-(r.first.transpose()*moment);
                if(idx>=2 && (live>>(idx-2)&1))rows[idx-2].rhs+=-(r.second*moment);
                auto c=p+1+body_size*(j+idx*step);
                c[12-body_size*step]+= -moment;
                c[12]+=moment*2;
                c[12+body_size*step]+= -moment;
            }
        }
    }
    void curvature(V *p,const float *strength) {
        const int step=net.width;
        const bool implicit=net.live && (section_return&4);
        Curve curves[256]{};
        for(int i=step;i<bodies-step;i++){
            float solid=min(strength[i],strength[i+step]);
            if(solid<=0||uprights[i].broken||uprights[i+step].broken||uprights[i].split||uprights[i+step].split)continue;
            Body l{p+1+(i-step)*body_size},c{p+1+i*body_size},h{p+1+(i+step)*body_size};
            bool fibers=fiber_bend && net.live;
            auto turn=[this](M a,M b){
                if(net.finite_turn)return frame_turn(a,b);
                return (a.x.cross(b.x)+a.y.cross(b.y)+a.z.cross(b.z))*.5f;
            };
            // Two-storey chords on either side resolve curvature beyond
            // a single hinge. Every intervening bond must participate.
            // Reactions are the gradient of the squared slope difference
            // and sum to zero. No external target orientation.
            if(net.live && developed[i] && i>=2*step && i+2*step<bodies){
                float continuity=min({solid,strength[i-step],strength[i+2*step]});
                for(int j=i-step;j<=i+2*step;j+=step){
                    const Plastic &h=uprights[j];
                    if(h.broken||h.split){continuity=0;break;}
                    if(fibers){
                        continuity=min(continuity,section_state[j].bending);
                        continue;
                    }
                    float intact=0;
                    int count=net.sizes[j%step];
                    for(int lane=0;lane<count;lane++)intact+=1-h.damage[lane];
                    continuity=min(continuity,intact/count);
                }
                if(continuity>0){
                    Body lo{l.p-step*body_size},hi{h.p+step*body_size};
                    V grad=turn(c.basis(),hi.basis())-turn(lo.basis(),c.basis());
                    if(fibers){
                        // Relative rest rotations compose along the chain.
                        // Approximate their sine using the transported
                        // local directors, exact for a single hinge.
                        grad+=section_state[i-step].rest+section_state[i].rest
                            -section_state[i+step].rest-section_state[i+2*step].rest;
                    }
                    V rate=lo.p[6]+hi.p[6]-c.p[6]*2;
                    V strain=grad+rate*p->x;
                    V n=strain.unit();
                    V inv=M(lo.p+8)*n+M(hi.p+8)*n+(M(c.p+8)*n)*4;
                    float k=1900.f*continuity;
                    V couple=strain.cap(.13f)*(k/(max(.0001f,n.dot(inv))*(1+k*p->x*p->x)));
                    lo.p[12]+= -couple;c.p[12]+=couple*2;hi.p[12]+= -couple;
                }
            }
            V d=turn(c.basis(),h.basis())-turn(l.basis(),c.basis());
            float mass=1/max(.001f,l.p[7].x+c.p[7].x+h.p[7].x);
            float rigidity=solid;
            if(fibers){
                d+=section_state[i].rest-section_state[i+step].rest;
                rigidity*=min(section_state[i].bending,section_state[i+step].bending);
            }
            if(implicit){
                // Uniform bending with common spin has no curvature
                // gradient. Its end moments belong to the two end
                // hinges alone. Keep roundoff-scale zero rows out of
                // the sweep until an actual relative motion develops.
                V rate=l.p[6]+h.p[6]-c.p[6]*2;
                if(d.dot(d)>1.e-12f || rate.dot(rate)>1.e-12f)
                    curves[i]={d,rigidity*mass*6800};
            } else {
                V moment=d.cap(.072f)*(rigidity*mass*6800);
                l.p[12]+= -moment; c.p[12]+=moment*2;h.p[12]+= -moment;
            }
            // Discrete rod shear is relative to the *rotated* director.
            // Compare the two joints at the actual storey interfaces.
            // Taking a second difference of the three deck centres alone
            // gives H*sin(theta) of fictitious shear in a smoothly bent
            // arc, although the adjoining faces coincide at both pins.
            // Moving the outer force points to the faces also includes
            // the director terms in both the Jacobian and the reaction.
            V centre={(i&1)?6.5f:-6.5f,(i/4+.5f)*3.6f,(i&2)?5.25f:-5.25f};
            if(net.live) centre=net.centres[i%step]+V{0,(i/step+.5f)*3.6f,0};
            V dz={0,1.8f,0}, up=c.basis().y;
            V x=l.point(centre-dz),y=c.point(centre),z=h.point(centre+dz);
            V kink=(x-y)+(z-y);
            V rate=l.speed(x)+h.speed(z)-c.speed(y)*2-c.p[6].cross(kink);
            V error=kink+rate*p->x;
            if(fibers && member_flex==2){
                V upper=c.basis()*member_sway[i+step].slip;
                V lower=l.basis()*member_sway[i].slip;
                error+=(lower-upper)*MemberSway::cover;
            }
            error=error-up*error.dot(up);
            if(error.dot(error)<1.e-10f)continue;
            V normal=error.unit();
            auto inverse=[&](Body b,V point){
                V arm=(point-b.p[4]).cross(normal);
                return b.p[7].x+arm.dot(M(b.p+8)*arm);
            };
            float flex=solid;
            for(int slot:{i,i+step}) {
                if(fibers){
                    flex=min(flex,section_state[slot].shear);
                    continue;
                }
                const auto &joint=uprights[slot];
                float intact=0;
                for(float d:joint.damage)intact+=.25f*(1-d);
                flex=min(flex,intact*(joint.yielded?.18f:1.f));
            }
            float k=3650.f*flex;
            float inv=inverse(l,x)+4*inverse(c,y)+inverse(h,z);
            V shear=error.cap(.19f)*(k/(max(.0001f,inv)*(1+k*p->x*p->x)));
            // Preserve both linear and angular momentum. The transverse
            // projection rides the central section and has a reaction
            // couple even when the two bays have compressed unequally.
            l.add(x,-shear,{});h.add(z,-shear,{});
            c.add(y,shear*2,kink.cross(shear));

        }
        if(implicit)solve_curve(p,curves);
    }
    // One descriptor per slab and one address per seam. Resolve both
    // lips directly in the writable output buffer, without duplicating
    // folded frames or keeping stale section data across voxel commits.
    bool gather(V *dst,V *src,int count,int available) const {
        if(available<count+512)return false;
        auto *material=src+count;
        int reroutes=0;
        for(int j=0;j<count;j++,dst+=19){
            float index=src[j].x;
            if(!(index>=0&&index<512))return false;
            const auto &strip=strips[int(index)];
            int a=int(strip.stops.x),b=int(strip.stops.y);
            if(!strip.live || unsigned(a)>=256 || unsigned(b)>=256)return false;
            V *l=material+2*a,*r=material+2*b;
            if(l->x<0 || r->x<0){dst->x=-513;continue;}
            auto rim=[](V *s,int side){
                float edges[]={s->y,s->z,s[1].x,s[1].y};
                float x=edges[side];
                return x>=0&&x<=65535?int(x):0;
            };
            int side=(std::abs(strip.direction.x)>.5f?0:2)+int(a<b);
            int overlap=rim(l,side)&rim(r,side^1);
            reroutes+=overlap!=65535;
            dst[0]={-1-index,l->x,r->x};
            dst[1]={float(overlap),0,0};
            for(int k=0;k<2;k++){
                float offset=(k?r:l)[1].z;
                if(!offset || offset==-1)continue;
                if(!(offset>=count+512 && offset<=available-6))return false;
                dst[1].y+=float(1<<k);
                std::copy_n(src+int(offset),6,dst+5+6*k);
            }
        }
        src->x=float(reroutes);
        return true;
    }
    void run(V *p,int n);
};

// Residual load paths span the entire diaphragm, including surviving seams.
// Same operator for static overload, crack growth and remnant impact.
inline int cut(const V* p,int mask,const float *per_unit=nullptr,double *transfer=nullptr,
               unsigned *unserved=nullptr) {
    constexpr double eps=1.e-6;
    double flux[16][16]{},balance[16]{};
    for(int i=0;i<16;i++) {
        balance[i]=p[i].x;
        if(i%4!=3)flux[i][i+1]=flux[i+1][i]=p[i].y;
        if(i<12)flux[i][i+4]=flux[i+4][i]=p[i].z;
    }
    for(;;) {
        int queue[16],parent[16],count=0,seen=0,donor=-1;
        for(int i=0;i<16;i++)if((mask>>i&1)&&balance[i]>eps){
            parent[i]=i;queue[count++]=i;seen|=1<<i;
        }
        if(unserved)*unserved=unsigned(seen);
        if(!seen||seen==mask)return seen;
        for(int c=0;c<count&&donor<0;c++){
            int i=queue[c];
            for(int j=0;j<16;j++)if(((mask&~seen)>>j&1)&&flux[i][j]>eps){
                parent[j]=i; seen|=1<<j;
                if(balance[j]<-eps){donor=j;break;}
                queue[count++]=j;
            }
        }
        if(donor<0)return seen;
        double amount=-balance[donor];
        int src=donor;
        while(src!=parent[src]){
            amount=min(amount,flux[parent[src]][src]);src=parent[src];
        }
        amount=min(amount,balance[src]);
        balance[src]-=amount;balance[donor]+=amount;
        if(transfer){
            // The normalised flow is a share of the *source* tributary,
            // not extra weight generated at the receiving support.
            double mass=amount*per_unit[src];
            transfer[src]-=mass;
            transfer[donor]+=mass;
        }
        while(donor!=src){
            int i=parent[donor];
            flux[i][donor]-=amount;flux[donor][i]+=amount;donor=i;
        }
    }
}
#include "load_share.hpp"
#include "support_islands.hpp"
// Material-space flow is only half of a damaged storey solve. Keep
// tributary loads, edge masks, residual graph and component reductions
// together, with no Dictionary or per-cell Variant construction.
inline void diaphragm(V *p) {
    constexpr double eps=1.e-6;
    V rows[16]{};
    double demand[16]{}, support[16]{}, tributary[4]{};
    unsigned neighbours[16]{}, owner[16]{}, mask=0, live=0;
    for(int i=0;i<16;i++) {
        V *r=p+9+i*4;
        if(!r[0].x) continue;
        if(!(r[0].x>=1 && r[0].x<=4)) return;
        mask|=1u<<i;
        if(r[3].z>0) live|=1u<<i;
        owner[i]=int(r[0].x)-1;
        tributary[owner[i]]+=r[0].z;
        support[i]=max(0.f,r[0].y);
    }
    for(int i=0;i<16;i++) {
        if(!(mask>>i&1)) continue;
        V *r=p+9+i*4;
        auto q=owner[i];
        V state=p[1+q*2], torque=p[2+q*2];
        double share=state.x*r[0].z/max(.001,tributary[q]);
        double bend=(r[1].x*torque.z-r[1].z*torque.x)/max(1.f,state.y*550);
        if(live>>i&1) demand[i]=max(.005,share+clamp(bend,-.15*share,.15*share));
        rows[i].x=float(demand[i]-support[i]);
        auto edge=[&](int j, float width) {
            if(!(mask>>j&1) || width<=eps) return 0.f;
            neighbours[i]|=1u<<j;
            neighbours[j]|=1u<<i;
            return width;
        };
        if((i&3)!=3) rows[i].y=edge(i+1,r[2].x);
        if(i<12) rows[i].z=edge(i+4,r[2].y);
    }
    unsigned failed=cut(rows,mask), lost=0, present=mask;
    auto connected=[&](unsigned seed,unsigned allowed) {
        unsigned next=seed, all=seed;
        while(next) {
            unsigned i=std::countr_zero(next);
            next&=next-1;
            next|=neighbours[i]&allowed&~all;
            all|=next;
        }
        return all;
    };
    unsigned components=0;
    while(mask) {
        unsigned group=connected(mask&-mask,mask);
        mask^=group;
        while(group) {
            unsigned first=group&-group;
            bool falling=first&failed;
            unsigned part=connected(first,group&(falling?failed:~failed));
            group^=part;
            double total=0,area=0;
            for(unsigned bits=part;bits;bits&=bits-1) {
                int i=std::countr_zero(bits);
                total+=demand[i];area+=support[i];
                if(falling)for(unsigned side=neighbours[i]&~part;side;side&=side-1) {
                    int j=std::countr_zero(side);
                    area+=std::abs(i-j)==1?rows[min(i,j)].y:rows[min(i,j)].z;
                }
            }
            if(falling || area<=eps) {
                lost|=part;
                p[9+components++*4+3].x=float(part);
            }
            for(unsigned bits=part;bits;bits&=bits-1) {
                unsigned i=std::countr_zero(bits);
                p[9+i*4]={float(area>eps?1-total/area:-1),float(total),float(area)};
            }
        }
    }
    p[0]={float(components),float(lost),float(present)};
}

// Gravity and stored reactions are resolved in material coordinates.
// Each q has up to four condensed pillars. No restriction on how many
// components may detach or which pillars share a cut.
// Reduce sparse damage samples to the actual shared cross section.
// Missing cells have negative contact, uncut slab rims are all ones.
inline void material_edges(V *cells,int count){
    auto *rims=cells+count;
    auto overlap=[](float x,float y){
        unsigned u=x>=0&&x<=65535?unsigned(x):0;
        unsigned v=y>=0&&y<=65535?unsigned(y):0;
        return float(std::popcount(u&v))/16;
    };
    for(int i=0;i<count;i++){
        V &c=cells[i];
        float fraction=c.y;
        V a=rims[2*i],b=rims[2*i+1];
        auto web=[&](int d,float mask,float opposite,float strength){
            V other=cells[i+d];
            if(c.x<0||other.x<0||!(fraction>0&&other.y>0))return 0.f;
            return 1.38f*overlap(mask,opposite)*clamp(strength*std::sqrt(fraction*other.y),0.f,1.f);
        };
        c.y=i%4<3?web(1,a.y,rims[2*i+2].x,b.y):0.f;
        c.z=(i&15)<12?web(4,b.x,rims[2*i+8].z,b.z):0.f;
    }
}
inline void gravity_net(V *p,MaterialNet &net,bool route=false,bool local=false,bool islands=false,SupportSweep *sweep=nullptr,float *sections=nullptr,office_solver::Graph* solver=nullptr,office_solver::Spatial *space=nullptr){
    int h=int(p[0].y),width=net.width,rows=h*width;
    if(sweep && sweep->air_centroid)std::fill_n(sweep->bearing_origin,256,V{});
    if(sweep)std::fill_n(sweep->has_centroid,256,false);
    V *cells=p+1+rows*4;
    if(solver)solver->build(p,net,h,cells);
    SupportIslands graph;
    if(islands){
        net.seed_bonds(cells,h*16);
        graph.read(cells,net,h,p);
    }
    V upper[16]{};
    int free_x[16]{},free_z[16]{};
    float above[16]{},transient[16]{},mean=max(.001f,p->z);
    int starts[16];std::fill_n(starts,16,h);
    float reserve=1;
    int worst=-1;
    for(int l=h-1;l>=0;l--){
        V pressure[16]{},centres[16]{},flux[16]{},local_first[16]{};
        float area[16]{},sum[16]{},demand[16]{},reserve_credit[16]{};
        unsigned set[16]{},mask=0;
        V *level=cells+16*l;
        for(int i=0;i<16;i++){
            auto [bearing,x,z]=level[i];
            if(bearing<0){
                upper[i]={};free_x[i]=free_z[i]=0;
                if(route)above[i]=transient[i]=0;
                continue;
            }
            // Loss of both braces on one axis increases the unsupported
            // length. Use the weaker axis. Only the exposed run is penalised.
            bool bx=(i%4>0 && level[i-1].x>=0 && level[i-1].y>0)
                ||(i%4<3 && level[i+1].x>=0 && x>0);
            bool bz=(i>=4 && level[i-4].x>=0 && level[i-4].z>0)
                ||(i<12 && level[i+4].x>=0 && z>0);
            free_x[i]=bx?0:free_x[i]+1;free_z[i]=bz?0:free_z[i]+1;
            int unsupported=max(free_x[i],free_z[i]);
            float slender=max(0,unsupported-3);
            bearing/=1+.0045f*slender*slender;
            level[i].x=bearing;
            if(space)space->area[16*l+i]=bearing;
            int q=net.owner[i];mask|=1u<<i;set[q]|=1u<<i;
            V point=net.piers[l*16+i];
            pressure[q]+=point*bearing;centres[q]+=point;
            area[q]+=bearing;
            // After concrete loss, the surviving web can still carry
            // tension through reinforcement. No transfer over a severed edge.
            auto membrane=[](float w){
                constexpr float full=.29f*1.38f;
                return w>0 && w<full ? full*(1-std::pow(1-w/full,2.5f)):w;
            };
            // Portal action via the beam one storey above. Both ends must
            // still be joined here and above. Never bridge a through cut.
            // Both routes terminate on the same finite seat. Credit
            // cannot exceed the intact combined web at that seat.
            auto route=[&](float w,float top){
                return min(max(.29f*1.38f,w),membrane(w)+.30f*min(w,top));
            };
            flux[i]={0,route(x,upper[i].y),route(z,upper[i].z)};
            upper[i]=level[i];
        }
        for(int q=0;q<width;q++){
            if(!set[q])continue;
            V *r=p+1+(l*width+q)*4;
            int n=std::popcount(set[q]);
            auto [mass,load,extra]=r[0];
            V center=centres[q]*(1.f/n);
            V neutral=area[q]>.001f?pressure[q]*(1/area[q]):center;
            V offset=center-neutral;
            // r[2] is input only for the 16-column catalogue. Its output
            // remains the residual lever used by the bearing integrator.
            // Carry the reaction across a real transfer slab exactly once.
            if(width==16 && n==1 && r[2].y==-81.f && sweep){
                int i=std::countr_zero(set[q]),k=l*width+q;
                V lever{r[2].x,0,r[2].z};
                local_first[i]=lever*mass;
                if(above[i]>0 && l+1<h)
                    local_first[i]+=(net.piers[16*(l+1)+i]-center)*above[i];
                sweep->has_centroid[k]=true;
                sweep->gravity_arm[k]=lever;
                sweep->bearing_origin[k]={center.x,area[q],center.z};
            }
            if(sweep && sweep->air_centroid && area[q]>.001f)
                sweep->bearing_origin[l*width+q]={neutral.x,area[q],neutral.z};
            if(sweep && sweep->cyclic_enabled>=3){
                V second{};
                for(int j=0;j<16;++j)if(set[q]>>j&1){
                    V v=net.piers[l*16+j]-neutral;
                    second+=V{v.z*v.z,-v.x*v.z,v.x*v.x}*level[j].x;
                }
                sweep->radii[l*width+q]=second*(1.f/max(.001f,area[q]));
            }
            r[1]=neutral; r[2]=offset;
            float carried=0;
            if(islands && graph.suspended[l*width+q]){
                // These members already carry their own gravity in the frame
                // solve. Neither credit them as donors nor preload them again.
                for(int i=0;i<16;i++)if(set[q]>>i&1){
                    above[i]=transient[i]=0;flux[i].x=0;
                    local_first[i]={};
                }
                r[3].y=-1;
                continue;
            }
            for(int i=0;i<16;i++)if(set[q]>>i&1)carried+=above[i];
            r[3].y=carried+load+mass;
            for(int i=0;i<16;i++)if(set[q]>>i&1){
                float d=.215f+.035f*(above[i]+load/n)/mean+extra/n;
                d+=.04f*min(1.f,offset.len()/5.8f);
                demand[q]+=d;
                flux[i].x=d-level[i].x;
                above[i]+=(mass+load)/n;
                transient[i]+=load/n;
            }
            sum[q]=max(0.f,area[q]-demand[q]+extra);
        }
        for(int i=0;i<16;i++)if(mask>>i&1){
            if(i%4==3||!(mask>>(i+1)&1))upper[i].y=flux[i].y=0;
            if(i>=12||!(mask>>(i+4)&1))upper[i].z=flux[i].z=0;
        }
        unsigned unserved=0;
        unsigned failed=cut(flux,mask,nullptr,nullptr,local?&unserved:nullptr);
        if(islands && local)failed=local_yield(flux,mask,level,failed);
        else if(local){
            // A min-cut witness includes donors which spent their spare
            // capacity but still carry their own load. Do not turn those
            // intact supports into falling islands. A subsequent reaction
            // changes the balance and may then exhaust the donor itself.
            // Preserve partial cuts inside a compound for the remnant pass.
            for(int q=0;q<width;q++)if(set[q] && (set[q]&failed)==set[q] &&
                    !(set[q]&unserved) && area[q]>=demand[q])failed&=~set[q];
        }
        if(route){
            // A cut candidate is still in the current standing snapshot.
            // Keep its existing tributary in the lower equilibrium until
            // handoff actually removes the cell (negative bearing above).
            // Do not borrow reserve through a candidate failure. Solve
            // only the load paths on the surviving connected graph.
            // A yielded but still seated post loads the floor until
            // handoff. Across an actual air gap even that last reaction
            // is impossible. Do not cascade a disconnected tributary.
            if(islands)for(unsigned run=failed;run;run&=run-1){
                int i=std::countr_zero(run);
                if(level[i].x==0)above[i]=transient[i]=0;
            }
            unsigned fixed=mask&~failed;
            double delta[16]{};
            float kg[16]{};
            bool need=false;
            for(int i=0;i<16;i++)if((fixed>>i&1)&&flux[i].x>0){
                float demand_i=level[i].x+flux[i].x;
                kg[i]=above[i]/max(.000001f,demand_i);
                need=true;
            }
            if(need)share_load(flux,fixed,kg,delta);
            // The support solver already applies the transient downward
            // reaction to its receiver. Only redistribute static mass.
            if(solver)solver->reactions(l,fixed,level,above,delta,transient);
            if(space){
                // A transfer from one pier to another also transports
                // its first moment. Compare the reactions within each
                // carrier before/after the redistribution.
                float required[16]{};
                for(unsigned m=fixed;m;m&=m-1){
                    int i=std::countr_zero(m);
                    required[i]=level[i].x+flux[i].x;
                }
                space->balance(level,net,l,fixed,delta,p,above,required,local_first);
            }
            for(int i=0;i<16;i++)if(fixed>>i&1){
                if(!delta[i])continue;
                above[i]=max(0.f,above[i]+float(delta[i]));
                transient[i]=min(transient[i],above[i]);
                p[4+4*(l*width+net.owner[i])].y+=float(delta[i]);
            }
        }
        // Allocate spare reaction only to adjacent, uncut ligaments.
        // Split a donor's finite reserve across all the receivers.
        float boundary[16][16]{},perimeter[16]{};
        for(int i=0;i<16;i++)if(mask>>i&1){
            for(int d:{1,4}){
                float amount=d==1?level[i].y:level[i].z;
                if(!(d==1?flux[i].y:flux[i].z))continue;
                if(amount<=0)continue;
                int a=net.owner[i],b=net.owner[i+d];
                if(a==b)continue;
                boundary[a][b]+=amount;boundary[b][a]+=amount;
                perimeter[a]+=amount;perimeter[b]+=amount;
            }
        }
        for(int a=0;a<width;a++)if(set[a] && !(set[a]&failed)){
            float extra=min(1.f,sum[a]/max(.001f,perimeter[a]));
            for(int b=0;b<width;b++)reserve_credit[b]+=boundary[a][b]*extra;
        }
        for(int q=0;q<width;q++)if(set[q]){
            int k=l*width+q;
            V *r=p+1+4*k;
            float margin=1-demand[q]/max(.01f,area[q]+reserve_credit[q]);
            unsigned lost=failed&set[q];
            // A split can change the live lane mask before the next
            // equilibrium. Freeze the area and its denominator together.
            if(sections)sections[k]=area[q]/std::popcount(set[q]);
            margin=lost?min(-.0001f,margin):max(.0001f,margin);
            r[0]={area[q],demand[q],margin};
            if(space && demand[q]>0 && area[q]>demand[q] && r[3].y>0)
                r[2]=space->bearing_residual(net,l,set[q]&~lost,level,r[2],area[q]/demand[q]-1);
            r[3].x=sum[q]+reserve_credit[q];
            // Release load into a compliant moving chain before breaking
            // the intact material in an overloaded multi-seat carrier.
            bool linked=false;
            for(int i=0;i<16;i++)if(lost>>i&1){
                unsigned kept=set[q]&~lost;
                linked|=(i%4 && (kept>>(i-1)&1) && flux[i-1].y>0)
                    || (i%4<3 && (kept>>(i+1)&1) && flux[i].y>0)
                    || (i>=4 && (kept>>(i-4)&1) && flux[i-4].z>0)
                    || (i<12 && (kept>>(i+4)&1) && flux[i].z>0);
            }
            if(lost==set[q] || (linked && demand[q]>area[q]+.001f)){
                if(islands)graph.yield[k]=true;
                starts[q]=l;
            }
            if(islands && graph.suspended[k])r[3].x=area[q]+reserve_credit[q];
            else r[3].y=max(0.f,r[3].y);
            if(margin<reserve){reserve=margin;worst=k;}
        }
        // Return exact connected components to the handoff code. A zero
        // capacity seam is absent even if two carriers touch geometrically.
        for(int i=0;i<16;i++)level[i]={};
        int run=0;
        while(failed){
            unsigned pending=failed&-failed,part=0;
            while(pending){
                int i=std::countr_zero(pending);
                part|=1u<<i;pending&=pending-1;
                if(flux[i].y>0)pending|=1u<<(i+1);
                if(flux[i].z>0)pending|=1u<<(i+4);
                if(i%4&&flux[i-1].y>0)pending|=1u<<(i-1);
                if(i>=4&&flux[i-4].z>0)pending|=1u<<(i-4);
                pending&=failed&~part;
            }
            level[run++].x=float(part);
            failed&=~part;
        }
    }
    if(islands)graph.commit(p,starts,reserve,worst,p->x==-53);
    if(sweep && sweep->reclosure){
        sweep->detached_mass=islands && std::any_of(graph.mobile,graph.mobile+rows,[](bool v){return v;});
    }
    for(int q=0;q<width;q++)p[4+4*q].z=float(starts[q]);
    for(int l=0;l<h;l++){
        unsigned loose=0;
        for(int i=0;i<16;i++)if(islands?graph.mobile[l*width+net.owner[i]]:starts[net.owner[i]]<=l)loose|=1u<<i;
        for(int i=0;i<16;i++){
            V &piece=cells[l*16+i];
            unsigned bits=unsigned(piece.x);
            if(!bits)break;
            piece.y=float(bool(bits&loose));piece.z=float(bool(bits&~loose));
        }
    }
    p[0]={float(worst),reserve,float(width)};
}
// Incremental bearing reactions above the static gravity equilibrium.
// Solve both ends before integrating any support (Jacobi update).
inline void bearings(V *p,int bodies,int step,bool geometric=false,Kernel::BearingHinge *sockets=nullptr,
                     SupportSweep *sweep=nullptr,bool span_law=true,office_solver::Spatial *space=nullptr,Kernel *owner=nullptr) {
    float dt=p->x;
    const bool defer=geometric && sockets && sweep && sweep->begin_trial(bodies,step);
    const bool maxwell=sweep && sweep->relaxes();
    const bool cycle=geometric && sockets && sweep && sweep->reclosure && sweep->use_axes()
                  && !defer && !sweep->bend_slip;
    const bool local_return=cycle && space;
    if(local_return){
        // The compressed branch follows relative motion at each joint,
        // with zero stress at first seating. Loaded office periods on
        // the spatial path are 10-14 s (successive half cycles 5-7 s).
        constexpr float loss_peak_hz=.085f;
        sweep->retention=1.f/(1.f+6.28318530718f*loss_peak_hz*dt);
    }else if(cycle)sweep->cycle(p,bodies);
    if(maxwell)sweep->begin_relaxation(dt);
    V history[256];
    float axial_load[256]{};
    bool air[256]{};
    V first[256]{};
    for(int i=0;i<bodies;i++){
        V *q=p+1+13*i;
        history[i]=q[11];
        if(sweep)sweep->rows[i].k=sweep->micro_k[i]=0;
        if(maxwell && q[7].z!=-1)sweep->viscous[i]={};
        bool suspended=geometric && q[7].z==-1 && q[12].z<0;
        air[i]=suspended;
        if(geometric && q[7].z==-1)axial_load[i]=max(0.f,q[12].z);
        if(local_return && (axial_load[i]<=0 || q[7].y<=0 || (i>=step && q[7-13*step].z!=-1)))
            sweep->returning[i].active=false;
        q[11]=q[12]={};
        // The supported integrator uses this same inertial mass floor.
        if(suspended){
            q[11].y=-9.81f*max(1.f,q[7].x);
            if(sweep && sweep->has_centroid[i]){
                V axis=sweep->bearing_origin[i], r=sweep->gravity_arm[i];
                r.x+=axis.x-q[8].x; r.z+=axis.z-q[8].z;
                q[12]=(M(q)*r).cross(q[11]);
            }
        }
    }
    // Sum incremental first moments about the original stress-free
    // column line. Use the deformed tributary centres, including the
    // setback. The difference in successive axial reactions is the
    // weight added by this storey. A free section has no static preload.
    if(geometric)for(int i=bodies-1;i>=0;--i){
        if(axial_load[i]<=0)continue;
        V *q=p+1+13*i;
        float above=i+step<bodies?axial_load[i+step]:0;
        V shift=q[4]-q[8];
        first[i]=shift*max(0.f,axial_load[i]-above);
        if(above>0)first[i]+=first[i+step];
    }
    for(int i=0;i<bodies;i++){
        V *q=p+1+13*i;
        if(q[7].z!=-1)continue;
        Body a{q},lower{i>=step?q-step*13:nullptr};
        bool attached=lower.p&&lower.p[7].z==-1;
        V base=q[8]-V{0,3.6f,0};
        // On a suspended socket there is no static eccentric couple.
        // Sample both endpoints and apply their common reaction at the
        // remaining footprint, retaining q[4] as the inertial centre.
        if(sweep && (sweep->has_centroid[i] || (attached && air[i] && sweep->air_centroid))){
            V origin=sweep->bearing_origin[i];
            if(origin.y>0){base.x=origin.x;base.z=origin.z;}
        }
        V end=a.point(base);
        V origin=attached?lower.point(base):base;
        V at=(end+origin)*.5f;
        V vel=a.speed(at),angle=q[10],rate=q[6];
        if(attached){
            vel=vel-lower.speed(at);angle=angle-lower.p[10];rate=rate-lower.p[6];
        }
        auto [crush,budget,weight]=history[i];
        float section=q[7].y;
        if(geometric && ((!attached && i>=step) || section<=0)) {
            if(maxwell)sweep->viscous[i]={};
            // No column ends in mid-air. A bridging floor is now supported
            // only by real horizontal links, until the graph hands it off.
            // A failed seat either has a direct gravity term above or
            // has transferred that weight laterally in gravity_net().
            q[8]={};
            q[9]={crush,0,0};
            continue;
        }
        float scale=max(1.f,q[7].x)*(geometric?section:max(.18f,section));
        // A joint moves with its lower socket. Both its permanent set
        // and its tangential slip live in this material basis. Using
        // absolute rotation-vector subtraction creates false twist.
        const V world[3]={{1,0,0},{0,1,0},{0,0,1}};
        const M seat=attached&&geometric?lower.basis():M(world);
        if(attached&&geometric){
            M m=a.basis();
            V x=seat.local(m.x),y=seat.local(m.y),z=seat.local(m.z);
            V w{y.z-z.y,z.x-x.z,x.y-y.x};
            float sn=w.len();
            angle=sn>1.e-6f?w*(std::atan2(sn,x.x+y.y+z.z-1)/sn):w*.5f;
            rate=seat.local(rate);
        }
        V relative=end-origin;
        if(sweep){
            if(attached)relative=a.relative(lower,base);
            else relative=(q[0]-world[0])*base.x+(q[1]-world[1])*base.y+
                (q[2]-world[2])*base.z+q[3];
        }
        V delta=seat.local(relative+vel*dt);
        delta.y+=crush;
        // An unsupported storey pair can drift by column bending as well
        // as seat slip. Use the same series flexibility in both branches
        // of the restoring force and its implicit derivative.
        static const bool frame_columns=[]{
            const char *s=std::getenv("CQ_COLUMNS");
            return s ? s[0]=='1' : office_solver::selected()!=office_solver::original;
        }();
        const auto shape=owner?owner->spatial.section[i]:MemberSway::Section{};
        float lateral=span_law&&attached&&((air[i]&&air[i-step])||frame_columns)?
            MemberSway::series(1050,2450,shape).k:1050.f;
        V f=V{lateral*delta.x,2450*delta.y,lateral*delta.z}*(-scale);
        float axial_k=2450.f*scale;
        if(defer)sweep->save_foot(i,at,delta,scale,lateral,sweep->axial_cycle && axial_load[i]>0);
        if(sweep && sweep->axial_cycle && sweep->cyclic_enabled>=4 && axial_load[i]>0)
            f.y+=sweep->axial(i,delta.y,axial_k);
        // The axial lever of separated columns is integrated below
        // from their covariance. Do not put that same floor footprint
        // into each individual column again. Its fixed-end tangent is
        // 4 EI/L with I/A = width^2/12. Torsion is a separate mode.
        const float column_k=frame_columns && attached && geometric && sweep && sweep->use_axes()
             ?2450.f*shape.side*shape.side/3.f :14500.f;
        V flex=(angle+rate*dt)*(-column_k*scale);
        flex.y=-(angle.y+rate.y*dt)*14500.f*scale;
        float bend_loss=0;
        if(geometric && sockets) {
            // Return map on the intact section before it becomes a Jolt
            // body. Only plastic curvature spends the tensile work budget.
            auto &hinge=sockets[i];
            hinge.plastic_step={};
            float k=column_k*scale;
            if(sweep)sweep->column_k[i]=column_k;
            const bool axes=sweep && sweep->use_axes();
            flex+=hinge.rest*k;
            // Flexure of individual columns and axial action of the
            // separated feet work in parallel. Condense the incremental
            // couple against the two rotating masses at this joint.
            if(sweep && sweep->cyclic_enabled>=3){
                V R=sweep->radii[i];
                V E=angle+rate*dt-hinge.rest;
                float inv=1/max(1.f,q[7].x)+(attached?1/max(1.f,lower.p[7].x):0.f);
                float stiff=2450.f*scale;
                float a=dt*dt*inv*stiff/18.f;
                float det=max(0.f,R.x*R.z-R.y*R.y);
                float gain=stiff/(1+a*(R.x+R.z)+a*a*det);
                V moment={(R.x+a*det)*E.x+R.y*E.z,0,R.y*E.x+(R.z+a*det)*E.z};
                V strain={E.x,0,E.z};
                if(axes)
                    sweep->section_frame(i,{k+gain*(R.x+a*det),gain*R.y,k+gain*(R.z+a*det)});
                else k+=gain*moment.dot(strain)/max(1.e-16f,strain.dot(strain));
                flex=flex-moment*gain;
            }
            V bending{flex.x,0,flex.z};
            float trial=bending.len();
            float strength=11.2f*weight/.14f;
            float yield=strength*max(.12f*section,budget);
            if(trial>yield && k>0 && strength>0) {
                V excess=bending*(1-yield/trial);
                V plastic=axes?sweep->axes[i].compliance(excess):bending*((1-yield/trial)/k);
                hinge.rest=hinge.rest-plastic;
                flex=flex-(axes?excess:plastic*k);
                if(axes){
                    // Round the permanent set toward the admissible side
                    // of the yield surface. Repeating the same orientation
                    // must not create additional work through float error.
                    V e=angle+rate*dt-hinge.rest;
                    auto &b=sweep->axes[i];
                    V u=b.strain(e);
                    V m=b.couple({u.x*b.kx,0,u.z*b.kz});
                    if(m.len()>yield)
                        hinge.rest+=V{e.x,0,e.z}*(1-yield/m.len());
                }
                float work=axes?max(0.f,flex.dot(plastic)):yield*plastic.len();
                hinge.work+=work;
                // Same extreme-fibre gauge and pullout stroke as below.
                hinge.damage=min(1.f,hinge.damage+work/(strength*(.52f/1.8f)));
                hinge.plastic_step=plastic*(-yield/(strength*(.52f/1.8f)));
            }
            if(sweep){
                V elastic=angle+rate*dt-hinge.rest;
                if(defer)sweep->save_bend(i,elastic);
                flex+=axes?sweep->section_cycle(i,elastic,k):sweep->cyclic(i,elastic,k);
                // Adjacent masses always share an implicit increment.
                // A stationary, stress-free foundation is a prescribed
                // boundary. It must see a local strain, velocity or
                // eccentric load before it can return a ground couple.
                if(!attached && flex.dot(flex)==0 && f.dot(f)==0 && q[9].dot(q[9])==0)
                    sweep->tangent[i]=0;
                if(sweep->cyclic_enabled>=6){
                    // Orthogonal compression struts carry reversed drift,
                    // in parallel with the elastic reinforcing skeleton.
                    auto &h=sweep->struts[i];
                    float slope=sweep->cyclic_enabled==6?2.f:3.f;
                    const float share=SupportSweep::strut_share(section,sweep->cyclic_enabled);
                    float ks=lateral*scale*share;
                    f.x+=ks*sweep->face(delta.x,h.slip[0].x,h.slip[1].x,ks,slope);
                    f.z+=ks*sweep->face(delta.z,h.slip[0].z,h.slip[1].z,ks,slope);
                    if(sweep->microslip && sweep->return_steel && axial_load[i]>0){
                        // Three slider forces scale with compression. Limit
                        // each branch stiffness to half the seat stiffness.
                        constexpr float per_metre=.5f;
                        float unit=min(lateral*scale,axial_load[i])*per_metre;
                        sweep->micro_k[i]=unit;
                        f.x-=sweep->micro[i][0].force(delta.x,unit,sweep->slip_work);
                        f.z-=sweep->micro[i][1].force(delta.z,unit,sweep->slip_work);
                    }
                    if(sweep->twist_loop)
                        flex.y+=sweep->torsional(i,angle.y+rate.y*dt-hinge.rest.y,scale,section);
                    if(maxwell){
                        auto &v=sweep->viscous[i];
                        float shear_core=.15f*min(1.f,section)*lateral*scale;
                        float axial_core=2450.f*scale*(sweep->axial_cycle && axial_load[i]>0?.25f:1.f);
                        float polar=sweep->radii[i].x+sweep->radii[i].z;
                        float turn_core=14500.f*scale;
                        if(sweep->twist_loop)turn_core-=share*scale*min(14500.f,1050.f*polar);
                        f+=sweep->relax(v.motion,delta,{shear_core,axial_core,shear_core});
                        flex+=sweep->relax(v.turn,angle+rate*dt-hinge.rest,{.01f*k,turn_core,.01f*k});
                    }
                }
            }
            bend_loss=hinge.damage;
            // Elastic skeleton in parallel with a friction slider on
            // the cracked share. Return to the Coulomb cone, spending
            // work only on additional slip, never on common velocity.
            if(section<1.f){
                float ks=lateral*scale*(1.f-section);
                float normal=max(0.f,axial_load[i]+f.y);
                float limit=.55f*normal*(1.f-section);
                V tangential{delta.x,0,delta.z};
                V trial_force=(tangential-hinge.slip)*ks;
                V drag=trial_force.cap(limit);
                V sliding=(trial_force-drag)*(1.f/ks);
                hinge.slip+=sliding;
                hinge.friction+=limit*sliding.len();
                f=f+tangential*ks-drag;
            }
        }
        // The clamped return branch acts on relative deformation at the
        // bearing. B and its transpose map strain and moment through the
        // same section coordinates as the elastic solve. The dissipation
        // is local; neither the world velocity nor gravity is scaled.
        float contact_k=0;
        if(cycle && (local_return || sweep->sway.returning)){
            auto &r=sweep->returning[i];
            if(axial_load[i]>0 && (!local_return || axial_load[i]+f.y>0)){
                auto &a=sweep->axes[i];
                float keep=sweep->retention;
                V e=angle+rate*dt-sockets[i].rest;
                V u=a.strain(e);
                u.y=e.y;
                r.engage(delta,u);
                // One quarter of the closed tangent. Translation and twist
                // have slope three, flexural fibres have slope twelve.
                contact_k=.25f*lateral*scale;
                float kn=.25f*2450.f*scale;
                f+=-r.advance(delta,r.slide,V{contact_k,kn,contact_k}*3.f,keep,sweep->relaxation_work);
                V stiffness={a.kx*3,.75f*14500.f*scale,a.kz*3};
                V mf=r.advance(u,r.angle,stiffness,keep,sweep->relaxation_work);
                flex+=-a.couple(mf);
                flex.y-=mf.y;
                a.dx=keep*stiffness.x;
                a.dz=keep*stiffness.z;
                sweep->tangent[i]+=keep*stiffness.y;
                contact_k*=keep;
                axial_k+=3*(kn*keep);
            }else {
                r.active=false;
                sweep->axes[i].dx=sweep->axes[i].dz=0;
            }
        }
        // Internal couples telescope: a rigid translation cancels, and
        // the upper joint returns its equal and opposite reaction here.
        // A projecting deck has an eccentric mass centre, not a diagonally
        // deformed post in the rest frame. Its load shift is already in
        // gravity_net; only the actual column chord contributes P-delta.
        const V head=sweep && sweep->has_centroid[i]?base+V{0,3.6f,0}:q[8];
        if(owner && owner->spatial.enabled && attached && axial_load[i]>0){
            // P-small-delta: the axial resultant follows the compressed
            // chord, not the undeformed vertical. End rotations already
            // enter the large-scale P-Delta moment below. Only the local
            // shear drift relative to that rotating socket belongs here.
            V chord=seat.local(a.point(head)-origin);
            float length=chord.len();
            if(length>0){
                float axial=max(0.f,axial_load[i]+f.y);
                f+=V{chord.x,0,chord.z}*(axial/length);
            }
        }
        V overturn=first[i]-(origin-base)*axial_load[i];
        // Each upper rotational DOF already returns a couple. Subtract
        // that share analytically, avoiding cancellation between large
        // first moments. Only the increment across this joint does work.
        V lever=a.point(head)-origin;
        V moment=seat*flex+q[9]+lever.cross({0,-axial_load[i],0});
        float compression=f.y;
        f=seat*f;
        bool beam_column=space && attached && space->linked(i-step,i);
        if(!beam_column){
            a.add(at,f,moment);
            if(attached)lower.add(at,-f,-moment);
        }
        float stroke=3.6f*(.044f+.066f*section),closure=max(0.f,-seat.y.dot(vel)*dt);
        float bearing=max(0.f,compression),bending=V{flex.x,0,flex.z}.len();
        // Check the whole section against the unbalanced gravity
        // resultant as well as the internal restoring moment. These are
        // two measurements of the same bending demand, never additive.
        if(geometric)bending=max(bending,(q[9]+overturn.cross({0,-1,0})).len());
        // The terrain is a prescribed boundary, not another internal
        // support. Its reaction is set by the actual ground stroke.
        // Back-substituting a remote bending impulse into an undeformed
        // foundation would inject a net kick into the entire building.
        if(sweep && attached){
            float axial=seat.y.dot(relative);
            float drift=(relative-seat.y*axial).len();
            float gauge=1.8f*seat.y.cross(a.basis().y).len();
            float shear=max(bend_loss,clamp((drift-.18f)/.49f,0.f,1.f));
            if(sweep->lateral)sweep->set_shear(i,seat.x,seat.z,lateral*scale,delta,section);
            if(contact_k)for(auto &k:sweep->shear_k[i])k+=3*contact_k;
            sweep->rows[i]={at,seat.y,axial_k,compression,-seat.y.dot(vel)*dt,
                weight,budget,crush,axial,gauge,shear,0,0,0};
            q[8]={0,bending,0};
            if(beam_column){
                auto &row=sweep->rows[i];
                auto &h=sockets[i];
                if(air[i] && air[i-step]){
                    unsigned pins=owner->mask[i]&owner->mask[i-step];
                    float total=0;
                    for(unsigned j=pins;j;j&=j-1)total+=space->area[owner->cell(i,std::countr_zero(j))];
                    for(;pins;pins&=pins-1){
                        int id=owner->cell(i,std::countr_zero(pins));
                        V pin=owner->net.piers[id];pin.y=base.y;
                        if(space->area[id]>0)
                            space->column(i-step,i,id,pin,h.rest,h.slip*max(0.f,1-section),crush,scale*space->area[id]/total,h.damage);
                    }
                }
                else {
                    // Same unloading slope as the implicit socket solve.
                    // Losing the cyclic derivative here makes unloaded
                    // cantilevers alternate between two velocities.
                    auto axes=sweep->axes[i];
                    V kr{column_k*scale,14500*scale,column_k*scale};
                    float coupling=0;
                    if(sweep->use_axes() && axes.kx>0){
                        constexpr float slope=12.f;
                        float kx=slope*axes.kx+axes.dx;
                        float kz=slope*axes.kz+axes.dz;
                        kr.x=kx;
                        kr.z=kz;
                        coupling=axes.c;
                    }
                    kr.y=max(kr.y,sweep->tangent[i]);
                    V k{lateral*scale,axial_k,lateral*scale};
                    if(sweep->lateral){
                        k.x=max(k.x,sweep->shear_k[i][0]);
                        k.z=max(k.z,sweep->shear_k[i][1]);
                    }
                    space->material(i-step,i,at,f,moment,k,kr,coupling);
                }
                // The legacy sweep must not apply these joints again.
                space->pressure[i]=row.k;
                row.k=0;
                sweep->tangent[i]=0;
            }
            continue;
        }
        float axial=.14f*bearing/max(.001f,weight);
        float overload=max(0.f,axial-max(.12f,budget));
        crush=min(stroke,crush+min(closure,overload*weight/(.14f*2450*scale)));
        float stress=axial+.14f*bending/(11.2f*max(.001f,weight));
        float demand=min(stress,.60f*budget)+crush/stroke*(.41f*budget+.04f);
        if(crush>=stroke)demand=max(demand,budget+.50f);
        q[8]={bearing,bending,closure};
        // Relative end drift in the bearing frame. Subtracting the
        // common rotation by sampling the same material point on both
        // ends avoids mistaking rigid sway for a shear failure.
        V gap=end-origin;
        V axis=attached?lower.basis().y:V{0,1,0};
        float drift=(gap-axis*axis.dot(gap)).len();
        float shear=geometric?clamp((drift-.18f)/.49f,0.f,1.f):0;
        if(geometric){
            // Check opposite fibres as well as the neutral line. A
            // stack can rock until the tensile side opens while shear
            // at the pivot is still almost zero. Use a half-bay gauge
            // with the shortened length as the new unstressed chord.
            float axial_gap=gap.dot(axis)+crush;
            float gauge=1.8f*axis.cross(a.basis().y).len();
            float pull=clamp((axial_gap+gauge-.16f)/.52f,0.f,1.f);
            float bearing_loss=clamp((gauge-axial_gap-.24f)/.49f,0.f,1.f);
            shear=max({shear,pull,bearing_loss,bend_loss});
        }
        q[9]={crush,demand,shear};
    }
}

inline void Kernel::run(V *p,int n) {
    if(p->x==-62 && n==2){
        p[0]={float(spatial.enabled),float(spatial.frames),float(spatial.peak)};
        p[1]={float(spatial.projections),float(spatial.bridges),529};
        return;
    }
    if(p->x==-61 && n==3){
        auto &g=graph_solver;
        p[0]={float(g.mode),float(g.solved),float(g.failed)};
        p[1]={float(g.redirected),g.peak,float(g.iterations)};
        p[2]={float(g.constraints),float(g.flex),0};
        return;
    }
    if(p->x==-60 && net.live && p->y>=0 && p->y<bodies){
        air::material(p,n,net.grid[int(p->y)]);
        return;
    }
    if(p->x==-59 && n==1+13*bodies && net.live){
        equilibrium.bind(p,bodies);
        p[0]={59,float(equilibrium.count),0};
        return;
    }
    if(p->x==-58){air::material(p,n);return;}
    if(p->x==-57){office::window_candidates(p,n);return;}
    if(p->x==-56 && net.live && n>=513 && n<=897){
        net.commit_rims(p+1,p+513,n-513);return;
    }
    if(p->x==-52 && net.live){air::solve(net,p,n);return;}
    if(p->x==-20 && (n==17||n==273||n==529) && !net.live){
        net.build(p,n>=273);
        if(n==529 && net.width==16){
            for(int id=0;id<256;++id){
                V extent=p[273+id];
                if(extent.x>0 && extent.y>0 && extent.x==extent.z)
                    spatial.section[id]={extent.x,extent.y};
            }
        }
        if(spatial.enabled){
            if(!std::getenv("CQ_BOND_LAW"))net.bond_law=true;
            if(!std::getenv("CQ_FINITE_TURN"))net.finite_turn=true;
        }
        bodies=net.width*16;start=1+body_size*bodies;return;
    }
    if((p->x==-25||p->x==-26||p->x==-53) && net.live && p->y>=1 && p->y<=16 && n==1+int(p->y)*(net.width*4+48)){
        material_edges(p+1+int(p->y)*net.width*4,int(p->y)*16);
        int rows=int(p->y)*net.width;
        float sections[256]{};
        gravity_net(p,net,route_load,local_release,p->x!=-25,&support_sweep,sections,&graph_solver,spatial.enabled?&spatial:nullptr);
        equilibrium.publish(p,rows,sections);
        return;
    }
    if(p->x==-21 && net.live && p->y>=1 && p->y<=16 && n==1+int(p->y)*(net.width*4+16)){
        gravity_net(p,net,route_load,local_release);return;
    }
    if(p->x==-22 && net.live && n==1+30*bodies){
        net.weld(p,mask,patch);
        for(int i=0;i<bodies;i++)fit[i].active=p[1+4*bodies+26*i].y>.0001f;
        return;
    }
    if(p->x==-19 && (n-1)%5==0 && n<=2561){
        for(auto &s:strips)s.live=false;
        for(int j=1;j<n;j+=5){
            auto [a,b,id]=p[j];
            if(!(a>=0&&a<bodies&&b>=0&&b<bodies&&id>=0&&id<512))continue;
            strips[int(id)]={p[j],p[j+1],p[j+2],p[j+3],p[j+4],true};
        }
        return;
    }
    if(p->x==-16 && n==((net.live?51*4*bodies:texture_floats)+2)/3){surface_map(p);return;}
    if(p->x==-15){office::candidates(p,n);return;}
    if(p->x==-14){office::pick(p,n,net.live);return;}
    if(p->x==-13){office::plumes(p,n);return;}
    if(p->x==-12 && n%5==1){ refit(p,n);return; }
    if(p->x==-11 && n==73) { diaphragm(p);return; }
    if(p->x==-6 && p->y>=0 && p->z>=1 && p->z<=3072 && p->y<=(n-1)/7 && n==1+int(p->z)*4){
        office::bars(p,int(p->y),int(p->z));return;
    }
    if(p->x==-7 && (n-1)%8==0 && p->y>0 && p->y<1){
        office::folds(p,n,p->y);return;
    }
    if(p->x==-54){
        // A support pass is a sequence of the existing -18 packets.
        // Validate the complete layout before advancing any epochs.
        int groups=0;
        for(int j=1;j<n;){
            if(!(p[j].x==-18 && p[j].y>=1 && p[j].y<=256 &&
                 p[j].y==int(p[j].y)))return;
            int length=5+6*int(p[j].y);
            if(length>n-j)return;
            j+=length;
            ++groups;
        }
        if(float(groups)!=p->y)return;
        for(int j=1;j<n;){
            int count=int(p[j].y),length=5+6*count;
            p[j].y=0;
            run(p+j,length);
            p[j].x=float(count);
            j+=length;
        }
        p->x=float(groups);
        return;
    }
    if(p->x==-18 && n>=11 && (n-5)%6==0){
        V members[4]{};
        int ids[4]{};
        V dims[4]{};
        int count=net.live && n<=29?(n-5)/6:0;
        for(int i=0;i<count;i++){
            V *r=p+5+i*6;
            members[i]=r[0];dims[i]=r[4];
            ids[i]=r[5].z>=1&&r[5].z<=256?int(r[5].z)-1:-1;
        }
        office::columns(p,n);
        // This token is carried as a float in the material packet.
        if(++post_epoch>0x7fffff)post_epoch=1;
        p[0].z=count ? float(post_epoch):0;
        for(int i=0;i<count;i++){
            V *r=p+5+i*6;
            if(ids[i]<0||!(r[4].x>0))continue;
            auto &d=posts[ids[i]];
            std::copy_n(r,4,d.frame);
            d.epoch=float(post_epoch);d.loss=r[4].y;
            d.axis[0]=r[0]*dims[i].y;d.axis[1]=r[1]*r[4].x;d.axis[2]=r[2]*dims[i].z;
            d.base=M(r)*members[i]+r[3];
            d.loaded=d.base+r[1]*(.5f*r[4].y);
            d.valid=true;
        }
        return;
    }
    if(p->x==-8 && n>=11 && (n-5)%6==0){office::posts(p,n);return;}
    if(p->x==-10 && n>=19 && n<=259 && (n-3)%16==0){
        for(float x:{p[1].x,p[1].y,p[1].z,p[2].x})if(!(x>=0&&x<=16))return;
        office::credit(p,n);return;
    }
    if(p->x==-9 && n>=9 && (n-4)%5==0){office::transfer(p,n);return;}
    if(p->x==-5 && n%4==1){
        project(p,n);return;
    }
    if(p->x==-4 && n==1089){
        resolve_panels(p);return;
    }
    if(p->x==-1 && n==17 && p->y>=0 && p->y<=65535){
        p->z=float(cut(p+1,int(p->y)));return;
    }
    if(p->x==-3 && n%3==1){
        // Match each blow to its own contact normal and eccentricity.
        // A split carries both the impact location and the remaining energy.
        for(int i=1;i<n;i+=3){
            auto [speed,flat,tier]=p[i];
            auto [offset,strength,grain]=p[i+1];
            auto [position,threshold,material]=p[i+2];
            float arm=min(.5f,std::abs(offset));
            float stress=speed*(1.22f-.51f*flat+.26f*arm)/(1+.55f*tier);
            float f=clamp(.5f+.56f*offset+.20f*(grain-.5f),.24f,.76f);
            if(material==3 && position>0)
                f=clamp(std::round(f/position)*position,.23f,.77f);
            p[i]={speed>threshold && stress>strength?stress:0.f,f,arm};
        }
        return;
    }
    if(p->x==-2 && n%3==1){
        for(int i=1;i<n;i+=3){
            V d=p[i+1]-p[i];
            auto [gauge,s,set]=p[i+2];
            float extension=max(0.f,d.len()-gauge-set);
            float yield=.16f+.08f*s,capacity=.86f+1.28f*s;
            float stroke=clamp(extension-yield,0.f,max(0.f,capacity-set));
            set+=stroke;
            bool failed=set>=capacity-.0001f;
            float pull=failed?0:s*min(1.f,extension/yield)*(1-.65f*set/capacity);
            p[i]=d.unit();p[i+1]={pull,set,stroke*s};p[i+2].x=float(failed);
        }
        return;
    }
    // Game batches include raw section data; the compact 14-row form
    // remains available to direct solver clients and parity tests.
    bool raw=p->z<0;
    const V *sections=nullptr;
    if(net.live && raw && p->x>0 && p->x<1 && p->y<=-1 && p->y>=-1-bodies && p->z>=-512){
        p->y=-1-p->y;
        int first=start+stride*int(p->y),count=int(-p->z),end=first+19*count;
        if(end>n||!gather(p+first,p+end,count,n-end))return;
        if(sparse_events)sections=p+end+count;
        n=end;
    }
    if(raw)p->z=-p->z;
    if(n<start||!(p->x>0&&p->x<1)||!(p->y>=0&&p->y<=bodies&&p->z>=0&&p->z<=512))return;
    int count=int(p->y)+int(p->z);
    if(n!=start+stride*count+(raw?5*int(p->z):0))return;
    std::fill_n(links,bodies,0);
    if(net.live){
        equilibrium.bind(p,bodies);
        net.have_beam_frame=true;
        std::fill_n(net.bonded,512,false);
        if(net.lip_weld)std::fill_n(net.opening,512,0.f);
        if(net.bond_law && net.lip_weld)std::fill_n(net.opening_bias,512,0.f);
        std::copy_n(suspended_span,bodies,developed);
        std::fill_n(suspended_span,bodies,false);
    }
    begin(p);
    auto *sweep=implicit_support&&net.live?&support_sweep:nullptr;
    if(net.live && series_anchor) for(int i=0;i<bodies;i++) {
        const V *q=p+1+13*i;
        float load=max(0.f,q[12].z), weight=max(1.f,q[7].x)*9.81f;
        hanging[i]=q[7].z==-1 && q[12].z<0.f;
        bearing_share[i]=q[7].z==-1?clamp(q[7].y,0.f,1.f)*load/(weight+load):0;
    }
    auto *space=net.live && spatial.enabled && sweep && spatial.begin(p,bodies)?&spatial:nullptr;
    bearings(p,bodies,net.width,net.live,sockets.data(),sweep,span_law,space,this);
    // Packet rows are overwritten by the material update. Retain only
    // section weights, then apply curvature on the *current* load graph.
    // A pulled-out anchor must not see a last impulse across the opening.
    // A crossing is a material edge just like a pair of free decks.
    // Bind the suspended end's mass to the same curvature and coupled
    // equations. Restore the section lanes before the support sweep.
    struct Transition { V *top; V state[4]; };
    Transition mixed[256];
    int bound[256]{};
    int transitions=0;
    auto exchange=[](V *top,V *state){
        for(int k=0;k<4;k++)std::swap(top[7+k],state[k]);
    };
    float strength[256]{};
    // Pack active tear events into unused output lanes in reverse
    // registration order. Reactions on intact seams have already been
    // integrated; the script needs only eventful or retired strips.
    int last=-1;
    double hidden_work=0;
    V peaks{};
    auto emit=[&](V *edge,int i){
        edge[16].x=float(last);last=i-int(p->y);
    };
    for(int i=0;i<count;i++){
        V *edge=p+start+stride*i+(raw?5*max(0,i-int(p->y)):0);
        if(raw && i>=p->y && edge->x<0 && !hydrate(edge)){
            bool removed=edge->x==-513;
            edge[0]={}; edge[2]={}; edge[10]={}; edge[18]={-1,0,0};
            if(net.live&&removed)emit(edge,i);
            continue;
        }
        if(i<p->y)edge[13]={};
        auto [a,b,id]=edge[0];
        if(!(a>=0&&a<bodies&&b>=0&&b<bodies&&id>=0&&id<512))continue;
        Body lhs{p+1+int(a)*body_size},rhs{p+1+int(b)*body_size};
        const bool coupled=space && space->linked(int(a),int(b));
        V f0=lhs.p[11],t0=lhs.p[12],f1=rhs.p[11],t1=rhs.p[12];
        auto constrain=[&](V point,float linear,float normal,float bend){
            V f=rhs.p[11]-f1,t=rhs.p[12]-t1-(point-rhs.p[4]).cross(f);
            lhs.p[11]=f0;lhs.p[12]=t0;rhs.p[11]=f1;rhs.p[12]=t1;
            float m=1/(space->body[int(a)].inv+space->body[int(b)].inv);
            space->material(int(a),int(b),point,f,t,V{linear,normal,linear}*m,V{bend,bend,bend}*m);
        };
        if(i<p->y){
            V pin=edge[1],seats[4]={edge[3],edge[4],edge[5],edge[6]};
            float section=edge[2].x;
            if(int(b)==int(a)+net.width)
                strength[int(b)]=clamp(edge[2].x*(1-edge[2].z),0.f,1.f);
            const bool low_frame=lhs.p[7].z==-1,high_frame=rhs.p[7].z==-1;
            if(net.live && low_frame!=high_frame){
                // A moving contact band can be bounded by a suspended
                // socket on either side. The same frame mass may border
                // two bands. Register it once for the coupled solve.
                int slot=int(low_frame?a:b);
                if(slot>=256)return;
                if(!bound[slot]){
                    if(transitions>=bodies)return;
                    auto &t=mixed[transitions++];
                    bound[slot]=transitions;
                    t.top=low_frame?lhs.p:rhs.p;
                    float inv=1.f/max(1.f,t.top[7].x),r=inv/18.f;
                    t.state[0]={inv,0,-1};
                    t.state[1]={r,0,0};
                    t.state[2]={0,r,0};
                    t.state[3]={0,0,r};
                }
                auto &boundary=mixed[bound[slot]-1];
                exchange(boundary.top,boundary.state);
                vertical(edge,lhs,rhs,uprights[int(b)],p->x,coupled?space:nullptr);
                exchange(boundary.top,boundary.state);
            }else vertical(edge,lhs,rhs,uprights[int(b)],p->x,coupled?space:nullptr);
            auto &joint=uprights[int(b)];
            if(coupled && !joint.broken && !joint.split){
                    float area=0;
                    for(V v:seats)area+=max(0.f,v.y);
                    if(area>0){
                        lhs.p[11]=f0;lhs.p[12]=t0;rhs.p[11]=f1;rhs.p[12]=t1;
                        float mass=1/space->body[int(b)].inv;
                        for(int h=0;h<4;h++)if(seats[h].y>0){
                            V root=pin+V{seats[h].x,0,seats[h].z};
                            int lane=cell(int(b),h);
                            space->column(int(a),int(b),lane,root,joint.set,joint.slip,joint.shortened[h],
                                mass*section*seats[h].y/area*(1-.72f*joint.damage[h]),joint.damage[h]);
                        }
                    }
            }
        }
        else {
            auto &beam=beams[int(id)];
            if(raw){
                if(net.bond_law || net.graded_front || graph_solver.flex || (rc_bays && net.width==16)){
                    float width=std::abs(edge[3].x)>.5f?edge[18].z:edge[18].x;
                    float rim=edge[4].z;
                    beam.strip.variance=DiaphragmStrip::second(width,rim>=0&&rim<=65535?unsigned(rim):0);
                }
                section(edge,lhs,rhs);edge[13]=edge[17];
            }
            float old_damage=beam.bond.damage;
            V edge_axis=edge[3];
            V lip_a=edge[1],lip_b=edge[2];
            transverse(edge,lhs,rhs,beam,p->x);
            if(raw)edge[16].z=1.f-beam.span_law.remaining();
            if(spatial.enabled && raw)edge[16].y=beam.first_tip;
            if(coupled && !beam.broken){
                float grip=max(.01f,1-beam.bond.damage);
                constrain((lhs.point(lip_a)+rhs.point(lip_b))*.5f,164*grip,720*grip,555*grip);
            }
            if(net.live){
                if(!beam.broken){
                    net.bonded[int(id)]=true;
                    if(net.lip_weld)net.opening[int(id)]=beam.bond.damage;
                    if((graph_solver.flex || (rc_bays && net.width==16)) && net.lip_weld){
                        // Secant stiffness loss is not the length of a
                        // crack. Transfer the actual two tip advances.
                        auto &strip=beam.strip;
                        net.opening[int(id)]=beam.bond.advance;
                        net.opening_bias[int(id)]=(strip.ends[1].advance-strip.ends[0].advance)*.5f;
                        net.tip_field=true;
                    }else if(net.bond_law && net.lip_weld)
                        net.opening_bias[int(id)]=(beam.strip.ends[1].damage-beam.strip.ends[0].damage)*.5f;
                    else if(raw && net.graded_front && net.lip_weld && beam.bond.damage>old_damage &&
                            (net.graded_front==1 || edge[18].z<1.f || net.opening_bias[int(id)]!=0)){
                        // Compare opposite material corners, excluding
                        // compression. Normal and tangent follow the frame.
                        bool across_x=std::abs(edge_axis.x)>.5f;
                        V normal=((lhs.basis()*edge_axis)+(rhs.basis()*edge_axis)).unit();
                        V jump=lhs.relative(rhs,lip_b)+lhs.basis()*(lip_a-lip_b);
                        // For a chipped web the remaining voxel mask owns
                        // the centroid and second moment of this section.
                        float lever=std::sqrt(max(0.f,beam.strip.variance));
                        V arm=(across_x?lhs.basis().z-rhs.basis().z:lhs.basis().x-rhs.basis().x)*lever;
                        auto energy=[&](V d){
                            d=d-normal*min(0.f,d.dot(normal));
                            return d.dot(d);
                        };
                        float &bias=net.opening_bias[int(id)];
                        bias=MaterialNet::split_damage(old_damage,bias,beam.bond.damage,
                                                       energy(jump-arm),energy(jump+arm));
                    }
                    if(lhs.p[7].z!=-1 && rhs.p[7].z!=-1)
                        suspended_span[int(a)]=suspended_span[int(b)]=true;
                }
                peaks={max(peaks.x,edge[0].x),max(peaks.y,edge[0].y),max(peaks.z,edge[10].z)};
                if(raw && (beam.broken||beam.cracked)){
                    auto &stage=sent_rim[int(id)];
                    V lip=edge[9];
                    bool notify=!sections || beam.broken || edge[10].y>0 ||
                        lip.z>stage || (edge[0].z>1 && edge[2].z<.29f);
                    if(!notify){
                        // A new fold needs at least .19*sqrt(.12) m.
                        // An existing fold consumes even tiny loads.
                        // A larger load in this same step dominates it
                        // because LocalFold::strain retains the maximum.
                        for(int k=0;k<2;++k){
                            float value=k?lip.y:lip.x;
                            if(value==0)continue;
                            int cell=int(k?edge[17].y:edge[17].x);
                            if(unsigned(cell)>=256 || sections[2*cell+1].z!=0 ||
                               std::abs(value)>=.065f){notify=true;break;}
                        }
                    }
                    if(notify){
                        stage=std::max(stage,uint8_t(lip.z));
                        emit(edge,i);
                    }else hidden_work+=edge[10].x;
                }
            }
            int axis=int(a)^int(b);
            if(!beam.broken&&(axis==1||axis==2)){
                int bit=axis<<(edge[13].z>.5f?2:0);
                links[int(a)]|=bit;links[int(b)]|=bit;
            }
        }
    }
    if(p->y>1 && !space){
        for(int j=0;j<transitions;++j)exchange(mixed[j].top,mixed[j].state);
        curvature(p,strength);
        if(net.live)couple(p,int(p->y),p->x);
        for(int j=transitions;j--;)exchange(mixed[j].top,mixed[j].state);
    }
    if(sweep)sweep->solve(p,bodies,net.width);
    if(space){
        int step=net.width;
        for(int i=step;i<bodies;i++){
            if(space->pressure[i])strength[i]=p[1+i*body_size+7].y*(1-sockets[i].damage);
            else if(uprights[i].broken||uprights[i].split)strength[i]=0;
            else {
                float area=0,remaining=0;
                for(unsigned m=mask[i];m;m&=m-1){
                    int h=std::countr_zero(m),id=cell(i,h);
                    float a=space->area[id];
                    auto &post=space->fibres[id];
                    area+=a;
                    remaining+=a*max(0.f,1-max({post.crushed/.43f,post.pulled/.62f,uprights[i].damage[h]}));
                }
                strength[i]*=area>0?remaining/area:0;
            }
        }
        for(int i=step;i+step<bodies;i++){
            float solid=min(strength[i],strength[i+step]);
            if(solid<=0 || !space->linked(i-step,i) || !space->linked(i,i+step))continue;
            Body x{space->body[i-step].q},y{space->body[i].q},z{space->body[i+step].q};
            // A curvature stencil needs the same physical shaft on all
            // three floors. Never bridge a torn panel by slot number.
            unsigned through=mask[i-step]&mask[i]&mask[i+step];
            float total=0;
            V centre{};
            for(;through;through&=through-1){
                int h=std::countr_zero(through);
                float area=min(space->area[cell(i,h)],space->area[cell(i+step,h)]);
                centre+=net.piers[cell(i,h)]*area;total+=area;
            }
            if(total<=0)continue;
            centre=centre*(1/total);
            constexpr float pitch=3.6f; // slab-to-slab, not clear post length
            centre.y=(i/step+1)*pitch;
            V dy{0,pitch,0};
            auto permanent=[&](int row){
                return space->pressure[row]?sockets[row].slip*sockets[row].sliding:uprights[row].slip;
            };
            V slip=x.basis()*permanent(i)-y.basis()*permanent(i+step);
            space->curves.push_back({i,step,{x.point(centre-dy),y.point(centre),z.point(centre+dy)},slip,solid});
        }
        space->solve(bodies,step);
        for(int i=0;i<bodies;i++)if(space->pressure[i]){
            auto &row=sweep->rows[i];
            row.k=space->pressure[i];
            SupportSweep::resolve_pressure(row,space->compression[i]-row.trial,p+1+i*body_size);
        }
    }
    if(net.live)socket_response(p);
    advance(p,p->x);
    if(net.live&&raw){
        p[start+stride*int(p->y)+15]={float(last),float(hidden_work),0};
        p[0]=peaks;
    }
}
