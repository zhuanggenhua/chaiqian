"""Import the 19 original rigid groups and map FBX slots by imported names."""
from pathlib import Path
import math, json
import unreal as u
root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
src=root/'SourceArt'/'ZH01'
rig=json.loads((src/'Rig.json').read_text('utf8'))
dest='/Game/ZH01'
lib=u.EditorAssetLibrary
tools=u.AssetToolsHelpers.get_asset_tools()
mat=u.MaterialEditingLibrary
def import_assets():
    if not lib.does_asset_exist(dest+'/Meshes/ZH01_SM_ZH_Body'):
        opt=u.FbxImportUI()
        opt.automated_import_should_detect_type=False
        opt.mesh_type_to_import=u.FBXImportType.FBXIT_STATIC_MESH
        opt.import_mesh=True
        opt.import_materials=opt.import_textures=opt.import_as_skeletal=opt.import_animations=False
        data=opt.static_mesh_import_data
        for k,v in dict(combine_meshes=False,generate_lightmap_u_vs=False,auto_generate_collision=False,convert_scene=True,convert_scene_unit=True,force_front_x_axis=False).items():
            data.set_editor_property(k,v)
        t=u.AssetImportTask()
        t.filename=str(src/'ZH01.fbx')
        t.destination_path=dest+'/Meshes'
        t.automated=t.save=True
        t.options=opt
        t.factory=u.FbxFactory()
        world=u.get_editor_subsystem(u.UnrealEditorSubsystem).get_editor_world()
        toggle='Interchange.FeatureFlags.Import.FBX'
        old=u.SystemLibrary.get_console_variable_int_value(toggle)
        try:
            u.SystemLibrary.execute_console_command(world,toggle+' 0')
            tools.import_asset_tasks([t])
        finally:
            u.SystemLibrary.execute_console_command(world,toggle+' '+str(old))
    paths={p.split('.')[-1].removeprefix('ZH01_'):p for p in lib.list_assets(dest+'/Meshes')}
    assert paths.keys()==rig['parts'].keys(),list(paths)[:4]
    return paths
def prepare(paths):
    parent=lib.load_asset('/Game/Canton/Materials/M_Surface')
    instances={}
    for key,p in rig['palette'].items():
        name='MI_'+key
        path=dest+'/Materials/'+name
        mi=lib.load_asset(path) if lib.does_asset_exist(path) else tools.create_asset(name,dest+'/Materials',u.MaterialInstanceConstant,u.MaterialInstanceConstantFactoryNew())
        mat.set_material_instance_parent(mi,parent)
        for prop,field in [('Albedo','base'),('LightColor','emit')]:
            mat.set_material_instance_vector_parameter_value(mi,prop,u.LinearColor(*p[field]))
        for prop,field in [('Roughness','rough'),('Metallic','metal'),('Radiance','strength')]:
            mat.set_material_instance_scalar_parameter_value(mi,prop,p[field])
        mat.update_material_instance(mi)
        lib.save_loaded_asset(mi,False)
        instances[key]=mi
    for name,path in paths.items():
        mesh=lib.load_asset(path)
        keys=[str(x.get_editor_property('material_slot_name')) for x in mesh.get_editor_property('static_materials')]
        assert set(keys)<=set(rig['parts'][name]['materials']),(name,keys)
        for i,key in enumerate(keys): mesh.set_material(i,instances[key])
        mesh.get_editor_property('body_setup').set_editor_property('collision_trace_flag',u.CollisionTraceFlag.CTF_USE_COMPLEX_AS_SIMPLE)
        lib.save_loaded_asset(mesh,False)
    print('ZH READY',len(paths),len(instances))
def place(paths):
    ed=u.get_editor_subsystem(u.EditorActorSubsystem)
    assert u.get_editor_subsystem(u.UnrealEditorSubsystem).get_editor_world().get_path_name()=='/Game/Maps/Canton.Canton'
    previous={a.get_actor_label():a for a in ed.get_all_level_actors()}
    for team,origin,angle in [('Pilot',(-33,136,0),-136),('Rival',(34,66,0),44)]:
        rad=math.radians(angle)
        rot=u.Rotator(yaw=angle)
        for key,path in paths.items():
            joint=key.removeprefix('SM_ZH_')
            label=team+'_'+joint
            x,y,z=rig['parts'][key]['pivot']
            loc=u.Vector(*origin)*100+u.Vector(x*math.cos(rad)+y*math.sin(rad),x*math.sin(rad)-y*math.cos(rad),z)*100
            a=previous.get(label) or ed.spawn_actor_from_class(u.StaticMeshActor,loc,rot)
            a.set_actor_label(label)
            a.set_folder_path('Battle/'+team)
            a.set_editor_property('tags',[team,joint])
            sc=a.static_mesh_component
            sc.set_mobility(u.ComponentMobility.MOVABLE)
            sc.set_static_mesh(lib.load_asset(path))
            a.set_actor_location_and_rotation(loc,rot,False,True)
    loc=u.Vector(6400,20600,2800)
    rot=u.MathLibrary.find_look_at_rotation(loc,u.Vector(0,10800,3450))
    cam=previous.get('Survey_Duel') or ed.spawn_actor_from_class(u.CameraActor,loc,rot)
    cam.set_actor_label('Survey_Duel')
    cam.set_folder_path('Survey')
    cam.camera_component.set_field_of_view(78)
    ed.set_selected_level_actors([])
    u.get_editor_subsystem(u.UnrealEditorSubsystem).set_level_viewport_camera_info(loc,rot)
    assert u.get_editor_subsystem(u.LevelEditorSubsystem).save_current_level()
if __name__=='__main__':
    paths=import_assets()
    prepare(paths)
    place(paths)
