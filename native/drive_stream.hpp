#pragma once
// Direct per-carrier transaction. The order of the Node setters and the
// subsequent slot edits is part of the physics input, so do not stage a
// second command array, look up a RID later, or keep a Node pointer.
namespace driven {
struct Pose {
    V row[3],at;
    Pose translated(V arm) const {
        return {{row[0],row[1],row[2]},at+V{row[0].dot(arm),row[1].dot(arm),row[2].dot(arm)}};
    }
};
static_assert(sizeof(Pose)==48);
GDExtensionPtrBuiltInMethod rotation{},near_pose{};
inline void write(GDExtensionMethodBindPtr fn,void *body,const void *value){
    const void *args[]={value};
    ObjectMethodBindPtrcall(fn,body,args,nullptr);
}
inline V read(GDExtensionMethodBindPtr fn,void *body){
    V v;
    ObjectMethodBindPtrcall(fn,body,nullptr,&v);
    return v;
}
int64_t submit(uint64_t id,const Pose &pose,const Pose &last,V arm,double dt){
    using namespace stream;
    if(!(dt>0.) || !rotation || !near_pose || !transform.fn || !linear.fn || !angular.fn ||
       !set_velocity.fn || !set_spin.fn || !set_local.fn)return -1;
    void *b=set_velocity.find(id);
    if(!b)return -1;
    Pose current;
    ObjectMethodBindPtrcall(transform.fn,b,nullptr,&current);
    const Pose next=pose.translated(arm);
    if(!std::memcmp(&pose,&last,sizeof(Pose))){
        V v=read(linear.fn,b),w=read(angular.fn,b);
        if(v.dot(v)==0 && w.dot(w)==0){
            GDExtensionBool same=0;
            const void *args[]={&next};
            near_pose(&current,args,&same,1);
            if(same)return 0;
        }
    }
    const Pose previous=last.translated(arm);
    V delta=current.at-previous.at;
    bool corrected=delta.dot(delta)>.000009;
    if(corrected){
        write(set_local.fn,b,&previous);
        current=previous;
    }
    // Use the component division of Vector3::operator/. Replacing it with
    // multiplication by a rounded reciprocal changes contact order.
    const V displacement=next.at-current.at;
    const float tick=float(dt);
    V velocity{displacement.x/tick,displacement.y/tick,displacement.z/tick};
    V matrix[3];
    for(int i=0;i<3;++i){
        V r=next.row[i];
        matrix[i]={r.dot(current.row[0]),r.dot(current.row[1]),r.dot(current.row[2])};
    }
    // The same orthonormalization, reflection handling and quaternion
    // hemisphere as Basis.get_rotation_quaternion() in the script path.
    float q[4]{};
    rotation(matrix,nullptr,q,0);
    V axis{q[0],q[1],q[2]};
    double sine=axis.len();
    double scale=sine>.0001 ? 2.*std::atan2(sine,std::abs(double(q[3])))/sine : 2.;
    V spin=axis*float((q[3]>=0?scale:-scale)/dt);
    write(set_velocity.fn,b,&velocity);
    write(set_spin.fn,b,&spin);
    return corrected?2:1;
}
constexpr GDExtensionVariantType types[]={GDEXTENSION_VARIANT_TYPE_INT,
    GDEXTENSION_VARIANT_TYPE_TRANSFORM3D,GDEXTENSION_VARIANT_TYPE_TRANSFORM3D,
    GDEXTENSION_VARIANT_TYPE_VECTOR3,GDEXTENSION_VARIANT_TYPE_FLOAT};
void direct(void*,void*,const void *const *arg, void *ret){
    *static_cast<int64_t*>(ret)=submit(uint64_t(*static_cast<const int64_t*>(arg[0])),
        *static_cast<const Pose*>(arg[1]),*static_cast<const Pose*>(arg[2]),
        *static_cast<const V*>(arg[3]),*static_cast<const double*>(arg[4]));
}
void checked(void*,void*,const void *const *arg,GDExtensionInt n,void *ret,GDExtensionCallError *err){
    err->error=GDEXTENSION_CALL_OK;
    if(n!=5){
        err->error=n<5?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        err->expected=5;return;
    }
    const void *raw[5];
    for(int i=0;i<5;++i){
        if(VariantGetType(arg[i])!=types[i]){
            err->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
            err->argument=i;err->expected=types[i];return;
        }
        raw[i]=GetVariantGetInternalPtrFunc(types[i])(const_cast<void*>(arg[i]));
    }
    int64_t status=-1;
    direct(nullptr,nullptr,raw,&status);
    GetVariantFromTypeConstructor(GDEXTENSION_VARIANT_TYPE_INT)(ret,&status);
}
void init(){
    const char *labels[]={"drive_support","object_id","pose","previous","mount_origin","dt",
                          "get_rotation_quaternion","is_equal_approx"};
    void *keys[8]{};
    for(int i=0;i<8;i++)StringNameNewWithLatin1Chars(&keys[i],labels[i],false);
    rotation=VariantGetPtrBuiltinMethod(GDEXTENSION_VARIANT_TYPE_BASIS,&keys[6],4274879941LL);
    near_pose=VariantGetPtrBuiltinMethod(GDEXTENSION_VARIANT_TYPE_TRANSFORM3D,&keys[7],696001652LL);
    GDExtensionPropertyInfo args[5]{};
    GDExtensionClassMethodArgumentMetadata meta[5]{};
    for(int i=0;i<5;i++){
        args[i].type=types[i];args[i].name=&keys[i+1];args[i].class_name=&empty_name;
        args[i].hint_string=&empty_string;args[i].usage=6;
    }
    meta[0]=GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64;
    meta[4]=GDEXTENSION_METHOD_ARGUMENT_METADATA_REAL_IS_DOUBLE;
    GDExtensionClassMethodInfo info{};
    info.name=&keys[0];info.call_func=checked;info.ptrcall_func=direct;
    info.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL;
    info.argument_count=5;info.arguments_info=args;info.arguments_metadata=meta;
    info.has_return_value=true;info.return_value_info=&args[0];info.return_value_metadata=meta[0];
    ClassdbRegisterExtensionClassMethod(library,&klass,&info);
    for(auto &key:keys)VariantGetPtrDestructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&key);
}
}
