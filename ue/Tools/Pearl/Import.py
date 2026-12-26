"""完整编辑器打开 /Game/Maps/Canton 后运行。先装配并遍历核验，最后才保存。"""
import unreal as u
from pathlib import Path
import json,sys,re,math
root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
sys.path.insert(0,str(root/'Tools/Pearl'))
import Landscape as terrain
src=root/'SourceArt/Pearl'
folder='/Game/Pearl'
lib=u.EditorAssetLibrary
mat=u.MaterialEditingLibrary
tools=u.AssetToolsHelpers.get_asset_tools()
editor=u.get_editor_subsystem(u.UnrealEditorSubsystem)
actors=u.get_editor_subsystem(u.EditorActorSubsystem)
levels=u.get_editor_subsystem(u.LevelEditorSubsystem)
from manifest import read_scene
from survey import GROVE_MOVES
data=read_scene(src)
legacy=json.loads((root/'SourceArt/Canton/Placement.json').read_text('utf8'))

def assets(dest=folder,prefix="SM_PR_"):
    meshes={}
    if lib.does_directory_exist(dest+'/Meshes'):
        for path in lib.list_assets(dest+'/Meshes'):
            name=path.split('.')[-1]
            i=name.find(prefix)
            if i>=0:meshes[name[i:]]=path
    return meshes

def import_fbx(package,expected,source=src,dest=folder,prefix="SM_PR_"):
    if expected.issubset(assets(dest,prefix)):return
    opts=u.FbxImportUI()
    opts.automated_import_should_detect_type=False
    opts.mesh_type_to_import=u.FBXImportType.FBXIT_STATIC_MESH
    opts.import_mesh=True
    opts.import_materials=opts.import_textures=opts.import_as_skeletal=opts.import_animations=False
    d=opts.static_mesh_import_data
    for key,value in [('combine_meshes',False),('auto_generate_collision',False),('generate_lightmap_u_vs',False),
                      ('convert_scene',True),('convert_scene_unit',True),('force_front_x_axis',False)]:
        d.set_editor_property(key,value)
    t=u.AssetImportTask()
    t.filename=str(source/(package+'.fbx'))
    t.destination_path=dest+'/Meshes'
    t.automated=t.save=True
    t.replace_existing=False
    t.options=opts
    t.factory=u.FbxFactory()
    world=editor.get_editor_world()
    toggle='Interchange.FeatureFlags.Import.FBX'
    original=u.SystemLibrary.get_console_variable_int_value(toggle)
    try:
        u.SystemLibrary.execute_console_command(world,toggle+' 0')
        tools.import_asset_tasks([t])
    finally:
        u.SystemLibrary.execute_console_command(world,toggle+' '+str(original))
    assert expected.issubset(assets(dest,prefix)),sorted(expected-set(assets(dest,prefix)))
    print('PEARL FBX IMPORT',len(expected))

def instance(key,info,nanite=False,check_only=False):
    if 'legacy' in info:
        mid=legacy['SM_GZ%03d'%info['legacy']]['mats'][0]
        ins=lib.load_asset('/Game/Canton/Materials/MI_'+mid)
        assert ins
        return ins
    path=folder+'/Materials'
    name='MI_'+key
    if check_only:assert lib.does_asset_exist(path+'/'+name),name
    ins=lib.load_asset(path+'/'+name) if lib.does_asset_exist(path+'/'+name) else tools.create_asset(
        name,path,u.MaterialInstanceConstant,u.MaterialInstanceConstantFactoryNew())
    assert ins
    parent=lib.load_asset('/Game/Finish/Materials/M_Street')
    assert parent
    values={'Metallic':info['metal'],'Roughness':info['rough'],'Radiance':info['radiance'],
          'Glazing':int(info['floor']>0),'FloorHeight':info['floor']*100,'FloorBase':-28,
          'BayWidth':345,'River':int(info['river']),'Foliage':int(info['leaf'])}
    def matches():
        if ins.get_editor_property('parent')!=parent:return False
        if nanite and not mat.has_material_usage(ins,u.MaterialUsage.MATUSAGE_NANITE):return False
        for k,v in values.items():
            if not math.isclose(mat.get_material_instance_scalar_parameter_value(ins,k),float(v),abs_tol=.0001):
                return False
        for k in ('Albedo','LightColor'):
            c=mat.get_material_instance_vector_parameter_value(ins,k)
            if max(abs(a-b) for a,b in zip((c.r,c.g,c.b),info['rgb']))>.00001:return False
        return True
    if matches():return ins
    assert not check_only,'Pearl material differs from source: '+name
    mat.set_material_instance_parent(ins,parent)
    for k in ['Albedo','LightColor']:
        mat.set_material_instance_vector_parameter_value(ins,k,u.LinearColor(*info['rgb'],1))
    for k,v in values.items():
        mat.set_material_instance_scalar_parameter_value(ins,k,float(v))
    if nanite:
        # 新实例在首次挂入网格和保存之前即声明 Nanite 用法，避免开图时临时补标志。
        mat.set_material_usage_override(ins,u.MaterialUsage.MATUSAGE_NANITE,True,True)
        assert mat.has_material_usage(ins,u.MaterialUsage.MATUSAGE_NANITE),name
    mat.update_material_instance(ins)
    assert matches(),name
    assert lib.save_loaded_asset(ins,False)
    return ins

def cm(xyz):
    x,y,z=xyz
    return u.Vector(x*100,-y*100,z*100)

def references():
    # 使用标签而不是世界遍历顺序，阻止损伤部件被误换。
    old={}
    for a in actors.get_all_level_actors():
        if not isinstance(a,u.StaticMeshActor):continue
        tags=a.get_editor_property('tags')
        if tags and re.fullmatch('SM_GZ[0-9]{3}',str(tags[0])):
            k=int(str(tags[0])[-3:])
            assert k not in old,k
            old[k]=a
    assert len(old)==162,len(old)
    protected=set(range(72))|set(range(110,125))
    assert protected.isdisjoint(data['retire'])
    for k in protected:
        a=old[k]
        target=cm(legacy['SM_GZ%03d'%k]['xyz'])
        d=a.get_actor_location()-target
        assert max(abs(d.x),abs(d.y),abs(d.z))<.2,(k,d)
    return old

def resolve(mesh,row):
    slots=mesh.get_editor_property('static_materials')
    assert len(slots)==len(row['slots']),(mesh.get_name(),len(slots),row['slots'])
    names=[str(s.get_editor_property('material_slot_name')) for s in slots]
    if len(names)==1:return row['slots']
    assert set(names)==set(row['slots']),(mesh.get_name(),names,row['slots'])
    return names

def check_bounds(mesh,row):
    bounds=mesh.get_bounds()
    loc=cm([(a+b)*.5 for a,b in zip(row['min'],row['max'])])
    ext=u.Vector(*[(b-a)*50 for a,b in zip(row['min'],row['max'])])
    d=bounds.origin-loc
    q=bounds.box_extent-ext
    error=max(abs(v) for v in (d.x,d.y,d.z,q.x,q.y,q.z))
    assert error<1.,(mesh.get_name(),error,bounds.origin,loc)
    return error

def scene_meshes():
    paths=assets()
    supplement=assets(folder+'/Backshore')
    assert set(supplement)==data['packages']['Backshore']
    paths.update(supplement)
    return paths

def sync(check_only=False,validate_tower=None):
    world=editor.get_editor_world()
    assert world.get_path_name().startswith('/Game/Maps/Canton.'),world.get_path_name()
    if not check_only:assert not u.EditorLoadingAndSavingUtils.get_dirty_map_packages()
    old=references()
    if not check_only:
        for package,expected in data['packages'].items():
            import_fbx(package,expected,dest=folder+'/Backshore' if package=='Backshore' else folder)
    paths=scene_meshes()
    assert set(paths)==set(data['meshes'])
    import runpy
    nanite=runpy.run_path(str(root/'Tools/Pearl/Nanite.py'))
    mats={}
    needed={slot for mesh in nanite['plan'](data) for slot in data['meshes'][mesh]['slots']}
    for key,item in data['materials'].items():mats[key]=instance(key,item,key in needed,check_only)
    import MeshReadback
    loaded={}
    maxerror=0.
    for key,row in data['meshes'].items():
        mesh=lib.load_asset(paths[key])
        slots=resolve(mesh,row)
        maxerror=max(maxerror,MeshReadback.check(mesh,row))
        if not check_only and any(mesh.get_material(i)!=mats[n] for i,n in enumerate(slots)):
            for index,name in enumerate(slots):mesh.set_material(index,mats[name])
            # 岸线、桥、街道、地标可碰撞，低成本布景和水面不生成阻挡体。
            if not key.startswith(('SM_PR_Grove','SM_PR_PearlRiver','SM_PR_Legacy','SM_PR_Ridge','SM_PR_SkylineEdge','SM_PR_Exterior')):
                body=mesh.get_editor_property('body_setup')
                assert body,key
                body.set_editor_property('collision_trace_flag',u.CollisionTraceFlag.CTF_USE_COMPLEX_AS_SIMPLE)
            assert lib.save_loaded_asset(mesh,False)
        for j,slot in enumerate(slots):
            item=data['materials'][slot]
            expected='MI_'+(legacy['SM_GZ%03d'%item['legacy']]['mats'][0] if 'legacy' in item else slot)
            assert mesh.get_material(j) and mesh.get_material(j).get_name()==expected,(key,j,expected)
        loaded[key]=mesh
    nanite['apply'](data,loaded,check_only)
    runpy.run_path(str(root/'Tools/Pearl/Usage.py'))['check'](data,loaded,check_only)
    if check_only:
        (src/'GeometryReadback.json').write_text(json.dumps(MeshReadback.values,indent=1),'utf8')
    print('PEARL MATERIALS VERIFIED',len(loaded),maxerror)
    by_name={a.get_actor_label():a for a in actors.get_all_level_actors()}
    for row in data['actors']:
        key=row['mesh']
        label=row['name']
        loc=cm(row['xyz'])
        rot=u.Rotator(roll=0,pitch=0,yaw=-row['yaw'])
        a=by_name.get(label)
        if not a:
            assert not check_only,label
            a=actors.spawn_actor_from_class(u.StaticMeshActor,loc,rot)
            assert a
            a.set_actor_label(label)
            a.set_folder_path('Pearl/'+row['district'])
            a.set_actor_scale3d(u.Vector(*row['scale']))
            a.set_editor_property('tags',['Pearl',key])
            a.static_mesh_component.set_static_mesh(loaded[key])
            if key.startswith(('SM_PR_Grove','SM_PR_PearlRiver','SM_PR_Legacy','SM_PR_Ridge','SM_PR_SkylineEdge','SM_PR_Exterior')):
                a.set_actor_enable_collision(False)
        if not check_only and key in data['replace'] and a.static_mesh_component.static_mesh!=loaded[key]:
            before=a.static_mesh_component.static_mesh
            assert before.get_path_name().startswith('/Game/Pearl/Meshes/') and before.get_name().endswith(key)
            a.modify()
            a.static_mesh_component.modify()
            a.static_mesh_component.set_static_mesh(loaded[key])
            a.set_actor_location(loc,False,True)
        if not check_only and label in GROVE_MOVES:
            position=a.get_actor_location()
            if abs(position.x-GROVE_MOVES[label][0]*100)<.1:
                assert abs(position.y-loc.y)<.1 and abs(position.z-loc.z)<.1
                a.modify()
                a.set_actor_location(loc,False,True)
        d=a.get_actor_location()-loc
        assert a.static_mesh_component.static_mesh==loaded[key] and max(abs(d.x),abs(d.y),abs(d.z))<.1,label
        assert abs((a.get_actor_rotation().yaw+row['yaw']+180)%360-180)<.001,label
        scale=a.get_actor_scale3d()
        assert max(abs(a-b) for a,b in zip((scale.x,scale.y,scale.z),row['scale']))<.0001,label
    for name,(loc,to,lens) in data['views'].items():
        label='Survey_'+name
        if label not in by_name:
            assert not check_only,label
            cam=actors.spawn_actor_from_class(u.CameraActor,cm(loc),u.MathLibrary.find_look_at_rotation(cm(loc),cm(to)))
            cam.set_actor_label(label)
            cam.set_folder_path('Pearl/Survey')
            cam.camera_component.set_field_of_view(math.degrees(2*math.atan(18/lens)))
    for i in data['retire']:
        a=old[i]
        if not check_only:
            a.set_actor_hidden_in_game(True)
            a.set_actor_enable_collision(False)
            a.set_folder_path('Canton/Replaced')
            a.static_mesh_component.set_visibility(False)
        assert not a.static_mesh_component.is_visible(),i
    print('PEARL MODULES VERIFIED',len(data['actors']))
    result=terrain.apply(check_only)
    if validate_tower:validate_tower(old,check_only)
    if not check_only:
        actors.set_selected_level_actors([])
        assert levels.save_current_level()
    report=dict(map=world.get_path_name(),readback=check_only,meshes=len(loaded),actors=len(data['actors']),
        max_error_cm=maxerror,terrain=result,retained_damage_components=82,retired=data['retire'])
    (src/('Readback.json' if check_only else 'ImportReport.json')).write_text(json.dumps(report,indent=2),'utf8')
    print('PEARL VERIFIED',report)

if __name__=='__main__':sync()

