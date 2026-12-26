"""Audit the delivered FBX stream, independently of the procedural generator.
Run Blender -b --factory-startup --python-exit-code 1 -P Tools/Pearl/CheckStreetTrees.py.
"""
from pathlib import Path
import bpy,json
import numpy as np
from collections import Counter

src=Path(__file__).resolve().parents[2]/'SourceArt/Pearl/StreetTrees'
report=json.loads((src/'TreeMeshes.json').read_text('utf8'))
assert set(report)=={f'SM_GZTree_{i}_{part}' for i in range(6) for part in ('Stem','Stump','Crown')}
bpy.ops.wm.read_factory_settings(use_empty=True)
for surface,size in [('Bark',1024),('Leaf',2048)]:
    for suffix in ('','_N'):
        tex=bpy.data.images.load(str(src/f'T_GZTree_{surface}{suffix}.png'))
        assert tuple(tex.size)==(size,size),tex.name
        if surface=='Leaf' and not suffix:
            # Alpha should not fill the atlas cells, bleed through borders, or
            # disappear when the cards shrink to eight pixels on distant trees.
            pixels=np.empty(size*size*4,np.float32)
            tex.pixels.foreach_get(pixels)
            a=pixels.reshape(size,size,4)[::-1,:,3]
            cells=a.reshape(4,512,4,512).transpose(0,2,1,3)
            assert cells[:,:,[0,-1],:].max()==cells[:,:,:,[0,-1]].max()==0
            for level in range(7):
                occupancy=(cells>.36).mean(axis=(2,3))
                assert .11<occupancy.min() and occupancy.max()<.63,(level,occupancy)
                side=cells.shape[2]//2
                cells=cells.reshape(4,4,side,2,side,2).mean(axis=(3,5))
trees={}
for name,metrics in report.items():
    code=int(name.split('_')[2])
    part=name.split('_')[3]
    status=bpy.ops.import_scene.fbx(filepath=str(src/(name+'.fbx')),use_image_search=False,colors_type='LINEAR')
    assert status=={'FINISHED'},name
    obj=bpy.data.objects[name]
    assert obj.type=='MESH' and obj.matrix_world.translation.length<.00001,name
    mesh=obj.data
    assert not mesh.validate(),name
    mesh.calc_loop_triangles()
    assert len(mesh.loop_triangles)==metrics['triangles'],name
    assert 240<len(mesh.loop_triangles)<12000,name
    assert min(t.area for t in mesh.loop_triangles)>1.e-10,name
    points=[obj.matrix_world@v.co for v in mesh.vertices]
    trees[code,part]=points
    for key,f in [('min',min),('max',max)]:
        for i in range(3):
            assert abs(f(p[i] for p in points)-metrics[key][i])<.0002,(name,key,i)
    assert len(mesh.uv_layers)==1 and len(mesh.color_attributes)==1,name
    assert [m.name.partition('.')[0] for m in mesh.materials]==(['Bark','Leaf'] if part=='Crown' else ['Bark']),name
    counts=Counter(f.material_index for f in mesh.polygons)
    assert counts[1]==metrics['sprigs']*8,(name,counts)
    if part=='Crown':
        assert 340<=metrics['sprigs']<=600 and metrics['tubes']>110,name
        layer=mesh.uv_layers.active.data
        for f in mesh.polygons:
            if f.material_index==0:continue
            uv=[layer[i].uv for i in f.loop_indices]
            tile_row=int(4*(1-sum(v[1] for v in uv)/len(uv)))
            assert tile_row in ({2,3} if code>=4 else {code//2}),(name,tile_row)
        assert max(p.z for p in points)>7.7,name
    print('FBX VERIFIED',name,dict(counts))

for i in range(6):
    root,shaft,crown=[trees[i,k] for k in ('Stump','Stem','Crown')]
    assert min(p.z for p in root)<-.15 and max(p.z for p in root)>.71
    assert min(p.z for p in shaft)<max(p.z for p in root)
    assert min(p.z for p in crown)<max(p.z for p in shaft)
    # Require each part to meet its neighbour near the trunk, not only in bounds.
    assert min((p-q).length for p in root if p.z>.6 for q in shaft if q.z<.9)<.06
    z=max(p.z for p in shaft)
    assert min((p-q).length for p in shaft if p.z>z-.6 for q in crown if z-.65<q.z<z+.22)<.19
print('STREET TREES FBX VERIFIED',len(report),'objects,',sum(m['triangles'] for m in report.values()),'triangles')

