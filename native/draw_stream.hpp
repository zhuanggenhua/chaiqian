#pragma once
// Only the main thread calls this entry point. Retain ObjectIDs, never
// engine pointers. A park or split removes the old entry before a slot
// may be submitted again. Metadata changes are sent once per lifecycle.
namespace stream {
struct Bind {
    void *tag{};
    GDExtensionMethodBindPtr fn{};
    void load(const char *type,const char *method,int64_t hash){
        void *cls{},*name{};
        StringNameNewWithLatin1Chars(&cls,type,false);
        StringNameNewWithLatin1Chars(&name,method,false);
        tag=ClassdbGetClassTag(&cls);
        fn=ClassdbGetMethodBind(&cls,&name,hash);
        auto drop=VariantGetPtrDestructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
        drop(&name);drop(&cls);
    }
    void *find(uint64_t id)const{
        void *obj=ObjectGetInstanceFromId(id);
        return obj&&fn&&tag?ObjectCastTo(obj,tag):nullptr;
    }
};
Bind transform,submit,capacity,position,sleeping,linear,angular,upload;
Bind set_local,set_drive,set_mask,set_velocity,set_spin,set_contacts;
Bind material_mass;
Bind direct_pose,direct_spin,direct_sleep,set_world,ignore_change;
bool snapshot_available(){
    return direct_pose.fn && direct_spin.fn && direct_sleep.fn && set_world.fn && ignore_change.fn && transform.fn;
}
void init(){
    set_local.load("Node3D","set_transform",2952846383LL);
    set_drive.load("RigidBody3D","set_use_custom_integrator",2586408642LL);
    set_mask.load("CollisionObject3D","set_collision_mask",1286410249LL);
    set_contacts.load("RigidBody3D","set_max_contacts_reported",1286410249LL);
    material_mass.load("RigidBody3D","get_mass",1740695150LL);
    set_velocity.load("RigidBody3D","set_linear_velocity",3460891852LL);
    set_spin.load("RigidBody3D","set_angular_velocity",3460891852LL);
    direct_pose.load("PhysicsDirectBodyState3D","get_transform",3229777777LL);
    direct_spin.load("PhysicsDirectBodyState3D","get_angular_velocity",3360562783LL);
    direct_sleep.load("PhysicsDirectBodyState3D","is_sleeping",36873697);
    set_world.load("Node3D","set_global_transform",2952846383LL);
    ignore_change.load("Node3D","set_ignore_transform_notification",2586408642);
    upload.load("MultiMesh","set_buffer",2899603908LL);
    position.load("Node3D","get_position",3360562783LL);
    linear.load("RigidBody3D","get_linear_velocity",3360562783LL);
    angular.load("RigidBody3D","get_angular_velocity",3360562783LL);
    sleeping.load("RigidBody3D","is_sleeping",36873697);
    transform.load("Node3D","get_transform",3229777777LL);
    submit.load("MultiMesh","set_instance_transform",3616898986LL);
    capacity.load("MultiMesh","get_instance_count",3905245786);
}
// The Godot Variant API stores packed vectors as floats. Use three
// exactly representable limbs for a full 64-bit ObjectID.
uint64_t key(V x){
    if(!(x.x>=0&&x.x<4194304&&x.y>=0&&x.y<4194304&&x.z>=0&&x.z<1048576))return 0;
    return uint64_t(x.x)|(uint64_t(x.y)<<22)|(uint64_t(x.z)<<44);
}
// One release barrier per connected component transaction. Validate the
// complete packet before changing any authority. Use the actual Node
// setters: writing the server alone would leave the node caches stale.
void release(V *p,int n){
    p->y=-1;
    if(n<8 || (n-1)%7 || n>1+7*256 || !set_mask.fn || !set_local.fn || !set_spin.fn || !set_velocity.fn)return;
    void *body[256];
    const int count=(n-1)/7;
    for(int i=0;i<count;++i){
        body[i]=set_drive.find(key(p[1+7*i]));
        if(!body[i])return;
    }
    const GDExtensionBool off=0;
    // The script owns the layer contract. All decks in this packet
    // belong to the same tower, including a mix of stock and cut units.
    const int64_t mask=p->z==5.f?5:1;
    for(int i=0;i<count;++i){
        auto b=body[i];
        auto r=p+1+7*i;
        const V pose[4]={{r[3].x,r[4].x,r[5].x},{r[3].y,r[4].y,r[5].y},
                         {r[3].z,r[4].z,r[5].z},r[6]};
        auto post=[&](const Bind &method,const void *value){
            const void *args[]={value};
            ObjectMethodBindPtrcall(method.fn,b,args,nullptr);
        };
        post(set_drive,&off);
        post(set_mask,&mask);
        post(set_velocity,r+1);
        post(set_spin,r+2);
        post(set_local,pose);
    }
    p->y=float(count);
}
// Sync a deferred script-visible pose without sending a command back to
// the physics server. Parent translation was removed once at capture.
inline void flush_loose(uint64_t id,Kernel::LooseState &s){
    if(!s.pending)return;
    void *b=transform.find(id);
    if(!b)return;
    GDExtensionBool ignore=1;
    const void *arg[]={&ignore}, *pose[]={s.pose};
    ObjectMethodBindPtrcall(ignore_change.fn,b,arg,nullptr);
    ObjectMethodBindPtrcall(set_local.fn,b,pose,nullptr);
    ignore=0;
    ObjectMethodBindPtrcall(ignore_change.fn,b,arg,nullptr);
    s.pending=false;
}
// A force integration callback runs before the ordinary state callback.
// In snapshot mode keep the material node's world pose for picking, wall
// impacts and probes, without echoing a transform command back into Jolt.
// Velocity data stays in this kernel, never in a global ObjectID table.
void snapshot(Kernel &k,void *state,uint64_t id,V velocity){
    if(!snapshot_available())return;
    void *b=nullptr;
    if(!k.lazy_pile){
        b=transform.find(id);
        if(!b)return;
    }
    auto &s=k.loose_states[id];
    s.v=velocity;
    GDExtensionBool asleep=0;
    ObjectMethodBindPtrcall(direct_spin.fn,state,nullptr,&s.w);
    ObjectMethodBindPtrcall(direct_sleep.fn,state,nullptr,&asleep);
    s.asleep=asleep;
    if(k.lazy_pile){
        ObjectMethodBindPtrcall(direct_pose.fn,state,nullptr,s.pose);
        s.world=s.pose[3];
        s.pose[3]=s.pose[3]-k.pile_origin;
        s.pending=true;
        return;
    }
    V world[4];
    ObjectMethodBindPtrcall(direct_pose.fn,state,nullptr,world);
    s.world=world[3];
    GDExtensionBool ignore=1;
    const void *arg[]={&ignore}, *pose[]={world};
    ObjectMethodBindPtrcall(ignore_change.fn,b,arg,nullptr);
    ObjectMethodBindPtrcall(set_world.fn,b,pose,nullptr);
    ignore=0;
    ObjectMethodBindPtrcall(ignore_change.fn,b,arg,nullptr);
    // Physics is in world coordinates, pile meshes and aiming are local.
    ObjectMethodBindPtrcall(transform.fn,b,nullptr,s.pose);
}
// Process births, wakes, probe cooldowns and retirement in one call.
// RigidBody3D getters below read the just-synced Node cache. Querying
// PhysicsServer for each RID here would serialize the command queue.
inline bool report_capacity(uint64_t id,int64_t count){
    void *b=set_contacts.find(id);
    if(!b)return false;
    const void *args[]={&count};
    ObjectMethodBindPtrcall(set_contacts.fn,b,args,nullptr);
    return true;
}
inline void rearm(Kernel &k,uint64_t id){
    auto it=k.reduced.find(id);
    if(it!=k.reduced.end() && report_capacity(id,it->second))k.reduced.erase(it);
}
void active(Kernel &k,V *p,int n) {
    if(n==3 && p[0].z<0){
        auto id=key(p[1]);
        auto op=p[0].z;
        p[0]={};
        if(op==-3){p[0]={float(snapshot_available()),float(k.loose_states.size()),0};return;}
        if(op==-8){p[0]={float(k.reduced.size()),float(k.reciprocal_count),float(k.rocks.size())};return;}
        if(op==-9){
            k.bed_fraction=p[2].x;
            p[0].x=float(material_mass.fn!=nullptr);
            return;
        }
        if(op==-10){
            k.bed_impulse_scale.erase(id);
            k.bed_load.erase(id);
            for(auto &a:k.rocks)if(a.id==id){a.overburden=0;break;}
            return;
        }
        if(op==-12){
            // A swept contact is valid for exactly one solve. Force a
            // manifold refresh even if the actual load equals the forecast.
            for(auto &a:k.rocks)if(a.id==id){
                if(a.overburden!=0 || !(p[2].x>0 && p[2].x<1))return;
                a.overburden=-1;
                k.bed_impulse_scale[id]=p[2].x;
                rearm(k,id);
                p[0].x=1;
                break;
            }
            return;
        }
        if(op==-11){
            if(p[2].x>0 && p[2].x<1)k.bed_impulse_scale[id]=p[2].x;
            else k.bed_impulse_scale.erase(id);
            return;
        }
        if(op==-7 || op==-13){
            rearm(k,id);
            for(auto &a:k.rocks)if(a.id==id){a.still=0;break;}
            if(op==-13)return; // Probe, not an external kick. Keep its incident state.
        }
        if(op==-4){
            k.lazy_pile=snapshot_available() && set_local.fn;
            k.pile_origin=p[2];p[0].x=float(k.lazy_pile);
            return;
        }
        // A retained reference to a public array can outlive this tick.
        // Flush all records and resume continuous node updates on exposure.
        if(op==-6 || (op==-5 && !id)){
            for(auto &[owner,s]:k.loose_states)flush_loose(owner,s);
            if(op==-6)k.lazy_pile=false;
            return;
        }
        auto it=k.loose_states.find(id);
        if(it!=k.loose_states.end()){
            if(k.lazy_pile)flush_loose(id,it->second);
            if(op==-2){k.loose_states.erase(it);return;}
            if(op==-7){
                // An explicit game impulse supersedes the last sampled pose.
                it->second.incoming.mass=0;
                it->second.external=true;
                return;
            }
            p[0]={1,float(it->second.asleep),0};
            p[1]=it->second.v;p[2]=it->second.w;
        }
        return;
    }
    auto &live=k.rocks;
    double dt=p[0].y;
    p[0].x=-1;
    if(!(p[0].z>=0 && p[0].z<=(n-1)/2 && dt>=0 && std::isfinite(dt)))return;
    int edits=int(p[0].z);
    if(edits<0 || edits>(n-1)/2 || !sleeping.fn || !angular.fn || !linear.fn || !position.fn)return;
    for(int j=0;j<edits;j++){
        auto id=key(p[1+2*j]);
        V cmd=p[2+2*j];
        if(cmd.x>0) {live.push_back({id,cmd.x,0,0,0,cmd.y,int(cmd.z)});continue;}
        auto it=std::find_if(live.begin(),live.end(),[&](auto &a){return a.id==id;});
        if(it==live.end())continue;
        if(cmd.x<0){
            k.reduced.erase(id);
            k.bed_impulse_scale.erase(id);
            k.bed_load.erase(id);
            live.erase(it);
        }
        else if(cmd.y>0)it->hot=max(it->hot,double(cmd.y));
        else it->quiet=cmd.z;
    }
    if(live.size()>=size_t(n))return;
    int count=0;
    float ceiling=0;
    for(int i=int(live.size())-1;i>=0;i--){
        auto &a=live[i];
        auto sample=k.loose_states.find(a.id);
        V pos{},v{},w{};
        bool quiet=false,asleep=false;
        bool external=false;
        a.age+=dt;
        if(sample!=k.loose_states.end()){
            auto &s=sample->second;
            v=s.v;w=s.w;external=s.external;
            if(a.mass>0)s.publish(a.mass,float(dt));
            pos=s.pose[3];asleep=s.asleep;
            quiet=asleep || (a.age>.38 && s.v.dot(s.v)<.058f && s.w.dot(s.w)<.042f);
        }else{
            void *b=sleeping.find(a.id);
            if(!b)return;
            GDExtensionBool sleeping_now=0;
            ObjectMethodBindPtrcall(position.fn,b,nullptr,&pos);
            ObjectMethodBindPtrcall(sleeping.fn,b,nullptr,&sleeping_now);
            quiet=asleep=sleeping_now;
            if(!quiet && (a.age>.38 || a.reports)) {
                ObjectMethodBindPtrcall(linear.fn,b,nullptr,&v);
                if(a.reports || v.dot(v)<.058f){
                    ObjectMethodBindPtrcall(angular.fn,b,nullptr,&w);
                    quiet=a.age>.38 && v.dot(v)<.058f && w.dot(w)<.042f;
                }
            }
        }
        float update=0;
        if(k.bed_fraction>0 && a.mass>0){
            auto load=k.bed_load.find(a.id);
            float target=load==k.bed_load.end()?0:load->second;
            if(target<=a.mass || external)target=0;
            if(target!=a.overburden && (!asleep || a.overburden<0)){
                a.overburden=target;
                if(target==0)k.bed_impulse_scale.erase(a.id);
                update=2.f+target;
            }
        }
        if(a.reports){
            // Include tangential speed at the furthest occupied point.
            // Two unreported bodies cannot close faster than 1.1 m/s
            // before external forces (vs 1.5 m/s minimum sampled hit).
            float edge=v.len()+a.reach*w.len();
            a.still=!external && edge<.30f ? a.still+float(dt) : 0.f;
            if(external || edge>.55f || a.overburden>0)rearm(k,a.id);
            else if(a.still>.30f && !k.reduced.count(a.id) && report_capacity(a.id,0))
                k.reduced[a.id]=a.reports;
        }
        if(pos.y< -4.f){p[++count]={float(i),-1,0};continue;}
        ceiling=max(ceiling,pos.y+a.reach);
        a.quiet=quiet?a.quiet+dt:0;
        bool probe=quiet && ((asleep && a.quiet>=0)||a.quiet>.46);
        if(a.hot>0 || probe || update>0)p[++count]={float(i),update>0?update:float(probe),float(a.age)};
        a.hot=max(0.,a.hot-dt*28.);
    }
    k.bed_load.clear();
    p[0]={float(count),ceiling,float(live.size())};
}
// Godot MultiMesh 3D format, row-major 3x4 followed by custom RGBA.
// No RenderingServer readbacks, no reuse of engine object pointers.
inline void write_pose(const V *pose,V scale,float *dst){
    for(int i=0;i<3;i++){
        dst[i*4]=pose[i].x*scale.x;dst[i*4+1]=pose[i].y*scale.y;dst[i*4+2]=pose[i].z*scale.z;
    }
    dst[3]=pose[3].x;dst[7]=pose[3].y;dst[11]=pose[3].z;
}
// One lazily allocated packed buffer per dispatch. Each call to set_buffer
// may share its storage. Acquire writable storage again before copying.
struct PageUpload {
    static constexpr auto type=GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY;
    VariantBuf packed;
    void *array{};
    bool initialized=false;
    ~PageUpload(){ if(initialized)VariantDestroy(&packed); }
    bool send(void *mesh,const Kernel::RubblePage &page){
        if(!initialized){
            initialized=true;
            VariantBuf size,ret;
            GDExtensionCallError err{};
            VariantConstruct(type,&packed,nullptr,0,&err);
            int64_t length=page.words.size();
            GetVariantFromTypeConstructor(GDEXTENSION_VARIANT_TYPE_INT)(&size,&length);
            const void *args[]={&size};
            VariantCall(&packed,&resize_name,args,1,&ret,&err);
            if(!err.error && VariantGetType(&ret)==GDEXTENSION_VARIANT_TYPE_INT &&
                !*static_cast<int64_t*>(GetVariantGetInternalPtrFunc(GDEXTENSION_VARIANT_TYPE_INT)(&ret)))
                array=GetVariantGetInternalPtrFunc(type)(&packed);
            VariantDestroy(&size);VariantDestroy(&ret);
        }
        if(!array)return false;
        std::memcpy(PackedFloat32ArrayOperatorIndex(array,0),page.words.data(),sizeof(page.words));
        const void *src[]={array};
        ObjectMethodBindPtrcall(upload.fn,mesh,src,nullptr);
        return true;
    }
};
void pages(Kernel &k,V *p,int n) {
    // A script may run against an older extension. Only surrender the
    // sparse writer after verifying this binary can own the entire page.
    if(n==1 && p->y==-1) {
        p[0]={-35.f,upload.fn && capacity.fn && transform.fn && submit.fn ? 1.f : 0.f,128.f};
        return;
    }
    const bool whole=p->y==1;
    int stale=0,count=0,uploads=0;
    for(int j=1;j<n;j+=5){
        uint64_t id=key(p[j]),mesh=key(p[j+1]);
        auto [slot,state,w]=p[j+3];
        if(!id || !mesh || !(slot>=0 && slot<128)){stale++;continue;}
        auto &page=k.rubble_pages[mesh];
        if(whole)page.dirty=true;
        int i=int(slot);
        auto *row=page.words.data()+16*i;
        page.set(i,state>0?id:0,p[j+2]);
        if(state<0){std::fill_n(row,16,0.f);continue;}
        if(state==0){
            // The snapshot has been consumed. Retain the exact final
            // node pose even when this was the last active slot.
            auto body=transform.find(id);
            if(body){
                V pose[4];
                ObjectMethodBindPtrcall(transform.fn,body,nullptr,pose);
                write_pose(pose,p[j+2],row);
            }else std::fill_n(row,16,0.f);
        }
        row[12]=p[j+4].x;row[13]=p[j+4].y;row[14]=p[j+4].z;row[15]=w;
    }
    PageUpload buffer;
    for(auto &[id,page]:k.rubble_pages){
        if(!page.active && !(whole && page.dirty))continue;
        void *mesh=submit.find(id);
        int64_t slots=0;
        if(mesh && capacity.fn)ObjectMethodBindPtrcall(capacity.fn,mesh,nullptr,&slots);
        if(slots!=128){stale++;continue;}
        // In whole-page mode never mix slot writes with buffer updates.
        // On Godot 4.6 RD a slot write creates a CPU cache, after which
        // set_buffer both uploads and schedules a second dirty transfer.
        const bool bulk=whole || (upload.fn && page.active>=32);
        for(int nslot=0;nslot<page.active;){
            int64_t i=page.order[nslot];
            V pose[4];
            const auto snap=k.loose_states.find(page.owners[i]);
            if(snap!=k.loose_states.end())std::copy_n(snap->second.pose,4,pose);
            else{
                auto body=transform.find(page.owners[i]);
                if(!body){
                    if(whole)std::fill_n(page.words.data()+16*i,16,0.f);
                    page.set(i,0,{});stale++;continue;
                }
                ObjectMethodBindPtrcall(transform.fn,body,nullptr,pose);
            }
            V scale=page.scales[i];
            if(bulk)write_pose(pose,scale,page.words.data()+16*i);
            else{
                for(int j=0;j<3;j++){
                    pose[j].x*=scale.x;pose[j].y*=scale.y;pose[j].z*=scale.z;
                }
                const void *args[]={&i,pose};
                ObjectMethodBindPtrcall(submit.fn,mesh,args,nullptr);
            }
            nslot++;count++;
        }
        if(bulk){
            if(upload.fn && buffer.send(mesh,page)){++uploads;page.dirty=false;}
            else stale++;
        }
    }
    p[0]={float(count),float(stale),float(uploads)};
}
void publish(Kernel &k,V *p,int n){
    auto &live=k.draws;
    for(int i=1;i+3<n;i+=4){
        uint64_t id=key(p[i]),mesh=key(p[i+1]);
        if(!id)continue;
        if(!mesh){live.erase(id);continue;}
        if(p[i+3].x>=0 && p[i+3].x<1000000)
            live[id]={mesh,int64_t(p[i+3].x),p[i+2]};
    }
    int count=0,stale=0;
    for(auto it=live.begin();it!=live.end();){
        const auto &r=it->second;
        void *body=transform.find(it->first),*mesh=submit.find(r.mesh);
        int64_t size=0;
        if(mesh&&capacity.fn)ObjectMethodBindPtrcall(capacity.fn,mesh,nullptr,&size);
        if(!body||!mesh||r.index>=size){it=live.erase(it);stale++;continue;}
        V pose[4];
        ObjectMethodBindPtrcall(transform.fn,body,nullptr,pose);
        for(int j=0;j<3;j++){
            pose[j].x*=r.scale.x;pose[j].y*=r.scale.y;pose[j].z*=r.scale.z;
        }
        const void *args[]={&r.index,pose};
        ObjectMethodBindPtrcall(submit.fn,mesh,args,nullptr);
        count++;it++;
    }
    p[0]={float(count),float(stale),float(live.size())};
}
// A frame can include several solves. Publish only the last fitted
// member, after transfers have selected the destination mesh.
void columns(Kernel &k,V *p,int n){
    int count=0;
    for(int j=1;j+1<n;j+=2){
        auto [member,index,active]=p[j+1];
        p[j+1].z=-1;
        if(!(member>=0&&member<256&&index>=0&&index<1000000))continue;
        int id=int(member);
        auto &d=k.posts[id];
        if(!d.valid)continue;
        auto mesh=submit.find(key(p[j]));
        int64_t size=0,slot=int64_t(index);
        if(mesh&&capacity.fn)ObjectMethodBindPtrcall(capacity.fn,mesh,nullptr,&size);
        if(!mesh||slot>=size)continue;
        V a=d.axis[0],b=d.axis[1],c=d.axis[2];
        V centre=active?d.base+office::net_sample(k.net.grid[k.net.slot(id)],d.base):d.loaded;
        const V pose[4]={{a.x,b.x,c.x},{a.y,b.y,c.y},{a.z,b.z,c.z},centre};
        const void *args[]={&slot,pose};
        ObjectMethodBindPtrcall(submit.fn,mesh,args,nullptr);
        p[j+1].z=1;count++;
    }
    p[0].x=float(count);
}
}
