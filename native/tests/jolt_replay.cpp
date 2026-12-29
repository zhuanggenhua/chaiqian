// Standalone Jolt 5.4 contact harness. Inputs are produced by
// godot/tests/bed_native_export.gd. See Jolt/HelloWorld and Godot 4.6.1
// modules/jolt_physics/{spaces/jolt_space_3d,objects/jolt_body_3d}.cpp.
// Solver timings exclude shape construction and diagnostic body scans.
#include <Jolt/Jolt.h>
#include <Jolt/RegisterTypes.h>
#include <Jolt/Core/Factory.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Collision/GroupFilterTable.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/OffsetCenterOfMassShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>
#include <Jolt/Physics/Collision/Shape/ScaledShape.h>
#include <Jolt/Physics/Collision/Shape/StaticCompoundShape.h>
#include "../jolt_bearing.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <numeric>
#include <string>
#include <vector>

namespace {
using namespace JPH;
constexpr float dt=1.0f/90;
constexpr unsigned deck=1, parked=2, ccd=4, custom=8, reports=16;
[[noreturn]] void fail(const char *message) {
    std::fprintf(stderr,"JOLT_ERROR %s\n",message);
    std::exit(2);
}

struct Reader {
    std::ifstream input;
    template<class T> T read() {
        T v;
        if(!input.read(reinterpret_cast<char *>(&v),sizeof(v)))fail("short fixture");
        return v;
    }
    unsigned u() { return read<uint32_t>(); }
    float f() { float x=read<float>(); if(!std::isfinite(x))fail("invalid float"); return x; }
    Vec3 vec() { float x=f(),y=f(),z=f(); return Vec3(x,y,z); }
    Quat quat() { float x=f(),y=f(),z=f(),w=f(); return Quat(x,y,z,w).Normalized(); }
};
struct Box {
    Vec3 offset=Vec3::sZero();
    Quat rotation=Quat::sIdentity();
    Vec3 half=Vec3::sZero(),scale=Vec3::sReplicate(1);
    float margin=.04f;
};
struct Entry {
    unsigned flags=0;
    float mass=1;
    Vec3 position=Vec3::sZero();
    Quat rotation=Quat::sIdentity();
    Vec3 velocity=Vec3::sZero(),spin=Vec3::sZero();
    float linear=.1f,angular=.1f,friction=1,restitution=0;
    Vec3 center=Vec3::sZero(),inertia=Vec3::sZero();
    std::vector<Box> boxes;
    std::vector<unsigned> except;
};
struct Fixture {
    std::vector<Entry> bodies;
    float linear,angular,fraction,margin;
    unsigned links=0,boxes=0;
    explicit Fixture(const char *path) {
        Reader r{std::ifstream(path,std::ios::binary)};
        if(r.u()!=0x314a5143u)fail("expected CQJ1");
        unsigned n=r.u();
        if(!n || n>=32768)fail("invalid body count");
        bodies.resize(n);
        linear=r.f(); angular=r.f(); fraction=r.f(); margin=r.f();
        for(Entry &e:bodies){
            e.flags=r.u(); e.mass=r.f(); e.position=r.vec(); e.rotation=r.quat();
            e.velocity=r.vec(); e.spin=r.vec(); e.linear=r.f(); e.angular=r.f();
            e.friction=r.f(); e.restitution=r.f(); e.center=r.vec(); e.inertia=r.vec();
            unsigned count=r.u();
            if(!count || count>65536 || e.mass<=0)fail("invalid mass or shape count");
            boxes+=count;
            e.boxes.resize(count);
            for(Box &shape:e.boxes){
                shape.offset=r.vec(); shape.rotation=r.quat(); shape.half=r.vec();
                shape.scale=r.vec(); shape.margin=r.f();
                if(shape.half.ReduceMin()<=0 || shape.scale.ReduceMin()<=0)fail("invalid extents");
            }
            count=r.u();
            if(count>n)fail("invalid exception count");
            for(unsigned j=0;j<count;j++){
                unsigned id=r.u();
                if(id>=n)fail("bad collision exception");
                e.except.push_back(id); ++links;
            }
        }
        if(r.input.peek()!=std::char_traits<char>::eof())fail("trailing data");
    }
};

// Deck, loose and parked collide reciprocally on the captured route.
// Only static-static pairs and the original exceptions are excluded.
struct Layers final: BroadPhaseLayerInterface, ObjectVsBroadPhaseLayerFilter, ObjectLayerPairFilter {
    JPH::uint GetNumBroadPhaseLayers() const override {return 2;}
    BroadPhaseLayer GetBroadPhaseLayer(ObjectLayer l) const override {return BroadPhaseLayer(uint8(l));}
    bool ShouldCollide(ObjectLayer a,BroadPhaseLayer b) const override {return a || b==BroadPhaseLayer(1);}
    bool ShouldCollide(ObjectLayer a,ObjectLayer b) const override {return a || b;}
#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
    const char *GetBroadPhaseLayerName(BroadPhaseLayer b) const override {return b==BroadPhaseLayer(0)?"static":"dynamic";}
#endif
};

RefConst<Shape> shapeOf(const Entry &e,float fraction) {
    StaticCompoundShapeSettings children;
    RefConst<Shape> shape;
    for(const Box &box:e.boxes){
        float margin=std::min(box.margin,fraction*box.half.ReduceMin());
        RefConst<Shape> child=new BoxShape(box.half,margin);
        if(!box.scale.IsClose(Vec3::sReplicate(1),1.e-10f))child=new ScaledShape(child,box.scale);
        if(e.boxes.size()==1){
            shape=child;
            if(!box.offset.IsNearZero() || !box.rotation.IsClose(Quat::sIdentity()))
                shape=new RotatedTranslatedShape(box.offset,box.rotation,child);
        }else children.AddShape(box.offset,box.rotation,child);
    }
    if(e.boxes.size()>1){
        auto result=children.Create();
        if(!result.IsValid())fail(result.GetError().c_str());
        shape=result.Get();
    }
    if(e.flags&custom)shape=new OffsetCenterOfMassShape(shape,e.center-shape->GetCenterOfMass());
    return shape;
}

template<class Listener=office::JoltBearing>
struct World {
    Layers layers;
    Listener listener;
    PhysicsSystem system;
    const Fixture &fixture;
    Ref<GroupFilterTable> exceptions;
    bool merged;
    World(const Fixture &f,bool enabled,bool merge,bool small=false): fixture(f),merged(merge) {
        system.Init(small?16:32768,0,small?64:131072,small?64:65536,layers,layers,layers);
        PhysicsSettings s;
        s.mPenetrationSlop=.005f;
        s.mSpeculativeContactDistance=.05f;
        s.mLinearCastThreshold=.3f;
        s.mLinearCastMaxPenetration=.03f;
        s.mNumVelocitySteps=10;
        s.mNumPositionSteps=2;
        s.mMinVelocityForRestitution=1;
        s.mTimeBeforeSleep=.5f;
        s.mPointVelocitySleepThreshold=.03f;
        system.SetPhysicsSettings(s);
        system.SetGravity(Vec3(0,-9.81f,0));
        system.SetCombineFriction([](const Body &a,const SubShapeID &,const Body &b,const SubShapeID &){
            return std::abs(std::min(a.GetFriction(),b.GetFriction()));
        });
        system.SetCombineRestitution([](const Body &a,const SubShapeID &,const Body &b,const SubShapeID &){
            return std::clamp(a.GetRestitution()+b.GetRestitution(),0.f,1.f);
        });
        listener.enabled=enabled;
        system.SetContactListener(&listener);
        if(!small && f.links){
            exceptions=new GroupFilterTable(unsigned(f.bodies.size()));
            for(unsigned i=0;i<f.bodies.size();++i)
                for(unsigned j:f.bodies[i].except)exceptions->DisableCollision(i,j);
        }
    }
    Body *add(const Entry &e,int index=-1,bool allow_sleep=true) {
        bool fixed=(e.flags&parked)!=0;
        auto shape=shapeOf(e,fixture.fraction);
        BodyCreationSettings s(shape,RVec3(e.position),e.rotation,fixed?EMotionType::Static:EMotionType::Dynamic,fixed?0:1);
        s.mUserData=fixed?0:((e.flags&deck)?2:1);
        s.mFriction=e.friction;
        s.mRestitution=e.restitution;
        s.mUseManifoldReduction=merged || !(e.flags&reports);
        if(index>=0 && exceptions)s.mCollisionGroup=CollisionGroup(exceptions,1,unsigned(index));
        if(!fixed){
            s.mAllowSleeping=allow_sleep;
            s.mLinearVelocity=e.velocity; s.mAngularVelocity=e.spin;
            s.mLinearDamping=e.linear; s.mAngularDamping=e.angular;
            // Godot applies drag before gravity, Jolt's native integrator
            // multiplies both by (1-dt*drag). Match the gravity term at 90 Hz.
            if(e.linear*dt>=1)fail("cannot reproduce damping");
            s.mGravityFactor=1.f/(1.f-e.linear*dt);
            s.mMaxLinearVelocity=500;
            s.mMaxAngularVelocity=47.1238898f;
            s.mMotionQuality=(e.flags&ccd)?EMotionQuality::LinearCast:EMotionQuality::Discrete;
            s.mOverrideMassProperties=EOverrideMassProperties::MassAndInertiaProvided;
            auto &m=s.mMassPropertiesOverride;
            m=shape->GetMassProperties();
            m.ScaleToMass(e.mass);
            for(int i=0;i<3;i++)if(e.inertia[i]>0){
                for(int j=0;j<3;j++)m.mInertia(i,j)=m.mInertia(j,i)=0;
                m.mInertia(i,i)=e.inertia[i];
            }
        }
        auto &bi=system.GetBodyInterface();
        Body *body=bi.CreateBody(s);
        if(!body)fail("create body");
        bi.AddBody(body->GetID(),fixed?EActivation::DontActivate:EActivation::Activate);
        return body;
    }
    Body *ground(Vec3 half){
        Entry e; e.flags=parked; e.position=Vec3(0,-half.GetY(),0);
        e.boxes.emplace_back().half=half;
        e.boxes.back().margin=fixture.margin;
        return add(e);
    }
    void step(TempAllocator &temp,JobSystem &jobs) {
        if(system.Update(dt,1,&temp,&jobs)!=EPhysicsUpdateError::None)fail("Jolt capacity exhausted");
        listener.finish_step(system);
    }
};

struct Summary {
    double mean,median,p95,p99,worst;
    int missed;
    explicit Summary(std::vector<double> times) {
        if(times.empty())fail("empty sample");
        std::sort(times.begin(),times.end());
        auto q=[&](double fraction){return times[size_t(std::ceil(fraction*times.size()))-1];};
        mean=std::accumulate(times.begin(),times.end(),0.)/times.size();
        median=q(.5); p95=q(.95); p99=q(.99); worst=times.back();
        missed=int(times.end()-std::upper_bound(times.begin(),times.end(),1000./60.));
    }
};
struct Options {
    bool raw=true,bearing=true,drops=true,dense=true,merge=false;
    bool awakeControl=false,shock=true;
    int ticks=900,threads=6;
};
void replay(const Fixture &f,const Options &opts,bool enabled,TempAllocator &temp,JobSystem &jobs) {
    World<> w(f,enabled,opts.merge);
    w.listener.shock=opts.shock;
    w.ground(Vec3(150,10,150));
    std::vector<Body*> live;
    int decks=0,casts=0;
    for(unsigned i=0;i<f.bodies.size();i++){
        const auto &e=f.bodies[i];
        Body *b=w.add(e,int(i));
        if(!b->IsStatic()){
            live.push_back(b);
            if(e.flags&deck)decks++;
            if(e.flags&ccd)casts++;
        }
    }
    w.system.OptimizeBroadPhase();
    std::printf("JOLT_SCENE bearing=%d merged=%d threads=%d ticks=%d bodies=%zu live=%zu decks=%d ccd=%d boxes=%u links=%u\n",
        enabled,opts.merge,opts.threads,opts.ticks,f.bodies.size(),live.size(),decks,casts,f.boxes,f.links);
    std::vector<unsigned> quiet(live.size());
    std::vector<double> steps,pairs;
    steps.reserve(opts.ticks); pairs.reserve(opts.ticks/2);
    int wakes=0,fast=0,awake=0,moving=0;
    float peak=0,up=0,low=0;
    for(int tick=0;tick<opts.ticks;tick++){
        const auto start=std::chrono::steady_clock::now();
        w.step(temp,jobs);
        const double ms=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
        steps.push_back(ms);
        if(tick&1)pairs.push_back(steps[tick-1]+ms);
        awake=moving=0;
        for(size_t i=0;i<live.size();++i){
            const Body &b=*live[i];
            Vec3 v=b.GetLinearVelocity();
            float r=v.LengthSq();
            if(!std::isfinite(r))fail("nonfinite motion");
            peak=std::max(peak,r); up=std::max(up,v.GetY());
            low=std::min(low,float(b.GetPosition().GetY()));
            if(r>144){++fast; if(quiet[i]>45)++wakes;}
            quiet[i]=r<.01f?quiet[i]+1:0;
            awake+=int(b.IsActive()); moving+=int(r>.01f);
        }
        if((tick+1)%90==0 || tick+1==opts.ticks){
            Summary slot(std::vector<double>(steps.begin()+(tick/90)*90,steps.end()));
            std::printf("JOLT_TICK bearing=%d step=%d median_ms=%.3f p95_ms=%.3f max_ms=%.3f awake=%d moving=%d wakes=%d modified=%llu\n",
                enabled,tick+1,slot.median,slot.p95,slot.worst,awake,moving,wakes,(unsigned long long)w.listener.modified.load());
        }
    }
    Summary single(steps),twice(pairs);
    std::printf("JOLT_END bearing=%d merged=%d ms=%.3f median=%.3f p95=%.3f p99=%.3f max=%.3f pairs=%zu pair_p95=%.3f pair_max=%.3f pair_over16=%d peak=%.3f up=%.3f low=%.3f fast=%d woke_fast=%d modified=%llu\n",
        enabled,opts.merge,single.mean*steps.size(),single.median,single.p95,single.p99,single.worst,pairs.size(),
        twice.p95,twice.worst,twice.missed,std::sqrt(peak),up,low,fast,wakes,(unsigned long long)w.listener.modified.load());
}

// Match bed_live.gd's box-envelope SAT. A tipped slab can contact the
// floor at the far corner without passing through the support.
struct OBB {
    Vec3 center,half;
    std::array<Vec3,3> axes;
    OBB(const Body &body,Vec3 extent):center(Vec3(body.GetPosition())),half(extent) {
        Quat q=body.GetRotation();
        axes={q*Vec3::sAxisX(),q*Vec3::sAxisY(),q*Vec3::sAxisZ()};
    }
    float radius(Vec3 n) const {
        return std::abs(axes[0].Dot(n))*half.GetX()+std::abs(axes[1].Dot(n))*half.GetY()+std::abs(axes[2].Dot(n))*half.GetZ();
    }
    float overlap(const OBB &b) const {
        Vec3 delta=center-b.center;
        float depth=1e30f;
        auto test=[&](Vec3 n){
            float sq=n.LengthSq();
            if(sq==0.f)return;
            n*=1.f/std::sqrt(sq);
            depth=std::min(depth,radius(n)+b.radius(n)-std::abs(delta.Dot(n)));
        };
        for(Vec3 a:axes)test(a);
        for(Vec3 d:b.axes)test(d);
        for(Vec3 a:axes)for(Vec3 d:b.axes)test(a.Cross(d));
        return std::max(0.f,depth);
    }
};
// WereBodiesInContact reads the discrete body pair cache. CCD can call
// OnContactAdded before that pair has its first discrete manifold.
// Observe the listener directly, only for the isolated load test.
struct DropListener final : office::JoltBearing {
    std::atomic<bool> reported{false};
    void observe(const JPH::Body &a,const JPH::Body &b) {
        if(a.IsDynamic() && b.IsDynamic())reported.store(true,std::memory_order_relaxed);
    }
    void OnContactAdded(const JPH::Body &a,const JPH::Body &b,const ContactManifold &m,ContactSettings &s) override {
        observe(a,b);
        office::JoltBearing::OnContactAdded(a,b,m,s);
    }
    void OnContactPersisted(const JPH::Body &a,const JPH::Body &b,const ContactManifold &m,ContactSettings &s) override {
        observe(a,b);
        office::JoltBearing::OnContactPersisted(a,b,m,s);
    }
};
void drops(const Fixture &f,bool enabled,const Options &opts,TempAllocator &temp,JobSystem &jobs) {
    const bool awakeControl=opts.awakeControl;
    const Vec3 chip(.21f,.09f,.19f),plate(1.2f,.16f,1.2f),base(15,.5f,15);
    for(float gap:{.002f,1.f,3.6f,10.8f,21.6f}){
        int bad=0,floorHits=0,through=0,escaped=0,asleep=0,firstScaled=0;
        float speed=0,up=0,finalDepth=0,plateDepth=0,groundDepth=0,edgeDepth=0;
        unsigned long long total=0;
        for(float tilt:{0.f,.012f})for(float mass:{.000071f,.00071f,.0071f,.071f,.71f}){
            World<DropListener> w(f,enabled,false,true);
            w.listener.shock=opts.shock;
            Body *ground=w.ground(base);
            Quat q=Quat::sRotation(Vec3::sAxisX(),tilt)*Quat::sRotation(Vec3::sAxisZ(),tilt*.7f);
            Vec3 n=q.Conjugated()*Vec3::sAxisY();
            float height=n.Abs().Dot(chip);
            Entry e;
            e.flags=reports;
            e.position=Vec3(0,height,0); e.rotation=q;
            e.linear=.17f+f.linear; e.angular=.66f+f.angular;
            e.friction=.88f; e.restitution=.025f; e.mass=mass;
            e.boxes.emplace_back().half=chip;
            e.boxes.back().margin=f.margin;
            // The awake option isolates loss of last-frame support when
            // Jolt stops reporting resting pairs. Never use it for timing.
            Body *lower=w.add(e,-1,!awakeControl);
            e.flags=reports|ccd|deck;
            e.position=Vec3(0,2*height+.16f+gap,0); e.rotation=Quat::sIdentity();
            e.mass=6; e.boxes.front().half=plate;
            Body *upper=w.add(e);
            int frames=(gap<1.f?36:gap==1.f?64:int(std::ceil(90*std::sqrt(2*gap/9.81f)))+36)+180;
            bool contact=false,floor=false,slept=false,scaled=false;
            float last=0,clearance=1e30f,side=0,maxPC=0,maxCG=0,maxPG=0,peak=0,vertical=0;
            OBB floorBox(*ground,base);
            for(int i=0;i<frames;i++){
                bool sleeping=!lower->IsActive();
                auto before=w.listener.modified.load();
                w.step(temp,jobs);
                if(!contact && w.listener.reported.load(std::memory_order_relaxed)){
                    contact=true;
                    slept=sleeping;
                    scaled=w.listener.modified.load()!=before;
                }
                floor|=w.system.WereBodiesInContact(upper->GetID(),ground->GetID());
                OBB a(*upper,plate),b(*lower,chip);
                float pc=a.overlap(b),cg=b.overlap(floorBox);
                maxPC=std::max(maxPC,pc); maxCG=std::max(maxCG,cg);
                maxPG=std::max(maxPG,a.overlap(floorBox));
                last=std::max(pc,cg);
                Vec3 normal=a.axes[1];
                float dy=normal.GetY()>.1f?((a.center-b.center).Dot(normal)-plate.GetY())/normal.GetY():-1.f;
                clearance=std::min(clearance,dy);
                Vec3 v=lower->GetLinearVelocity();
                if(!std::isfinite(v.LengthSq()) || !std::isfinite(dy))fail("nonfinite drop");
                peak=std::max(peak,v.Length()); vertical=std::max(vertical,v.GetY());
                side=std::max(side,std::hypot(b.center.GetX(),b.center.GetZ()));
                if(std::abs(mass*lower->GetMotionProperties()->GetInverseMass()-1.f)>1.e-4f)fail("stored mass changed");
            }
            bool failed=!contact || (gap<=1 && floor) || clearance<=0 || side>=.19f
                       || maxPG>.005f || maxPC>=.03f || maxCG>=.03f || last>=.01f;
            bad+=int(failed); floorHits+=int(floor); through+=int(clearance<=0); escaped+=int(side>=.19f);
            asleep+=int(slept); firstScaled+=int(scaled);
            finalDepth=std::max(finalDepth,last);
            plateDepth=std::max(plateDepth,maxPC); groundDepth=std::max(groundDepth,maxCG);
            edgeDepth=std::max(edgeDepth,maxPG);
            speed=std::max(speed,peak); up=std::max(up,vertical);
            auto count=(unsigned long long)w.listener.modified.load();
            total+=count;
            std::printf("JOLT_DROP bearing=%d gap=%.3f tilt=%.3f mass=%.6f contact=%d floor=%d plate_chip=%.6f chip_ground=%.6f plate_ground=%.6f end=%.6f clearance=%.6f side=%.6f peak=%.4f up=%.4f modified=%llu failed=%d asleep_before=%d modified_first=%d awake_control=%d\n",
                enabled,gap,tilt,mass,contact,floor,maxPC,maxCG,maxPG,last,clearance,side,peak,vertical,count,failed,slept,scaled,awakeControl);
        }
        std::printf("JOLT_DROPS bearing=%d gap=%.3f cases=10 failed=%d floor=%d through=%d escaped=%d plate_chip=%.6f chip_ground=%.6f plate_ground=%.6f end=%.6f peak=%.4f up=%.4f modified=%llu asleep_before=%d modified_first=%d awake_control=%d\n",
            enabled,gap,bad,floorHits,through,escaped,plateDepth,groundDepth,edgeDepth,finalDepth,speed,up,total,asleep,firstScaled,awakeControl);
    }
}
} // namespace

int main(int argc,char **argv) {
    using namespace JPH;
    if(argc<2)fail("jolt_replay bed_jolt.bin [--threads=6] [--ticks=900] [--raw|--bearing] [--replay-only|--drops-only] [--merged] [--awake-control] [--no-shock]");
    Options options;
    for(int i=2;i<argc;i++){
        std::string arg=argv[i];
        if(arg=="--raw")options.bearing=false;
        else if(arg=="--bearing")options.raw=false;
        else if(arg=="--replay-only")options.drops=false;
        else if(arg=="--drops-only")options.dense=false;
        else if(arg=="--merged")options.merge=true;
        else if(arg=="--awake-control")options.awakeControl=true;
        else if(arg=="--no-shock")options.shock=false;
        else if(arg.rfind("--threads=",0)==0)options.threads=std::atoi(arg.c_str()+10);
        else if(arg.rfind("--ticks=",0)==0)options.ticks=std::atoi(arg.c_str()+8);
        else fail("unknown option");
    }
    if(options.threads<0 || options.threads>128 || options.ticks<2 || (!options.drops && !options.dense)
       || (!options.bearing && !options.raw))fail("inconsistent options");
    RegisterDefaultAllocator();
    Factory::sInstance=new Factory();
    RegisterTypes();
    {
        Fixture fixture(argv[1]);
        TempAllocatorImpl temp(64*1024*1024);
        JobSystemThreadPool jobs(cMaxPhysicsJobs,cMaxPhysicsBarriers,options.threads);
        for(bool enabled:{false,true}){
            if(enabled?!options.bearing:!options.raw)continue;
            if(options.dense)replay(fixture,options,enabled,temp,jobs);
            if(options.drops)drops(fixture,enabled,options,temp,jobs);
        }
    }
    UnregisterTypes();
    delete Factory::sInstance;
    Factory::sInstance=nullptr;
    return 0;
}
