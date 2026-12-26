"""修正 Pearl 大范围静态网格的 VSM 投影路径。不改阴影、材质、碰撞和场景摆放。"""
from pathlib import Path
import runpy,json
from collections import Counter
import unreal as u
root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
src=root/'SourceArt/Pearl'
lib=u.EditorAssetLibrary

def plan(data):
    counts=Counter(r['mesh'] for r in data['actors'])
    chosen={}
    for row in data['actors']:
        name=row['mesh']
        mesh=data['meshes'][name]
        extent=max((b-a)*scale for a,b,scale in zip(mesh['min'],mesh['max'],row['scale']))
        if mesh['tri']>=2000 or counts[name]>=8 or extent>=500.:
            chosen[name]=dict(instances=counts[name],triangles=mesh['tri'])
    return chosen

def requirements():
    return dict(enabled=True,keep_percent_triangles=1.,trim_relative_error=0.,
        generate_fallback=u.NaniteGenerateFallback.ENABLED,
        fallback_target=u.NaniteFallbackTarget.PERCENT_TRIANGLES,
        fallback_percent_triangles=1.,fallback_relative_error=0.)

def apply(data,meshes,verify=False):
    # Material-only commandlets call plan(), which needs no mesh subsystem.
    sm=u.get_editor_subsystem(u.StaticMeshEditorSubsystem)
    assert sm,'Open the full editor when writing or reading mesh settings.'
    expected=requirements()
    chosen=plan(data)
    touched=[]
    assert set(meshes)==set(data['meshes'])
    # 原 Canton 结构、地形、塔和战斗程序网格不进入此列表。
    for name,summary in chosen.items():
        m=meshes[name]
        assert m.get_path_name().startswith(('/Game/Pearl/Meshes/','/Game/Pearl/Backshore/Meshes/')) and name.startswith('SM_PR_')
        before=m.get_editor_property('body_setup').get_editor_property('collision_trace_flag')
        materials=[m.get_material(i) for i in range(len(m.get_editor_property('static_materials')))]
        assert all(materials),name
        settings=sm.get_nanite_settings(m)
        if not verify and any(settings.get_editor_property(k)!=v for k,v in expected.items()):
            for k,v in expected.items():settings.set_editor_property(k,v)
            sm.set_nanite_settings(m,settings,True)
            assert lib.save_loaded_asset(m,False),name
            touched.append(name)
        saved=sm.get_nanite_settings(m)
        for k,v in expected.items():assert saved.get_editor_property(k)==v,(name,k,v)
        assert m.get_editor_property('body_setup').get_editor_property('collision_trace_flag')==before,name
        assert all(m.get_material(i)==material for i,material in enumerate(materials)),name
        summary.update(path=m.get_path_name(),collision=str(before))
        print('PEARL NANITE',name,summary['instances'],summary['triangles'])
    report=dict(readback=verify,settings={k:str(v) for k,v in expected.items()},changes=touched,
                assets=chosen,instances=sum(d['instances'] for d in chosen.values()),
                scene_tris=sum(d['instances']*d['triangles'] for d in chosen.values()))
    output=src/('NaniteReadback.json' if verify else 'NaniteReport.json')
    output.write_text(json.dumps(report,indent=2),'utf8')
    print('PEARL NANITE VERIFIED',verify,len(chosen),report['instances'],report['scene_tris'])

def main():
    api=runpy.run_path(str(root/'Tools/Pearl/Import.py'))
    world=api['editor'].get_editor_world()
    assert world.get_path_name().startswith('/Game/Maps/Canton.')
    assert not u.EditorLoadingAndSavingUtils.get_dirty_map_packages()
    paths=api['scene_meshes']()
    loaded={name:lib.load_asset(path) for name,path in paths.items()}
    apply(api['data'],loaded)
    assert not u.EditorLoadingAndSavingUtils.get_dirty_map_packages()

if __name__=='__main__':main()
