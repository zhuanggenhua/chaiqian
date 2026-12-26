"""把 Nanite 合并包围盒与未裁减的输入模型和回退 LOD0 分开测量。"""
import unreal as u
from pathlib import Path
import json,runpy
root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
values={}

def xyz(v):return [v.x,v.y,v.z]
def measure(mesh,row):
    raw=mesh.get_bounds()
    target=[row['min'][0]*100,-row['max'][1]*100,row['min'][2]*100,row['max'][0]*100,-row['min'][1]*100,row['max'][2]*100]
    render=xyz(raw.origin-raw.box_extent)+xyz(raw.origin+raw.box_extent)
    result={'expected':target,'visibility':render}
    for mode in ('SOURCE_MODEL','RENDER_DATA'):
        mesh_data=u.DynamicMesh()
        lod=u.GeometryScriptMeshReadLOD()
        lod.set_editor_property('lod_type',getattr(u.GeometryScriptLODType,mode))
        opts=u.GeometryScriptCopyMeshFromAssetOptions()
        returned=u.GeometryScript_AssetUtils.copy_mesh_from_static_mesh(mesh,mesh_data,opts,lod)
        assert mesh_data.get_triangle_count()>0,(mesh.get_name(),mode,returned)
        bounds=u.GeometryScript_MeshQueries.get_mesh_bounding_box(mesh_data)
        box=xyz(bounds.min)+xyz(bounds.max)
        result[mode]=dict(triangles=mesh_data.get_triangle_count(),bounds=box,
                          residual_cm=max(abs(p-q) for p,q in zip(box,target)))
    result['cull_inset_cm']=max([a-b for a,b in zip(render[:3],target[:3])]+[b-a for a,b in zip(render[3:],target[3:])])
    result['cull_padding_cm']=max(abs(a-b) for a,b in zip(render,target))
    result['triangles']=row['tri']
    values[mesh.get_name()]=result
    return result

def check(mesh,row):
    r=measure(mesh,row)
    key=mesh.get_name()
    # Nanite 按全部层级的簇合并可见性范围，不能用来反推顶点位置。
    # 对原始几何和回退 LOD0 分别核对三角数和六个极值，遮挡裁剪范围必须同时包含两者。
    for mode in ('SOURCE_MODEL','RENDER_DATA'):
        record=r[mode]
        assert record['triangles']==row['tri'],(key,mode,record,row['tri'])
        assert record['residual_cm']<1.,(key,mode,record)
    assert r['cull_inset_cm']<1.,(key,r)
    enabled=u.get_editor_subsystem(u.StaticMeshEditorSubsystem).get_nanite_settings(mesh).get_editor_property('enabled')
    if not enabled:assert r['cull_padding_cm']<1.,(key,r)
    return max(r[mode]['residual_cm'] for mode in ('SOURCE_MODEL','RENDER_DATA'))

if __name__=='__main__':
    api=runpy.run_path(str(root/'Tools/Pearl/Import.py'))
    print('GEOMETRY READER',u.GeometryScript_AssetUtils.copy_mesh_from_static_mesh.__doc__)
    print('GEOMETRY TYPES',[k for k in dir(u.GeometryScriptLODType) if k.isupper()])
    paths=api['scene_meshes']()
    for k in sorted(paths):
        mesh=u.EditorAssetLibrary.load_asset(paths[k])
        r=measure(mesh,api['data']['meshes'][k])
        print('VOLUME',k,r['triangles'],r['SOURCE_MODEL']['triangles'],r['RENDER_DATA']['triangles'],
              r['SOURCE_MODEL']['residual_cm'],r['RENDER_DATA']['residual_cm'],r['cull_inset_cm'],r['cull_padding_cm'])
    (root/'Saved/PearlMeshProbe.json').write_text(json.dumps(values,indent=1),'utf8')
    print('VOLUME PROBED',len(values))
