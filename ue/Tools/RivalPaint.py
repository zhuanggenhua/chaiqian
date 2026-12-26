import unreal as u
ed=u.get_editor_subsystem(u.EditorActorSubsystem)
lib=u.EditorAssetLibrary
m=u.MaterialEditingLibrary
assert not u.EditorLoadingAndSavingUtils.get_dirty_map_packages() and not u.EditorLoadingAndSavingUtils.get_dirty_content_packages()
assert u.get_editor_subsystem(u.UnrealEditorSubsystem).get_editor_world().get_path_name()=='/Game/Maps/Canton.Canton'
livery={}
for k,rgb in [('11',(.36,.063,.024)),('04',(.14,.035,.023)),('01',(.66,.28,.07))]:
    key='MI_ZH_'+k
    path='/Game/ZH01/Materials/'+key
    mi=lib.load_asset(path+'_Rust') if lib.does_asset_exist(path+'_Rust') else lib.duplicate_asset(path,path+'_Rust')
    m.set_material_instance_vector_parameter_value(mi,'Albedo',u.LinearColor(*rgb,1))
    m.update_material_instance(mi)
    lib.save_loaded_asset(mi,False)
    livery[key]=mi
for a in ed.get_all_level_actors():
    if a.actor_has_tag('Rival'):
        sc=a.static_mesh_component
        for i in range(sc.get_num_materials()):
            name=sc.static_mesh.get_material(i).get_name()
            if name in livery: sc.set_material(i,livery[name])
assert u.get_editor_subsystem(u.LevelEditorSubsystem).save_current_level()
