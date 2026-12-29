#pragma once
// Synchronous manifold reduction, Godot 4.6 single precision. The direct
// state is valid only in the RigidBody3D callback. Neither it nor any scene
// object is retained. Damage, roof bearing and the strongest hit need not
// belong to the same contact. Keep each point paired with its own normal.
void *scan_name{}, *state_name{}, *flags_name{}, *state_type{}, *state_tag{};
GDExtensionMethodBindPtr get_v{};
using ContactLayout=office::ContactLayoutV1;
struct ContactField {
    GDExtensionMethodBindPtr method{};
    size_t offset{};
    explicit operator bool() const {return method!=nullptr;}
};
ContactField other_id{},other_shape{},other_point{},own_shape{};
struct ContactInput {
    void *raw=nullptr;
    const unsigned char *rows=nullptr;
    int64_t count=0;
    template<class T> T field(size_t offset,int64_t i) const {
        T value;
        std::memcpy(&value,rows+i*sizeof(ContactLayout)+offset,sizeof(T));
        return value;
    }
};
struct ContactView {
    office::ContactViewV1 read{};
    int mode=0;
    std::atomic<uint64_t> batches{},points{},fallback{},checked{},mismatches{};
    void init(){
        const char *env=std::getenv("CQ_DIRECT_CONTACTS");
        read=resolve_contact_view();
        mode=env && !std::strcmp(env,"2") ? 2 : env && !std::strcmp(env,"0") ? 0 : int(read!=nullptr);
        batches=0;points=0;fallback=0;checked=0;mismatches=0;
    }
    void report() const {
        if(!mode)return;
        std::printf("CQ_CONTACT_VIEW mode=%d available=%d batches=%llu points=%llu fallback=%llu checked=%llu mismatches=%llu\n",
            mode,int(read!=nullptr),(unsigned long long)batches.load(),(unsigned long long)points.load(),
            (unsigned long long)fallback.load(),(unsigned long long)checked.load(),(unsigned long long)mismatches.load());
        std::fflush(stdout);
    }
} contact_view;
// Diagnostic counts only. Never let script supply or observe a native address.
void contact_stats(V *p){
    const auto &c=contact_view;
    p[0]={-66,float(c.mode),float(c.read!=nullptr)};
    p[1]={float(c.batches.load()),float(c.points.load()),float(c.fallback.load())};
    p[2]={float(c.checked.load()),float(c.mismatches.load()),0};
}
static V limbs(uint64_t id);
struct Contacts {
    GDExtensionMethodBindPtr count{};
    ContactField normal{},local{},other{},impulse{},point{};
    static V get(const ContactInput &state,ContactField method,int64_t index) {
        if(state.rows)return state.field<V>(method.offset,index);
        V v{};
        const void *args[]={&index};
        ObjectMethodBindPtrcall(method.method,state.raw,args,&v);
        return v;
    }
    static int64_t integer(const ContactInput &state,ContactField method,int64_t index) {
        if(state.rows)return method.offset==offsetof(ContactLayout,collider_id)
            ? state.field<int64_t>(method.offset,index) : state.field<int32_t>(method.offset,index);
        const void *args[]={&index};
        int64_t value{};
        ObjectMethodBindPtrcall(method.method,state.raw,args,&value);
        return value;
    }
    bool matches(const ContactInput &view) const {
        const ContactInput stock{view.raw,nullptr,view.count};
        for(int64_t i=0;i<view.count;++i){
            for(auto method:{normal,local,other,impulse,point,other_point}){
                const V a=get(view,method,i),b=get(stock,method,i);
                if(std::memcmp(&a,&b,sizeof(V)))return false;
            }
            for(auto method:{own_shape,other_shape,other_id})
                if(integer(view,method,i)!=integer(stock,method,i))return false;
        }
        return true;
    }
    ContactInput open(void *raw,uint64_t owner=0) const {
        if(!raw || !ObjectCastTo(raw,state_tag))return {};
        ContactInput input{raw};
        ObjectMethodBindPtrcall(count,raw,nullptr,&input.count);
        if(!input.count || !owner || !contact_view.mode)return input;
        if(contact_view.read)input.rows=contact_view.read(raw,owner,input.count);
        if(input.rows && contact_view.mode==2){
            if(matches(input))contact_view.checked.fetch_add(input.count,std::memory_order_relaxed);
            else {
                input.rows=nullptr;
                contact_view.mismatches.fetch_add(1,std::memory_order_relaxed);
            }
        }
        if(input.rows){
            contact_view.batches.fetch_add(1,std::memory_order_relaxed);
            contact_view.points.fetch_add(input.count,std::memory_order_relaxed);
        }else contact_view.fallback.fetch_add(1,std::memory_order_relaxed);
        return input;
    }
    // Trivial storage so no scratch rows are constructed for a loose body.
    // Cache the coordinates: resting manifolds often have many identical
    // impulses and a comparison must not re-enter Godot on every tie.
    struct Sample {
        int i;
        float strength,x,y,z,jx,jy,jz;
        V position() const {return {x,y,z};}
        V force() const {return {jx,jy,jz};}
    };
    Sample sample(const ContactInput &state,int64_t i) const {
        V j=get(state,impulse,i),p=get(state,point,i);
        return {int(i),j.dot(j),p.x,p.y,p.z,j.x,j.y,j.z};
    }
    // Jolt can publish the same manifold in different callback order.
    // Route the strongest impulses first, then compare geometry in world
    // space. The index travels with the sample and is never a tie-breaker.
    bool before(const ContactInput &state,const Sample &a,const Sample &b) const {
        if(a.strength!=b.strength)return a.strength>b.strength;
        if(a.x!=b.x)return a.x<b.x;
        if(a.y!=b.y)return a.y<b.y;
        if(a.z!=b.z)return a.z<b.z;
        if(a.i==b.i)return false;
        for(auto method:{normal,impulse,other_point,local,other}) {
            V x=get(state,method,a.i),y=get(state,method,b.i);
            if(x.x!=y.x)return x.x<y.x;
            if(x.y!=y.y)return x.y<y.y;
            if(x.z!=y.z)return x.z<y.z;
        }
        for(auto method:{own_shape,other_shape,other_id}) {
            int64_t x=integer(state,method,a.i),y=integer(state,method,b.i);
            if(x!=y)return x<y;
        }
        return false;
    }
    // Sum only upward reaction on parked material. This is a measurement,
    // never an additional impulse. Preserve the old direct-state iteration
    // order, including the first occurrence of each piece on this deck.
    static void bed_point(Kernel &k,size_t start,const ContactInput &state,int64_t i,uint64_t source,V axis,V j,uint64_t id=UINT64_MAX){
        if(axis.y<.55f)return;
        float amount=j.dot(axis);
        if(amount<=0)return;
        if(id==UINT64_MAX)id=uint64_t(integer(state,other_id,i));
        auto it=k.bed_targets.find(id);
        if(it==k.bed_targets.end())return;
        auto &seat=it->second;
        auto &out=k.bed_hits;
        if(seat.visit!=k.bed_visit){
            if(out.size()==start)out.insert(out.end(),{limbs(source),V{}});
            out[start+1].x+=1;
            seat.visit=k.bed_visit;
            seat.offset=out.size();
            seat.sum=0;
            out.insert(out.end(),{limbs(id),seat.birth,V{},V{}});
        }
        // GDScript sums scalar impulses in double precision. Keep the
        // residual across the packed float boundary for split thresholds.
        seat.sum+=amount;
        float hi=float(seat.sum);
        out[seat.offset+2]={hi,float(seat.sum-hi),0};
        if(seat.grid)out[seat.offset+3]+=get(state,other_point,i)*amount;
    }
    void reciprocal(Kernel &k,const ContactInput &state,int64_t i,uint64_t source,uint64_t target,
                    V axis,V partner,float speed,V impulse_on_source,float compression)const{
        if(!k.reduced.count(target))return;
        auto &h=k.rubble_hits;
        auto [it,first]=k.reciprocal_hits.try_emplace(target,h.size());
        auto &best=it->second;
        const auto j=best.offset;
        if(first){
            h.resize(j+8);
            h[j]=limbs(target);h[j+1].z=-1;
            k.reciprocal_count++;
        }
        V pt=get(state,other_point,i),from=get(state,point,i),velocity=get(state,local,i);
        V force=impulse_on_source*(-1.f);
        Kernel::MirroredHit::Key key{{-force.dot(force),pt.x,pt.y,pt.z,-axis.x,-axis.y,-axis.z,
            force.x,force.y,force.z,from.x,from.y,from.z,partner.x,partner.y,partner.z,
            velocity.x,velocity.y,velocity.z},integer(state,other_shape,i),integer(state,own_shape,i),source};
        if(speed>h[j+1].x || (speed==h[j+1].x && key<best.hit)){
            best.hit=key;
            h[j+1].x=speed;h[j+2]=pt;h[j+3]=axis*(-1.f);
        }
        h[j+1].y=max(h[j+1].y,force.len());
        if(speed>3.25f && compression>.0001f && (speed>h[j+4].x ||
                (speed==h[j+4].x && key<best.strike))){
            best.strike=key;
            h[j+1].z=float(key.other_shape);
            h[j+4]={speed,compression,partner.dot(axis)};
            h[j+5]=axis*(-1.f);
            h[j+6]=limbs(source);
            h[j+7]=from;
        }
    }
    bool scan(const ContactInput &state,int64_t flags,V *r,std::vector<V> &loads,Kernel *deck=nullptr,uint64_t source=0) const {
        const int64_t n=state.count;
        if(!n)return false;
        const bool loose=flags&1, armed=flags&2;
        std::vector<Sample> overflow;
        static const bool reduce=[]{
            const char *env=std::getenv("CQ_LINEAR_CONTACTS");
            return !env || *env!='0';
        }();
        const auto base=loads.size();
        Sample *sorted=nullptr;
        if(!loose && n>1) {
            // Jolt's direct-state getters are synchronous and cannot re-enter
            // the reducer. Reuse one slab per calling thread so dense deck
            // reports never add a large stack probe to loose callbacks.
            constexpr int inline_capacity=384;
            static thread_local Sample local_samples[inline_capacity];
            if(n>inline_capacity)overflow.resize(n);
            sorted=n>inline_capacity?overflow.data():local_samples;
            for(int64_t i=0;i<n;++i)sorted[i]=sample(state,i);
        }
        bool linear=reduce && sorted;
        bool indistinguishable=false;
        // Equal physical keys have no deterministic priority in std::sort.
        // Replay the reference ordering only if such a tie exposes an index.
        auto indexed_before=[&](int a,int b){
            const Sample &x=sorted[a],&y=sorted[b];
            if(before(state,x,y))return true;
            if(a!=b && x.strength==y.strength && x.x==y.x && x.y==y.y && x.z==y.z &&
               !before(state,y,x))indistinguishable=true;
            return false;
        };
        auto *bed=!loose && deck && source && !deck->bed_targets.empty()?deck:nullptr;
        const size_t bed_start=bed?bed->bed_hits.size():0;
        if(bed){
            ++bed->bed_visit;
            if(sorted && !linear){
                // The reference reducer sorts samples in place. Read its
                // original order before the permutation in that mode only.
                for(int64_t i=0;i<n;i++)
                    bed_point(*bed,bed_start,state,i,source,get(state,normal,i),sorted[i].force());
                bed=nullptr;
            }
        }
        const auto *self=deck && loose && source?deck->incident(source):nullptr;
        const bool sandwich=deck && loose && source && deck->bed_fraction>0.f;
        const auto *scales=deck && !deck->bed_impulse_scale.empty()?&deck->bed_impulse_scale:nullptr;
        const auto weight=[&](uint64_t id){
            auto it=scales->find(id);
            return it==scales->end()?1.f:it->second;
        };
        const auto self_weight=scales?weight(source):1.f;
        bool under=false;
        float pressing=0;
        uint64_t last_top=0;
        auto gather=[&](){
            if(sorted && !linear)
                std::sort(sorted,sorted+n,[&](const Sample &a,const Sample &b){return before(state,a,b);});
            int64_t hit=-1,bearing=-1,crush=-1;
            float support=0;
            double work=0;
            for(int64_t k=0;k<n;k++) {
                int64_t i=sorted?sorted[k].i:k;
                V axis=get(state,normal,i),v=get(state,local,i);
                V partner=get(state,other,i);
                float speed=-(v-partner).dot(axis);
                uint64_t collider=UINT64_MAX;
                auto target_id=[&](){
                    if(collider==UINT64_MAX)collider=uint64_t(integer(state,other_id,i));
                    return collider;
                };
                if(sandwich){
                    // Only opposing bearing faces, never an airborne glancing
                    // hit or a free chip. Only read a body's *material* mass.
                    if(axis.y>.55f)under=true;
                    else if(axis.y<-.55f){
                        auto top=target_id();
                        if(top && top!=last_top){
                            last_top=top;
                            if(const auto *body=deck->incident(top)){
                                pressing=max(pressing,body->mass);
                            }else if(void *b=stream::material_mass.find(top)){
                                double mass=0;
                                ObjectMethodBindPtrcall(stream::material_mass.fn,b,nullptr,&mass);
                                pressing=max(pressing,float(mass));
                            }
                        }
                    }
                }
                if(loose && speed<=1.5f)continue;
                V j=sorted?sorted[k].force():get(state,impulse,i);
                float length=j.len();
                auto position=[&](){return sorted?sorted[k].position():get(state,point,i);};
                // The solver has already applied j. Bound damage only.
                // Bearing, shear and the impulse returned to moving
                // neighbours must continue to see the original reaction.
                float normal_work=std::abs(j.dot(axis));
                if(scales && speed>0){
                    // The solver uses a support-conditioned inertia. Don't
                    // turn its larger estimated impulse into fracture energy.
                    normal_work*=min(self_weight,weight(target_id()));
                }
                if(deck && speed>1.5f && (!deck->loose_states.empty() || !deck->reduced.empty())){
                    auto target=target_id();
                    const auto *other_body=deck->incident(target);
                    if(self||other_body){
                        speed=Kernel::impact_speed(speed,axis,v,partner,self,other_body,
                            self?position():V{},other_body?get(state,other_point,i):V{},normal_work);
                        if(loose && speed<=1.5f)continue;
                    }
                    if(source && speed>1.5f && !deck->reduced.empty())
                        reciprocal(*deck,state,i,source,target,axis,partner,speed,j,normal_work);
                }
                if(bed)bed_point(*bed,bed_start,state,i,source,axis,j,collider);
                auto earlier=[&](int64_t prior){return before(state,sample(state,i),sample(state,prior));};
                if(!loose) {
                    if(axis.y>.55 && (!r[3].x || j.y>support ||
                       (linear && bearing>=0 && j.y==support && before(state,sorted[i],sorted[bearing])))) {
                        bearing=i;
                        support=j.y;
                        r[3].x=1;
                        r[4]=position();
                    }
                    if(speed>0) {
                        float compression=std::abs(j.dot(axis));
                        // Keep loaded manifold points for adjacent buildings
                        // in the same pass as the peak. ObjectIDs stay 64 bit
                        // in the callback. Only pass the point index here.
                        if((flags&4) && speed>.01f && compression>=.001f){
                            int slot=0;
                            if(deck){
                                auto it=deck->deck_tiles.find(target_id());
                                slot=it==deck->deck_tiles.end()?-1:it->second;
                            }
                            if(slot>=0){
                                loads.push_back({float(i),speed,float(slot)});
                                loads.push_back(axis*(-compression));
                            }
                        }
                        const double candidate=double(speed)*normal_work;
                        if(candidate>work || (linear && candidate==work && crush>=0 &&
                           before(state,sorted[i],sorted[crush]))){
                            crush=i;
                            work=candidate;
                            r[3].y=speed;r[3].z=normal_work;
                            r[5]=position();r[6]=axis;
                        }
                    }
                }
                // The old >= rule picked the LAST in canonical order, including
                // distinct squared impulses rounding to the same float length.
                if(loose ? speed>r[0].x || (speed==r[0].x && hit>=0 && earlier(hit))
                         : length>r[0].y || (length==r[0].y &&
                           (!linear || hit<0 || before(state,sorted[hit],sorted[i])))) {
                    r[1]=position();r[2]=axis;
                    hit=i;
                }
                r[0].x=max(speed,r[0].x);r[0].y=max(length,r[0].y);
                // Tangential friction can stop sliding, but cannot do the
                // normal work used by bite depth and cross-site pressure.
                if(armed && speed>3.25f && normal_work>.0001 &&
                   (speed>r[7].x || (speed==r[7].x &&
                     (loose ? earlier(int64_t(r[0].z)) : linear && indexed_before(int(i),int(r[0].z)))))) {
                    // Return the winning index. GDScript reads the collider ID
                    // directly, without passing a 64-bit ObjectID through float.
                    r[0].z=float(i);
                    r[7]={speed,normal_work,-v.dot(axis)};
                    r[8]=axis;
                }
            }
        };
        gather();
        if(under && pressing>0)deck->bed_load[source]=pressing;
        if(linear && loads.size()>base+2 && !indistinguishable) {
            // Heap-sort only the appended pressure pairs, in place. A loose
            // callback may have other data before base, which is never touched.
            V *tail=loads.data()+base;
            const int m=int((loads.size()-base)/2);
            auto earlier_pair=[&](int a,int b){return indexed_before(int(tail[2*a].x),int(tail[2*b].x));};
            auto exchange=[&](int a,int b){
                std::swap(tail[2*a],tail[2*b]);
                std::swap(tail[2*a+1],tail[2*b+1]);
            };
            auto sift=[&](int parent,int end){
                for(int child=2*parent+1;child<end;child=2*parent+1){
                    if(child+1<end && earlier_pair(child,child+1))++child;
                    if(!earlier_pair(parent,child))break;
                    exchange(parent,child);
                    parent=child;
                }
            };
            for(int i=m/2;i>0;--i)sift(i-1,m);
            for(int i=m-1;i>0;--i){exchange(0,i);sift(0,i);}
        }
        if(indistinguishable){
            bed=nullptr; // canonical replay must not charge a seat twice
            linear=false;
            loads.resize(base);
            std::fill_n(r,9,V{});
            gather();
        }
        return n && (!loose || r[0].x>0);
    }
} contacts;
void contact_result(void *state,int64_t flags,void *result) {
    GDExtensionCallError error{};
    VariantConstruct(array_type,result,nullptr,0,&error);
    V rows[9]{};
    std::vector<V> loads;
    if(!contacts.scan(contacts.open(state),flags,rows,loads))return;
    int64_t n=9+loads.size();
    VariantBuf length,ret;
    GetVariantFromTypeConstructor(GDEXTENSION_VARIANT_TYPE_INT)(&length,&n);
    const void *args[]={&length};
    VariantCall(result,&resize_name,args,1,&ret,&error);
    bool ok=!error.error && VariantGetType(&ret)==GDEXTENSION_VARIANT_TYPE_INT &&
        !*static_cast<int64_t*>(GetVariantGetInternalPtrFunc(GDEXTENSION_VARIANT_TYPE_INT)(&ret));
    VariantDestroy(&length);VariantDestroy(&ret);
    if(ok) {
        auto array=GetVariantGetInternalPtrFunc(array_type)(result);
        auto begin=static_cast<V*>(static_cast<void*>(PackedVector3ArrayOperatorIndex(array,0)));
        std::memcpy(begin,rows,sizeof rows);
        if(!loads.empty())std::memcpy(begin+9,loads.data(),loads.size()*sizeof(V));
    }
}
void scan_call(void*,void*,const void *const *args,GDExtensionInt n,void *result,GDExtensionCallError *error) {
    *error={};
    if(n!=2) {
        error->error=n<2?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        error->expected=2;return;
    }
    constexpr auto object=GDEXTENSION_VARIANT_TYPE_OBJECT,integer=GDEXTENSION_VARIANT_TYPE_INT;
    if(VariantGetType(args[0])!=object||VariantGetType(args[1])!=integer){
        error->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
        error->argument=VariantGetType(args[0])==object?1:0;
        error->expected=error->argument?integer:object;return;
    }
    void *state=nullptr;
    int64_t flags=0;
    GetVariantToTypeConstructor(object)(&state,const_cast<void*>(args[0]));
    GetVariantToTypeConstructor(integer)(&flags,const_cast<void*>(args[1]));
    contact_result(state,flags,result);
}
void scan_ptrcall(void*,void*,const void *const *args,void *result){
    VariantBuf tmp;
    contact_result(*static_cast<void *const*>(args[0]),*static_cast<const int64_t*>(args[1]),&tmp);
    VariantGetPtrDestructor(array_type)(result);
    GetVariantToTypeConstructor(array_type)(result,&tmp);
    VariantDestroy(&tmp);
}
// Positive IDs use Godot's RigidBody synchronization. A negative callback
// argument explicitly opts the owner into a single direct-state snapshot.
void *loose_name{};
static V limbs(uint64_t id) {
    return {float(id&4194303),float((id>>22)&4194303),float(id>>44)};
}
void loose_sample(Kernel &k,void *raw,int64_t id){
    const bool compact=id<0;
    if(id==INT64_MIN)return;
    if(compact)id=-id;
    const auto state=contacts.open(raw,uint64_t(id));
    if(!state.raw)return;
    // Read the solved pose and its manifold. Only Jolt integrates motion.
    V r[9]{};
    bool hit=contacts.scan(state,3,r,k.rubble_hits,&k,uint64_t(id));
    uint64_t collider=0;
    int64_t shape=-1,index=int64_t(r[0].z);
    V pt{};
    if(r[7].x>0) {
        collider=uint64_t(Contacts::integer(state,other_id,index));
        shape=Contacts::integer(state,other_shape,index);
        pt=Contacts::get(state,other_point,index);
    }
    // Finish reading the borrowed contact array before publishing node poses.
    if(compact){
        V v{};
        ObjectMethodBindPtrcall(get_v,raw,nullptr,&v);
        stream::snapshot(k,raw,uint64_t(id),v);
    }
    if(!hit)return;
    r[0].z=float(shape);
    auto &hits=k.rubble_hits;
    hits.insert(hits.end(),{limbs(id),r[0],r[1],r[2],r[7],r[8],limbs(collider),pt});
}
void loose_call(void*,void *obj,const void *const *args,GDExtensionInt n,void *result,GDExtensionCallError *error){
    *error={};
    VariantConstruct(GDEXTENSION_VARIANT_TYPE_NIL,result,nullptr,0,error);
    if(n!=2||VariantGetType(args[0])!=GDEXTENSION_VARIANT_TYPE_OBJECT||
        VariantGetType(args[1])!=GDEXTENSION_VARIANT_TYPE_INT){error->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;return;}
    void *state=nullptr;
    int64_t id=0;
    GetVariantToTypeConstructor(GDEXTENSION_VARIANT_TYPE_OBJECT)(&state,const_cast<void*>(args[0]));
    GetVariantToTypeConstructor(GDEXTENSION_VARIANT_TYPE_INT)(&id,const_cast<void*>(args[1]));
    loose_sample(*static_cast<Kernel*>(obj),state,id);
}
void loose_ptrcall(void*,void *obj,const void *const *args,void*){
    loose_sample(*static_cast<Kernel*>(obj),*static_cast<void *const*>(args[0]),*static_cast<const int64_t*>(args[1]));
}
// One sparse stream per building. Only deliver transitions to no
// contact once (the script remembers whether its last packet was live).
// Peak, moment and pressure are always sampled before the state expires.
void *deck_name{};
void deck_sample(Kernel &k,void *raw,int64_t id,bool direct=false){
    V rows[9]{};
    auto &loads=k.deck_scratch;
    auto &out=k.deck_hits;
    loads.clear();
    bool previous=id<0;
    if(id==INT64_MIN)return;
    if(previous)id=-id;
    const auto state=contacts.open(raw,uint64_t(id));
    if(!contacts.scan(state,k.deck_tiles.empty()?2:6,rows,loads,&k,uint64_t(id))){
        // Emit an end exactly once for a begin produced by THIS stream.
        // The node's prior count may still refer to the driven seat.
        if(direct){
            auto it=k.deck_touching.find(id);
            previous=it!=k.deck_touching.end() && it->second;
            if(previous)it->second=false;
        }
        if(previous)out.insert(out.end(),{limbs(id),V{-1,0,0}});
        return;
    }
    if(direct)k.deck_touching[id]=true;
    int64_t index=int64_t(rows[0].z);
    V strike{},collider{};
    if(rows[7].x>0.f){
        strike=Contacts::get(state,other_point,index);
        collider=limbs(Contacts::integer(state,other_id,index));
        rows[0].z=float(Contacts::integer(state,other_shape,index));
    }
    out.insert(out.end(),{limbs(id),V{float(loads.size()/2),0,0}});
    out.insert(out.end(),rows,rows+9);
    out.insert(out.end(),{strike,collider});
    for(size_t j=0;j<loads.size();j+=2){
        auto i=int64_t(loads[j].x);
        out.push_back({loads[j].z,float(Contacts::integer(state,other_shape,i)),loads[j].y});
        out.push_back(Contacts::get(state,other_point,i));
        out.push_back(loads[j+1]);
    }
}
void deck_call(void *direct,void *obj,const void *const *args,GDExtensionInt n,void *result,GDExtensionCallError *error){
    *error={};
    VariantConstruct(GDEXTENSION_VARIANT_TYPE_NIL,result,nullptr,0,error);
    if(n!=2||VariantGetType(args[0])!=GDEXTENSION_VARIANT_TYPE_OBJECT||
       VariantGetType(args[1])!=GDEXTENSION_VARIANT_TYPE_INT){error->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;return;}
    void *state=nullptr;
    int64_t id=0;
    GetVariantToTypeConstructor(GDEXTENSION_VARIANT_TYPE_OBJECT)(&state,const_cast<void*>(args[0]));
    GetVariantToTypeConstructor(GDEXTENSION_VARIANT_TYPE_INT)(&id,const_cast<void*>(args[1]));
    deck_sample(*static_cast<Kernel*>(obj),state,id,direct!=nullptr);
}
void deck_ptrcall(void *direct,void *obj,const void *const *args,void*){
    deck_sample(*static_cast<Kernel*>(obj),*static_cast<void *const*>(args[0]),
                *static_cast<const int64_t*>(args[1]),direct!=nullptr);
}
void contact_init(){
    contact_view.init();
    StringNameNewWithLatin1Chars(&deck_name,"sample_deck",false);
    StringNameNewWithLatin1Chars(&scan_name,"contacts",false);
    StringNameNewWithLatin1Chars(&state_name,"state",false);
    StringNameNewWithLatin1Chars(&loose_name,"sample_loose",false);
    StringNameNewWithLatin1Chars(&flags_name,"flags",false);
    StringNameNewWithLatin1Chars(&state_type,"PhysicsDirectBodyState3D",false);
    state_tag=ClassdbGetClassTag(&state_type);
    auto bind=[](const char *key,int64_t hash=711720468) {
        void *name{};
        StringNameNewWithLatin1Chars(&name,key,false);
        auto fn=ClassdbGetMethodBind(&state_type,&name,hash);
        VariantGetPtrDestructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&name);
        return fn;
    };
    contacts={bind("get_contact_count",3905245786LL),
        {bind("get_contact_local_normal"),offsetof(ContactLayout,normal)},
        {bind("get_contact_local_velocity_at_position"),offsetof(ContactLayout,velocity)},
        {bind("get_contact_collider_velocity_at_position"),offsetof(ContactLayout,collider_velocity)},
        {bind("get_contact_impulse"),offsetof(ContactLayout,impulse)},
        {bind("get_contact_local_position"),offsetof(ContactLayout,position)}};
    own_shape={bind("get_contact_local_shape",923996154),offsetof(ContactLayout,shape_index)};
    other_id={bind("get_contact_collider_id",923996154),offsetof(ContactLayout,collider_id)};
    other_shape={bind("get_contact_collider_shape",923996154),offsetof(ContactLayout,collider_shape_index)};
    other_point={bind("get_contact_collider_position"),offsetof(ContactLayout,collider_position)};
    if(!state_tag||!contacts.count||!contacts.normal||!contacts.local||!contacts.other||!contacts.impulse||!contacts.point||
       !own_shape||!other_id||!other_shape||!other_point)return;
    GDExtensionPropertyInfo property{};
    property.type=array_type;property.name=&parameter;property.class_name=&empty_name;
    property.hint_string=&empty_string;property.usage=6;
    GDExtensionPropertyInfo arguments[]={property,property};
    arguments[0].type=GDEXTENSION_VARIANT_TYPE_OBJECT;
    arguments[0].name=&state_name;arguments[0].class_name=&state_type;
    arguments[1].type=GDEXTENSION_VARIANT_TYPE_INT;arguments[1].name=&flags_name;
    GDExtensionClassMethodArgumentMetadata meta[2]={GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE,
        GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64};
    GDExtensionClassMethodInfo mi{};
    mi.name=&scan_name;mi.call_func=scan_call;mi.ptrcall_func=scan_ptrcall;
    mi.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL;mi.argument_count=2;mi.has_return_value=true;
    mi.arguments_info=arguments;mi.arguments_metadata=meta;mi.return_value_info=&property;
    ClassdbRegisterExtensionClassMethod(library,&klass,&mi);
    get_v=bind("get_linear_velocity",3360562783LL);
    if(!get_v)return;
    mi.name=&loose_name;mi.call_func=loose_call;mi.ptrcall_func=loose_ptrcall;
    mi.has_return_value=false;mi.return_value_info=nullptr;
    ClassdbRegisterExtensionClassMethod(library,&klass,&mi);
    mi.name=&deck_name;mi.call_func=deck_call;mi.ptrcall_func=deck_ptrcall;
    ClassdbRegisterExtensionClassMethod(library,&klass,&mi);
    {
        void *released_name{};
        StringNameNewWithLatin1Chars(&released_name,"sample_released",false);
        mi.name=&released_name;mi.method_userdata=&deck_name;
        ClassdbRegisterExtensionClassMethod(library,&klass,&mi);
        VariantGetPtrDestructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&released_name);
    }
}
