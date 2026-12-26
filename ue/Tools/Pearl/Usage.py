"""只持久化实际挂在 Pearl Nanite 网格上的材质实例用法。"""
from pathlib import Path
import json,runpy,re,hashlib
import unreal as u
root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
lib=u.EditorAssetLibrary
mat=u.MaterialEditingLibrary
folder='/Game/Pearl/Materials/'

def dirty():
    return {p.get_path_name() for p in u.EditorLoadingAndSavingUtils.get_dirty_content_packages()}

def check(data,loaded,verify):
    plan=runpy.run_path(str(root/'Tools/Pearl/Nanite.py'))['plan'](data)
    target={folder+'MI_'+slot for k in plan for slot in data['meshes'][k]['slots'] if slot.startswith('P_')}
    selected={}
    sm=u.get_editor_subsystem(u.StaticMeshEditorSubsystem)
    for key in plan:
        mesh=loaded[key]
        assert sm.get_nanite_settings(mesh).get_editor_property('enabled'),key
        for i in range(len(mesh.get_editor_property('static_materials'))):
            m=mesh.get_material(i)
            path=m.get_path_name().split('.')[0]
            if path in target:selected[path]=m
    assert set(selected)==target,target-set(selected)
    names=[k for k in dir(u.MaterialUsage) if k.upper().endswith('NANITE')]
    assert len(names)==1,names
    flag=getattr(u.MaterialUsage,names[0])
    # UE 可在装载期间临时补齐使用标志而抑制 Dirty。独立修复仅认日志中已复现、磁盘内容未变的实例。
    witnessed=root/'Saved/PearlUsageWitness.json'
    preflight=json.loads(witnessed.read_text('utf8')) if witnessed.exists() else {}
    changes=[]
    for path,inst in sorted(selected.items()):
        assert isinstance(inst,u.MaterialInstanceConstant) and path.startswith(folder+'MI_P_')
        asset=root/'Content/Pearl/Materials'/(inst.get_name()+'.uasset')
        reproduced=path in preflight and hashlib.sha256(asset.read_bytes()).hexdigest()==preflight[path]
        if reproduced or not mat.has_material_usage(inst,flag):
            assert not verify,path
            mat.set_material_usage_override(inst,flag,True,True)
        assert mat.has_material_usage(inst,flag),path
        if reproduced or path in dirty():
            assert not verify,('unsaved Nanite material',path)
            assert lib.save_loaded_asset(inst,False),path
            changes.append(path)
            print('PEARL USAGE SAVED',path)
    assert not target&dirty(),target&dirty()
    report=dict(readback=verify,materials=sorted(target),changes=changes,usage=str(flag))
    (root/'SourceArt/Pearl'/('UsageReadback.json' if verify else 'UsageReport.json')).write_text(json.dumps(report,indent=1),'utf8')
    print('PEARL USAGE VERIFIED',verify,len(selected),len(changes))

if __name__=='__main__':
    api=runpy.run_path(str(root/'Tools/Pearl/Import.py'))
    assert api['editor'].get_editor_world().get_path_name().startswith('/Game/Maps/Canton.')
    info=api['scene_meshes']()
    check(api['data'],{k:lib.load_asset(path) for k,path in info.items()},False)
