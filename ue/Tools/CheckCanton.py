import unreal as u, json
from pathlib import Path
src=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))/'SourceArt'/'Canton'
bounds=json.loads((src/'WorldBounds.json').read_text('utf8'))
placed=json.loads((src/'Placement.json').read_text('utf8'))
ed=u.get_editor_subsystem(u.EditorActorSubsystem)
sm=u.get_editor_subsystem(u.StaticMeshEditorSubsystem)
objects=[a for a in ed.get_all_level_actors() if isinstance(a,u.StaticMeshActor) and a.get_actor_label().startswith('SM_GZ')]
assert len(objects)==len(bounds)==162
result={}
for a in objects:
    key=a.get_actor_label().split(' ')[0]
    mesh=a.static_mesh_component.static_mesh
    p,b=a.get_actor_bounds(False)
    row=bounds[key]
    error=max(abs(i-j) for i,j in zip([p.x/100,-p.y/100,p.z/100,b.x/50,b.y/50,b.z/50],row['mid']+row['extent']))
    result[key]=round(error,6)
    assert a.static_mesh_component.get_material(0).get_name()=='MI_'+placed[key]['mats'][0]
    if row['tri']>=20000 and not sm.get_nanite_settings(mesh).get_editor_property('enabled'):
        opt=sm.get_nanite_settings(mesh)
        opt.set_editor_property('enabled',True)
        sm.set_nanite_settings(mesh,opt,True)
        u.EditorAssetLibrary.save_loaded_asset(mesh,False)
    if key in ['SM_GZ113','SM_GZ017','SM_GZ006','SM_GZ080','SM_GZ021']:
        body=mesh.get_editor_property('body_setup')
        body.set_editor_property('collision_trace_flag',u.CollisionTraceFlag.CTF_USE_COMPLEX_AS_SIMPLE)
        u.EditorAssetLibrary.save_loaded_asset(mesh,False)
report={'max_error_m':max(result.values()),'mismatches':{k:v for k,v in result.items() if v>.01},'count':len(objects),'nanite':[a.get_actor_label() for a in objects if sm.get_nanite_settings(a.static_mesh_component.static_mesh).get_editor_property('enabled')]}
(src/'ImportReport.json').write_text(json.dumps(report,indent=2,ensure_ascii=False),'utf8')
print('CAD REPORT',str(report)[:300])
