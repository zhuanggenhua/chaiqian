#pragma once
// Synchronous manifold reduction, Godot 4.6 single precision. The direct
// state is valid only in the RigidBody3D callback. Neither it nor any scene
// object is retained. Damage, roof bearing and the strongest hit need not
// belong to the same contact. Keep each point paired with its own normal.
void *scan_name{}, *state_name{}, *flags_name{}, *state_type{}, *state_tag{};
GDExtensionMethodBindPtr get_v{},set_v{},other_id{},other_shape{},other_point{},own_shape{};
struct Contacts {
    GDExtensionMethodBindPtr count{}, normal{}, local{}, other{}, impulse{}, point{};
    static V get(void *state,GDExtensionMethodBindPtr method,int64_t index) {
        V v{};
        const void *args[]={&index};
        ObjectMethodBindPtrcall(method,state,args,&v);
        return v;
    }
    static int64_t integer(void *state,GDExtensionMethodBindPtr method,int64_t index) {
        const void *args[]={&index};
        int64_t value{};
        ObjectMethodBindPtrcall(method,state,args,&value);
        return value;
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
    Sample sample(void *state,int64_t i) const {
        V j=get(state,impulse,i),p=get(state,point,i);
        return {int(i),j.dot(j),p.x,p.y,p.z,j.x,j.y,j.z};
    }
    // Jolt can publish the same manifold in different callback order.
    // Route the strongest impulses first, then compare geometry in world
    // space. The index travels with the sample and is never a tie-breaker.
    bool before(void *state,const Sample &a,const Sample &b) const {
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
    bool scan(void *state,int64_t flags,V *r,std::vector<V> &loads,Kernel *deck=nullptr,CrushPair *pair=nullptr,uint64_t loose_id=0) const {
        if(!state || !ObjectCastTo(state,state_tag))return false;
        int64_t n=0;
        ObjectMethodBindPtrcall(count,state,nullptr,&n);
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
        const auto *self=deck && loose_id?deck->incident(loose_id):nullptr;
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
                V reaction{};
                if(pair && n>1){
                    reaction=get(state,impulse,i);
                    pair->sample(axis,v,partner,max(0.f,axis.dot(reaction)));
                }
                float speed=-(v-partner).dot(axis);
                if(loose && speed<=1.5f)continue;
                V j=sorted?sorted[k].force():pair&&n>1?reaction:get(state,impulse,i);
                float length=j.len();
                auto position=[&](){return sorted?sorted[k].position():get(state,point,i);};
                // The solver has already applied j. Bound damage only.
                // Bearing, shear and the impulse returned to moving
                // neighbours must continue to see the original reaction.
                float normal_work=std::abs(j.dot(axis));
                if(deck && speed>1.5f && !deck->loose_states.empty()){
                    const auto *other_body=deck->incident(uint64_t(integer(state,other_id,i)));
                    if(self||other_body){
                        speed=Kernel::impact_speed(speed,axis,v,partner,self,other_body,
                            self?position():V{},other_body?get(state,other_point,i):V{},normal_work);
                        if(loose && speed<=1.5f)continue;
                    }
                }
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
                                auto it=deck->deck_tiles.find(uint64_t(integer(state,other_id,i)));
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
    if(!contacts.scan(state,flags,rows,loads))return;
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
void loose_sample(Kernel &k,void *state,int64_t id){
    if(!state||!ObjectCastTo(state,state_tag))return;
    V v{};
    ObjectMethodBindPtrcall(get_v,state,nullptr,&v);
    // Keep the original impact for damage, including secondary splits.
    // Publish the post-crush velocity to Jolt and the snapshot together.
    V r[9]{};
    CrushPair pair(v);
    bool hit=contacts.scan(state,3,r,k.rubble_hits,&k,&pair,uint64_t(id<0?-id:id));
    V next=pair.resolve(.025f).cap(34.f);
    if((next-v).dot(next-v)>0){
        v=next;
        const void *args[]={&v};
        ObjectMethodBindPtrcall(set_v,state,args,nullptr);
    }
    if(id<0){
        id=-id;
        stream::snapshot(k,state,uint64_t(id),v);
    }
    if(!hit)return;
    uint64_t collider=0;
    int64_t shape=-1,index=int64_t(r[0].z);
    V pt{};
    if(r[7].x>0) {
        const void *args[]={&index};
        ObjectMethodBindPtrcall(other_id,state,args,&collider);
        ObjectMethodBindPtrcall(other_shape,state,args,&shape);
        pt=Contacts::get(state,other_point,index);
    }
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
void deck_sample(Kernel &k,void *state,int64_t id,bool direct=false){
    V rows[9]{};
    auto &loads=k.deck_scratch;
    auto &out=k.deck_hits;
    loads.clear();
    bool previous=id<0;
    if(previous)id=-id;
    if(!contacts.scan(state,k.deck_tiles.empty()?2:6,rows,loads,&k)){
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
    contacts={bind("get_contact_count",3905245786LL),bind("get_contact_local_normal"),
        bind("get_contact_local_velocity_at_position"),bind("get_contact_collider_velocity_at_position"),
        bind("get_contact_impulse"),bind("get_contact_local_position")};
    own_shape=bind("get_contact_local_shape",923996154);
    other_id=bind("get_contact_collider_id",923996154);
    other_shape=bind("get_contact_collider_shape",923996154);
    other_point=bind("get_contact_collider_position");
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
    set_v=bind("set_linear_velocity",3460891852LL);
    if(!get_v||!set_v)return;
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
