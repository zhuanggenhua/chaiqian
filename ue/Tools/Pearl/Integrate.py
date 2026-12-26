"""完整编辑器运行 Canton，合并增量资产和 135° 塔，最后成套更新关卡和破坏数据。"""
from pathlib import Path
from hashlib import sha256
from datetime import datetime
import json,runpy,shutil,os
import unreal as u
project=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
scripts=project/'Tools/Pearl'
api=runpy.run_path(str(scripts/'Import.py'))
stage=project/'SourceArt/Pearl/Tower135'
folder='/Game/Pearl/Tower135'
prefix='SM_T135_'
damage=project/'Content/Fabrication/Plaza.bin'
level=project/'Content/Maps/Canton.umap'
lib=u.EditorAssetLibrary
sm=u.get_editor_subsystem(u.StaticMeshEditorSubsystem)

def read(p):return json.loads(p.read_text('utf8'))
def digest(p):return sha256(p.read_bytes()).hexdigest()
spec=read(stage/'Tower135.json')
checks=read(stage/'Checks.json')
legacy=read(project/'SourceArt/Canton/MeshPaths.json')
status={}

def tower(old,verify):
    expected=set(spec['meshes'])
    assert len(expected)==19
    if not verify:api['import_fbx']('Tower135',expected,stage,folder,prefix)
    paths=api['assets'](folder,prefix)
    assert set(paths)==expected,paths
    error=0.
    nanite=[]
    for i,item in enumerate(spec['parts']):
        key=item['mesh']
        tag=item['tag']
        row=spec['meshes'][key]
        assert tag=='SM_GZ%03d'%i
        actor=old[i]
        assert actor.get_actor_label().split(' ')[0]==tag
        assert str(actor.get_editor_property('tags')[0])==tag
        comp=actor.static_mesh_component
        initial=lib.load_asset(legacy[tag])
        mesh=lib.load_asset(paths[key])
        assert initial and mesh and comp.static_mesh in (initial,mesh),key
        signature='MI_'+row['slots'][0]
        material=comp.get_material(0)
        assert material and material.get_name()==signature and len(mesh.get_editor_property('static_materials'))==1,key
        error=max(error,api['check_bounds'](mesh,row))
        trace='collision_trace_flag'
        mode=initial.get_editor_property('body_setup').get_editor_property(trace)
        body=mesh.get_editor_property('body_setup')
        enabled=sm.get_nanite_settings(initial).get_editor_property('enabled')
        if enabled:nanite.append(key)
        if not verify:
            if mesh.get_material(0)!=material or body.get_editor_property(trace)!=mode or sm.get_nanite_settings(mesh).get_editor_property('enabled')!=enabled:
                mesh.set_material(0,material)
                body.set_editor_property(trace,mode)
                if sm.get_nanite_settings(mesh).get_editor_property('enabled')!=enabled:
                    sm.set_nanite_settings(mesh,sm.get_nanite_settings(initial),True)
                assert lib.save_loaded_asset(mesh,False)
            if comp.static_mesh!=mesh:
                actor.modify()
                comp.modify()
                comp.set_static_mesh(mesh)
        assert comp.static_mesh==mesh and comp.get_material(0)==material and mesh.get_material(0)==material,key
        assert sm.get_nanite_settings(mesh).get_editor_property('enabled')==enabled,key
        assert mesh.get_editor_property('body_setup').get_editor_property(trace)==mode,key
        rot=actor.get_actor_rotation()
        scale=actor.get_actor_scale3d()
        assert max(abs(x) for x in [rot.pitch,rot.yaw,rot.roll,scale.x-1,scale.y-1,scale.z-1])<.0001,key
        print('TOWER MODULE',tag,mesh.get_name(),signature,enabled)
    status.update(assets=paths,nanite=nanite,max_bounds_error_cm=error)

def main(verify=False):
    for name,signature in spec['files'].items():assert digest(stage/name)==signature,name
    assert checks['sha256']==spec['files']['Plaza.bin'] and checks['fbx_sha256']==spec['files']['Tower135.fbx']
    assert checks['turn_max_error_deg']<.0001 and checks['max_render_damage_error_m']<.0002
    assert digest(stage/'GZ032.bin')==spec['base_sha256']
    assert digest(damage) in (spec['base_sha256'],checks['sha256'])
    if verify:
        assert digest(damage)==checks['sha256']
        api['sync'](True,tower)
    else:
        backup=project/'Saved/PearlRestore'/datetime.now().strftime('%Y%m%d-%H%M%S-%f')
        backup.mkdir(parents=True)
        for p in (level,damage):
            shutil.copy2(p,backup/p.name)
            assert digest(p)==digest(backup/p.name)
        pending=backup/'Requested.bin'
        shutil.copy2(stage/'Plaza.bin',pending)
        assert digest(pending)==checks['sha256']
        print('TOWER BACKUP',backup)
        status.update(backup=str(backup))
        try:
            api['sync'](False,tower)
            os.replace(pending,damage)
            assert digest(damage)==checks['sha256']
        except BaseException:
            # 在独占命令行会话里，仅为本次写过的文件恢复入口快照。
            for p in (damage,level):
                if digest(backup/p.name)!=digest(p):
                    temp=backup/('Restore_'+p.name)
                    shutil.copy2(backup/p.name,temp)
                    os.replace(temp,p)
            raise
    status.update(readback=verify,map_sha256=digest(level),damage_sha256=digest(damage),turn_deg=checks['turn_deg'])
    (stage/('Readback.json' if verify else 'ImportReport.json')).write_text(json.dumps(status,indent=2),'utf8')
    print('TOWER VERIFIED',len(status['assets']),status['damage_sha256'],status['max_bounds_error_cm'],verify)

if __name__=='__main__':main()
