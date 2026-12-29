// Godot 4.6, single-precision. All solver state belongs to one RefCounted.
#include "gdextension_interface.h"
#include "kernel.hpp"
#include "voxel_surface.hpp"
#include "bearing_policy.hpp"
#include "jolt_contact_view.hpp"
#include "ground_contact.hpp"
#include "bridge_stream.hpp"
#include <atomic>
#include <cstdio>

namespace {
#define API(X) GDExtensionInterface##X X
API(StringNameNewWithLatin1Chars);
API(ClassdbConstructObject2);
API(ObjectSetInstance);
API(ClassdbRegisterExtensionClass5);
API(ClassdbRegisterExtensionClassMethod);
API(ClassdbUnregisterExtensionClass);
API(VariantGetType);
API(VariantConstruct);
API(ObjectGetInstanceFromId);
API(ObjectCastTo);
API(ClassdbGetClassTag);
API(VariantDuplicate);
API(VariantCall);
API(VariantDestroy);
API(GetVariantGetInternalPtrFunc);
API(VariantGetPtrDestructor);
API(VariantGetPtrBuiltinMethod);
API(PackedVector3ArrayOperatorIndex);
API(PackedVector3ArrayOperatorIndexConst);
API(PackedByteArrayOperatorIndex);
API(PackedByteArrayOperatorIndexConst);
API(PackedFloat32ArrayOperatorIndex);
API(GetVariantFromTypeConstructor);
API(GetVariantToTypeConstructor);
API(GlobalGetSingleton);
API(ClassdbGetMethodBind);
API(ObjectMethodBindPtrcall);
#undef API
GDExtensionClassLibraryPtr library;
void *surface_name{}, *resize_name{};
constexpr auto byte_type=GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;
void *klass{}, *parent{}, *method{}, *parameter{}, *empty_name{}, *size_method{}, *empty_string{};
constexpr auto array_type = GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY;
struct alignas(8) VariantBuf { unsigned char data[32]; };

#include "impact_response.hpp"
#include "draw_stream.hpp"
office::ContactViewV1 resolve_contact_view();
void contact_stats(V *p);
void sync_fits(Kernel &kernel,V *p,int n);
void process(void *object, void *value) {
    VariantBuf count;
    GDExtensionCallError error{};
    VariantCall(value, &size_method, nullptr, 0, &count, &error);
    if (!error.error && VariantGetType(&count)==GDEXTENSION_VARIANT_TYPE_INT) {
        int64_t n = *static_cast<int64_t*>(GetVariantGetInternalPtrFunc(GDEXTENSION_VARIANT_TYPE_INT)(&count));
        if (n>0 && n<100000) {
            auto a = GetVariantGetInternalPtrFunc(array_type)(value);
            auto data = static_cast<V*>(PackedVector3ArrayOperatorIndex(a,0));
            if(data && data->x==-33)stream::active(*static_cast<Kernel*>(object),data,int(n));
            else if(data && data->x==-66 && n==3)contact_stats(data);
            else if(data && data->x==-67)office::ground::solve(data,int(n));
            else if(data && data->x==-68)office::ground::candidates(data,int(n));
            else if(data && data->x==-69)office::bridge::solve(*static_cast<Kernel*>(object),data,int(n));
            else if(data && data->x==-70)office::bridge::caps(*static_cast<Kernel*>(object),data,int(n));
            else if(data && data->x==-55)sync_fits(*static_cast<Kernel*>(object),data,int(n));
            else if(data && data->x==-51)stream::release(data,int(n));
            else if(data && data->x==-49){
                auto &tiles=static_cast<Kernel*>(object)->deck_tiles;
                if(data->y==0)tiles.clear();
                for(int i=1;i<n;i++){
                    const auto id=stream::key(data[i]);
                    if(!id)continue;
                    if(data->y<0)tiles.erase(id);
                    else tiles[id]=int(data->z)+i-1;
                }
            }else if(data && data->x==-65 && n==2){
                const auto [lower,upper,approach]=data[1];
                *data={65,office::bearing_shock_scale(lower,upper,approach,data->y,data->z),0};
            }else if(data && data->x==-63){
                auto &k=*static_cast<Kernel*>(object);
                if(n==1 && !data->y){
                    // Negotiate the optional stream without assuming the
                    // extension shipped with an older export understands it.
                    *data={63,1,0};
                }else if(n==3){
                    auto id=stream::key(data[1]);
                    if(id && data->y>0)k.bed_targets[id]={data[2],data->z>0};
                    else if(id && data->y<0){
                        auto it=k.bed_targets.find(id);
                        if(it!=k.bed_targets.end() && stream::key(it->second.birth)==stream::key(data[2]))
                            k.bed_targets.erase(it);
                    }
                }
            }else if(data && (data->x==-32||data->x==-50||data->x==-64) && n==1){
                auto &k=*static_cast<Kernel*>(object);
                auto &hits=data->x==-32?k.rubble_hits:data->x==-64?k.bed_hits:k.deck_hits;
                if(data->x==-32)k.reciprocal_hits.clear();
                int64_t size=int64_t(hits.size());
                VariantBuf length,ret;
                GetVariantFromTypeConstructor(GDEXTENSION_VARIANT_TYPE_INT)(&length,&size);
                const void *args[]={&length};
                VariantCall(value,&resize_name,args,1,&ret,&error);
                if(!error.error&&size&&VariantGetType(&ret)==GDEXTENSION_VARIANT_TYPE_INT&&
                    !*static_cast<int64_t*>(GetVariantGetInternalPtrFunc(GDEXTENSION_VARIANT_TYPE_INT)(&ret))) {
                    a=GetVariantGetInternalPtrFunc(array_type)(value);
                    std::memcpy(PackedVector3ArrayOperatorIndex(a,0),hits.data(),size*sizeof(V));
                }
                VariantDestroy(&length);VariantDestroy(&ret);
                hits.clear();
            }else if(data && data->x==-35 && n%5==1)stream::pages(*static_cast<Kernel*>(object),data,int(n));
            else if(data && data->x==-23 && n%4==1)stream::publish(*static_cast<Kernel*>(object),data,int(n));
            else if(data && data->x==-24 && n%2==1)stream::columns(*static_cast<Kernel*>(object),data,int(n));
            else if(data && data->x==-37) impact::spall(data,int(n));
            else if(data && data->x==-36) impact::solve(data,int(n));
            else if (data) static_cast<Kernel*>(object)->run(data,int(n));
        }
    }
    VariantDestroy(&count);
}
void call(void*,void *obj,const void *const *args, GDExtensionInt n,void *result,GDExtensionCallError *error) {
    *error={};
    if (n!=1) {
        error->error=n<1?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        error->expected=1;
        return;
    }
    if (VariantGetType(args[0])!=array_type) {
        error->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
        error->expected=array_type;
        return;
    }
    VariantDuplicate(args[0],result,true);
    process(obj,result);
}
void ptrcall(void*,void *obj,const void *const *args,void *result) {
    VariantBuf tmp;
    GetVariantFromTypeConstructor(array_type)(&tmp,const_cast<void*>(args[0]));
    process(obj,&tmp);
    VariantGetPtrDestructor(array_type)(result);
    GetVariantToTypeConstructor(array_type)(result,&tmp);
    VariantDestroy(&tmp);
}
bool mesh_copy_mode() {
    static const bool enabled=[] {
        const char *mode=std::getenv("CQ_MESH_COPY");
        return mode && std::strcmp(mode,"1")==0;
    }();
    return enabled;
}
uint8_t *resize_mesh_output(void *value,size_t bytes) {
    GDExtensionCallError error{};
    int64_t length=int64_t(bytes);
    VariantBuf size,result;
    GetVariantFromTypeConstructor(GDEXTENSION_VARIANT_TYPE_INT)(&size,&length);
    const void *arguments[]={&size};
    VariantCall(value,&resize_name,arguments,1,&result,&error);
    bool ok=!error.error && VariantGetType(&result)==GDEXTENSION_VARIANT_TYPE_INT &&
        !*static_cast<int64_t*>(GetVariantGetInternalPtrFunc(GDEXTENSION_VARIANT_TYPE_INT)(&result));
    VariantDestroy(&size);VariantDestroy(&result);
    if(!ok||!length)return nullptr;
    return PackedByteArrayOperatorIndex(GetVariantGetInternalPtrFunc(byte_type)(value),0);
}
void mesh_data(void *input,void *output) {
    const bool copy=input==output;
    VariantBuf count;
    GDExtensionCallError error{};
    if(!copy)VariantConstruct(byte_type,output,nullptr,0,&error);
    VariantCall(input,&size_method,nullptr,0,&count,&error);
    int64_t n=error.error||VariantGetType(&count)!=GDEXTENSION_VARIANT_TYPE_INT?0:
        *static_cast<int64_t*>(GetVariantGetInternalPtrFunc(GDEXTENSION_VARIANT_TYPE_INT)(&count));
    VariantDestroy(&count);
    voxel::Bytes data;
    if(n>=60&&n<=2000060){
        auto array=GetVariantGetInternalPtrFunc(byte_type)(input);
        // A writable accessor detaches the caller's entire padded occupancy.
        // Keep the original copy/resize path for paired measurements only.
        const uint8_t *src=copy?PackedByteArrayOperatorIndex(array,0):PackedByteArrayOperatorIndexConst(array,0);
        if(src)data=voxel::Builder{}.build(src,int(n),copy?nullptr:resize_mesh_output,output);
    }
    // Direct surfaces have already filled output. Invalid direct requests
    // leave it empty. A stamp still supplies the serialized grid as bytes.
    if(!copy&&data.empty())return;
    if(auto *dest=resize_mesh_output(output,data.size()))std::memcpy(dest,data.data(),data.size());
}
void mesh_call(void*,void*,const void *const *args,GDExtensionInt n,void *result,GDExtensionCallError *error) {
    *error={};
    if(n!=1||VariantGetType(args[0])!=byte_type) {
        error->error=n<1?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:n>1?
            GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS:GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
        error->expected=n==1?int(byte_type):1;return;
    }
    if(mesh_copy_mode()){
        VariantDuplicate(args[0],result,true);
        mesh_data(result,result);
    }else{
        // The Variant API uses mutable pointers even for size() and the
        // underlying type getter. Only the const byte accessor reads input.
        mesh_data(const_cast<void*>(args[0]),result);
    }
}
void mesh_ptrcall(void*,void*,const void *const *args,void *result) {
    VariantBuf input,output;
    GetVariantFromTypeConstructor(byte_type)(&input,const_cast<void*>(args[0]));
    auto *packet=mesh_copy_mode()?&input:&output;
    mesh_data(&input,packet);
    VariantGetPtrDestructor(byte_type)(result);
    GetVariantToTypeConstructor(byte_type)(result,packet);
    if(packet!=&input)VariantDestroy(&output);
    VariantDestroy(&input);
}
// The PhysicsServer owns body lifetime. Never retain a RID beyond this
// synchronous call or read its shape count (which flushes the physics queue).
void *refit_name{},*static_refit_name{},*space_name{},*body_name{},*center_name{},*server{};
GDExtensionObjectPtr physics_server{};
GDExtensionMethodBindPtr set_transform{},set_space{};
using NativeRefit=bool (*)(uint64_t,const void*,const void*,int);
NativeRefit resolve_native_refit();
NativeRefit native_refit{};
bool batch_rows(const void *rid,const V &center,const V *rows){
    static_assert(sizeof(V)==3*sizeof(float));
    return native_refit && rows->x>=2 && native_refit(*static_cast<const uint64_t*>(rid),&center,rows+1,int(rows->x));
}
void submit_rows(const void *rid,const V &center,const V *rows){
    for(int k=0;k<int(rows->x);k++){
        const V *r=rows+1+5*k;
        int64_t index=int(r[4].x);
        // Godot stores Basis as rows, the solver stores columns.
        const V pose[4]={{r[1].x,r[2].x,r[3].x},{r[1].y,r[2].y,r[3].y},
                         {r[1].z,r[2].z,r[3].z},r[0]-center};
        const void *args[]={rid,&index,pose};
        ObjectMethodBindPtrcall(set_transform,physics_server,args,nullptr);
    }
}
#include "fit_stream.hpp"
int64_t refit_body(Kernel &kernel,const void *rid,const V &center,void *packet,const void *space) {
    if(!physics_server)physics_server=GlobalGetSingleton(&server);
    if(!physics_server||!set_transform)return -1;
    VariantBuf count;
    GDExtensionCallError error{};
    VariantCall(packet,&size_method,nullptr,0,&count,&error);
    int64_t n=error.error?0:*static_cast<int64_t*>(GetVariantGetInternalPtrFunc(GDEXTENSION_VARIANT_TYPE_INT)(&count));
    VariantDestroy(&count);
    if(n<4||n>=100000)return -1;
    auto array=GetVariantGetInternalPtrFunc(array_type)(packet);
    // -17 expands into the kernel's own scratch memory. Taking a writable
    // packed array pointer here would first duplicate the whole packet.
    const auto *input=static_cast<const V*>(PackedVector3ArrayOperatorIndexConst(array,0));
    if(!input||!(input->y>=0&&input->y<kernel.bodies))return -1;
    V *rows=nullptr;
    int64_t requested=0;
    const bool moving=input->x==-48;
    if(moving){
        requested=kernel.moving_posts(input,int(n));
        if(requested<0)return -1;
        rows=kernel.proxy_rows.data();
    }else if(input->x==-17){
        if(input[1].z<0)input=static_cast<const V*>(PackedVector3ArrayOperatorIndex(array,0)); // A/B copy
        requested=kernel.expand_boxes(input,int(n));
        if(requested<0)return requested;
        rows=kernel.proxy_rows.data();
        n=int64_t(kernel.proxy_rows.size());
    }else{
        if(input->x!=-12||n%5!=1)return -1;
        // A -12 handoff batch is reduced in-place. Keep caller data private.
        rows=static_cast<V*>(PackedVector3ArrayOperatorIndex(array,0));
    }
    if(!moving)kernel.refit(rows,int(n));
    if(batch_rows(rid,center,rows))return int64_t(rows->x)+(requested<<32);
    // JoltShapedObject3D::commit_shapes() rebuilds the compound for
    // EVERY changed slot of a registered body. Only a stationary tile
    // with a sizeable edit may be staged. Never drop a moving body's
    // pending forces, constraints or contacts to update its geometry.
    const bool stage=space && set_space && *static_cast<const uint64_t*>(space) && rows->x>=6;
    if(stage){
        const uint64_t empty_space=0;
        const void *args[]={rid,&empty_space};
        ObjectMethodBindPtrcall(set_space,physics_server,args,nullptr);
    }
    submit_rows(rid,center,rows);
    if(stage){
        const void *args[]={rid,space};
        ObjectMethodBindPtrcall(set_space,physics_server,args,nullptr);
    }
    return int64_t(rows->x)+(requested<<32);
}
constexpr GDExtensionVariantType refit_types[]={GDEXTENSION_VARIANT_TYPE_RID,GDEXTENSION_VARIANT_TYPE_VECTOR3,array_type,GDEXTENSION_VARIANT_TYPE_RID};
void refit_ptrcall(void *tile,void *obj,const void *const *args,void *result){
    VariantBuf packet;
    GetVariantFromTypeConstructor(array_type)(&packet,const_cast<void*>(args[2]));
    *static_cast<int64_t*>(result)=refit_body(*static_cast<Kernel*>(obj),args[0],*static_cast<const V*>(args[1]),&packet,tile?args[3]:nullptr);
    VariantDestroy(&packet);
}
void refit_call(void *tile,void *obj,const void *const *args,GDExtensionInt n,void *result,GDExtensionCallError *error){
    *error={};
    const int expected=tile?4:3;
    if(n!=expected){
        error->error=n<expected?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        error->expected=expected;return;
    }
    const void *values[4]{};
    for(int j=0;j<expected;j++){
        if(VariantGetType(args[j])!=refit_types[j]){
            error->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;error->argument=j;
            error->expected=refit_types[j];return;
        }
        values[j]=GetVariantGetInternalPtrFunc(refit_types[j])(const_cast<void*>(args[j]));
    }
    int64_t submitted;
    refit_ptrcall(tile,obj,values,&submitted);
    GetVariantFromTypeConstructor(GDEXTENSION_VARIANT_TYPE_INT)(result,&submitted);
}
#include "contact_stream.hpp"
#include "drive_stream.hpp"
void init(void*,GDExtensionInitializationLevel level) {
    if(level!=GDEXTENSION_INITIALIZATION_SCENE) return;
    StringNameNewWithLatin1Chars(&klass,"OfficeKernel",false);
    StringNameNewWithLatin1Chars(&parent,"RefCounted",false);
    StringNameNewWithLatin1Chars(&method,"solve",false);
    StringNameNewWithLatin1Chars(&surface_name,"surface",false);
    StringNameNewWithLatin1Chars(&resize_name,"resize",false);
    StringNameNewWithLatin1Chars(&parameter,"batch",false);
    StringNameNewWithLatin1Chars(&empty_name,"",false);
    StringNameNewWithLatin1Chars(&size_method,"size",false);
    GDExtensionClassCreationInfo5 ci{};
    ci.is_exposed=true;
    ci.create_instance_func=[](void*,GDExtensionBool) -> void* {
        auto obj=ClassdbConstructObject2(&parent);
        ObjectSetInstance(obj,&klass,new Kernel());
        return obj;
    };
    ci.free_instance_func=[](void*,void *obj){delete static_cast<Kernel*>(obj);};
    ClassdbRegisterExtensionClass5(library,&klass,&parent,&ci);
    GDExtensionPropertyInfo property{};
    property.type=array_type; property.name=&parameter; property.class_name=&empty_name;
    property.hint_string=&empty_string; property.usage=6;
    GDExtensionClassMethodInfo mi{};
    mi.name=&method; mi.call_func=call; mi.ptrcall_func=ptrcall;
    mi.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL;
    mi.argument_count=1; mi.has_return_value=true;
    mi.arguments_info=mi.return_value_info=&property;
    GDExtensionClassMethodArgumentMetadata metadata{};
    mi.arguments_metadata=&metadata;
    ClassdbRegisterExtensionClassMethod(library,&klass,&mi);
    property.type=byte_type;
    mi.name=&surface_name;mi.call_func=mesh_call;mi.ptrcall_func=mesh_ptrcall;
    ClassdbRegisterExtensionClassMethod(library,&klass,&mi);
    void *setter{};
    StringNameNewWithLatin1Chars(&server,"PhysicsServer3D",false);
    StringNameNewWithLatin1Chars(&setter,"body_set_shape_transform",false);
    set_transform=ClassdbGetMethodBind(&server,&setter,675327471);
    VariantGetPtrDestructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&setter);
    StringNameNewWithLatin1Chars(&setter,"body_set_space",false);
    set_space=ClassdbGetMethodBind(&server,&setter,395945892);
    VariantGetPtrDestructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&setter);
    StringNameNewWithLatin1Chars(&refit_name,"refit_body",false);
    StringNameNewWithLatin1Chars(&static_refit_name,"refit_static",false);
    StringNameNewWithLatin1Chars(&space_name,"space",false);
    StringNameNewWithLatin1Chars(&body_name,"body",false);
    StringNameNewWithLatin1Chars(&center_name,"center",false);
    GDExtensionPropertyInfo args[]={property,property,property,property};
    for(int j=0;j<4;j++)args[j].type=refit_types[j];
    args[0].name=&body_name;args[1].name=&center_name;args[3].name=&space_name;
    GDExtensionClassMethodArgumentMetadata meta[4]{};
    property.type=GDEXTENSION_VARIANT_TYPE_INT;
    mi.name=&refit_name;mi.call_func=refit_call;mi.ptrcall_func=refit_ptrcall;
    mi.argument_count=3;mi.arguments_info=args;mi.arguments_metadata=meta;
    mi.return_value_metadata=GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64;
    ClassdbRegisterExtensionClassMethod(library,&klass,&mi);
    mi.name=&static_refit_name;mi.argument_count=4;mi.method_userdata=&static_refit_name;
    ClassdbRegisterExtensionClassMethod(library,&klass,&mi);
    contact_init();
    native_refit=resolve_native_refit();
    stream::init();
    driven::init();
    fit_rid.load("CollisionObject3D","get_rid",2944877500LL);
}
void stop(void*,GDExtensionInitializationLevel level) {
    if(level!=GDEXTENSION_INITIALIZATION_SCENE) return;
    contact_view.report();
    ClassdbUnregisterExtensionClass(library,&klass);
    for(auto name:{&static_refit_name,&space_name})
        VariantGetPtrDestructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(name);
    for(auto name:{&klass,&parent,&method,&parameter,&empty_name,&size_method,&surface_name,&resize_name,&refit_name,&body_name,&center_name,&server,&scan_name,&state_name,&flags_name,&state_type,&loose_name,&deck_name})
        VariantGetPtrDestructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(name);
}
}
#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT __attribute__((visibility("default")))
#endif
extern "C" EXPORT GDExtensionBool office_init(GDExtensionInterfaceGetProcAddress get,
        GDExtensionClassLibraryPtr lib,GDExtensionInitialization *initialization) {
    library=lib;
#define LOAD(X,key) X=reinterpret_cast<decltype(X)>(get(#key)); if(!X) return false
    LOAD(StringNameNewWithLatin1Chars,string_name_new_with_latin1_chars);
    LOAD(ClassdbConstructObject2,classdb_construct_object2);
    LOAD(ObjectSetInstance,object_set_instance);
    LOAD(ClassdbRegisterExtensionClass5,classdb_register_extension_class5);
    LOAD(ClassdbRegisterExtensionClassMethod,classdb_register_extension_class_method);
    LOAD(ClassdbUnregisterExtensionClass,classdb_unregister_extension_class);
    LOAD(VariantGetType,variant_get_type);
    LOAD(VariantConstruct,variant_construct);
    LOAD(ObjectGetInstanceFromId,object_get_instance_from_id);
    LOAD(ObjectCastTo,object_cast_to);
    LOAD(ClassdbGetClassTag,classdb_get_class_tag);
    LOAD(VariantDuplicate,variant_duplicate);
    LOAD(VariantCall,variant_call);
    LOAD(VariantDestroy,variant_destroy);
    LOAD(GetVariantGetInternalPtrFunc,variant_get_ptr_internal_getter);
    LOAD(VariantGetPtrDestructor,variant_get_ptr_destructor);
    LOAD(VariantGetPtrBuiltinMethod,variant_get_ptr_builtin_method);
    LOAD(PackedByteArrayOperatorIndex,packed_byte_array_operator_index);
    LOAD(PackedByteArrayOperatorIndexConst,packed_byte_array_operator_index_const);
    LOAD(PackedFloat32ArrayOperatorIndex,packed_float32_array_operator_index);
    LOAD(PackedVector3ArrayOperatorIndex,packed_vector3_array_operator_index);
    LOAD(PackedVector3ArrayOperatorIndexConst,packed_vector3_array_operator_index_const);
    LOAD(GetVariantFromTypeConstructor,get_variant_from_type_constructor);
    LOAD(GetVariantToTypeConstructor,get_variant_to_type_constructor);
    LOAD(GlobalGetSingleton,global_get_singleton);
    LOAD(ClassdbGetMethodBind,classdb_get_method_bind);
    LOAD(ObjectMethodBindPtrcall,object_method_bind_ptrcall);
#undef LOAD
    initialization->minimum_initialization_level=GDEXTENSION_INITIALIZATION_SCENE;
    initialization->initialize=init;
    initialization->deinitialize=stop;
    return true;
}

// Load only the known export of the running executable. Stock templates
// and unsupported platforms continue to use PhysicsDirectBodyState3D.
#if defined(_WIN64)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif
namespace {
NativeRefit resolve_native_refit(){
#if defined(_WIN64)
    const auto *env=std::getenv("CQ_BATCH_SHAPES");
    if(env && !std::strcmp(env,"0"))return nullptr;
    if(const auto image=GetModuleHandleW(nullptr)){
        const auto address=GetProcAddress(image,"cq_jolt_refit_v1");
        NativeRefit reader{};
        static_assert(sizeof(reader)==sizeof(address));
        std::memcpy(&reader,&address,sizeof(reader));
        return reader;
    }
#endif
    return nullptr;
}
office::ContactViewV1 resolve_contact_view(){
#if defined(_WIN64)
    const auto image=GetModuleHandleW(nullptr);
    if(image){
        const auto address=GetProcAddress(image,"cq_jolt_contact_view_v1");
        office::ContactViewV1 reader{};
        static_assert(sizeof(reader)==sizeof(address));
        std::memcpy(&reader,&address,sizeof(reader));
        return reader;
    }
#endif
    return nullptr;
}
}

