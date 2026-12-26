"""UE 5.9 -run=pythonscript -nullrhi. The only package saved is the shadow mesh."""
import unreal as u
from pathlib import Path

root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
dest='/Game/ZH01/White'
parent=dest+'/Shadow'
name='SK_White_Shadow'
filename=root/'Saved/Migration/WhiteShadow'/(name+'.fbx')
lib=u.EditorAssetLibrary
meshpath=parent+'/'+name
skeleton=lib.load_asset(dest+'/SK_White_Skeleton')
original=lib.load_asset(dest+'/SK_White')
material=lib.load_asset(dest+'/Materials/M_Rigid_White')
assert isinstance(original,u.SkeletalMesh)
assert isinstance(skeleton,u.Skeleton)
assert original.get_editor_property('skeleton')==skeleton
assert len(original.get_editor_property('materials'))==27
assert material.get_editor_property('two_sided')
assert material.get_editor_property('blend_mode')==u.BlendMode.BLEND_OPAQUE
assert material.get_editor_property('used_with_skeletal_mesh')
def setup(obj,**props):
    for k,v in props.items():obj.set_editor_property(k,v)
def inspect_rig(mesh):
    assert isinstance(mesh,u.SkeletalMesh)
    assert mesh.get_editor_property('skeleton')==skeleton
    comp=u.SkeletalMeshComponent()
    comp.set_skinned_asset_and_update(mesh)
    hierarchy=[(str(comp.get_bone_name(i)),str(comp.get_parent_bone(comp.get_bone_name(i))))
               for i in range(comp.get_num_bones())]
    assert len(hierarchy)==40,hierarchy
    return hierarchy
source_bones=inspect_rig(original)
u.log('SHADOW source hierarchy '+str(source_bones))
new=not lib.does_asset_exist(meshpath)
if new:
    task=u.AssetImportTask()
    ui=u.FbxImportUI()
    setup(ui,automated_import_should_detect_type=False,mesh_type_to_import=u.FBXImportType.FBXIT_SKELETAL_MESH,
        import_mesh=True,import_as_skeletal=True,import_animations=False,import_materials=False,import_textures=False,
        skeleton=skeleton,create_physics_asset=False)
    setup(ui.skeletal_mesh_import_data,convert_scene=True,convert_scene_unit=True,force_front_x_axis=False,
        update_skeleton_reference_pose=False,use_t0_as_ref_pose=False,
        import_meshes_in_bone_hierarchy=True,normal_import_method=u.FBXNormalImportMethod.FBXNIM_IMPORT_NORMALS)
    setup(task,filename=str(filename),automated=True,save=False,replace_existing=False,destination_path=parent,
          destination_name=name,options=ui,factory=u.FbxFactory())
    world=u.get_editor_subsystem(u.UnrealEditorSubsystem).get_editor_world()
    key='Interchange.FeatureFlags.Import.FBX'
    old=u.SystemLibrary.get_console_variable_int_value(key)
    try:
        u.SystemLibrary.execute_console_command(world,key+' 0')
        u.AssetToolsHelpers.get_asset_tools().import_asset_tasks([task])
    finally:u.SystemLibrary.execute_console_command(world,key+' '+str(old))
    u.log('SHADOW imported '+str(list(task.imported_object_paths)))
    made=list(task.get_objects())
    assert len(made)==1 and made[0].get_path_name()==meshpath+'.'+name,made
    mesh=made[0]
else:
    mesh=lib.load_asset(meshpath)
assert inspect_rig(mesh)==source_bones
slots=list(mesh.get_editor_property('materials'))
assert len(slots)==1,len(slots)
if new:
    slot=slots[0]
    slot.set_editor_property('material_interface',material)
    mesh.set_editor_property('materials',slots)
assert mesh.get_editor_property('materials')[0].get_editor_property('material_interface')==material
assert not mesh.get_editor_property('physics_asset')
editor=u.get_editor_subsystem(u.SkeletalMeshEditorSubsystem)
assert editor.get_num_sections(mesh,0)==1
if new:
    assert lib.save_loaded_asset(mesh,only_if_is_dirty=False)
u.log('SHADOW OK path='+mesh.get_path_name()+' bones=40 slots=1 doubleSided=1 opaque=1 new='+str(new))
