"""打开 Pearl135.blend，附入已定稿的外围底面和桥件，另存最终可编辑母版。"""
from pathlib import Path
import bpy,sys,json
sys.dont_write_bytecode=True
here=Path(__file__).resolve().parent
sys.path.insert(0,str(here))
from kit import collection
from manifest import read_scene
src=here.parents[1]/'SourceArt/Pearl'
out=Path(sys.argv[sys.argv.index('--')+1])
assert not out.exists(),out
scene=bpy.context.scene
assert scene['CantonTower']=='135 degrees / 24 columns / 46 rings'
data=read_scene(src)
for key in data['replace']:
    prior=scene.objects[key]
    prior.name='Archive_'+key
    prior.data.name='Archive_'+key
    prior.hide_render=prior.hide_viewport=True
    del prior['Pearl']
    for c in list(prior.users_collection):c.objects.unlink(prior)
    collection('Original / Archive').objects.link(prior)
names=sorted(data['packages']['Backshore'])
with bpy.data.libraries.load(str(src/'Backshore.blend'),link=False) as (old,new):
    assert set(names)<=set(old.objects)
    new.objects=names.copy()
for key,obj in zip(names,new.objects):
    assert obj.name==key and obj.data.name==key,(key,obj.name,obj.data.name)
    collection(obj['District']).objects.link(obj)
    assert len(obj.data.materials)==len(data['meshes'][key]['slots'])
    for i,name in enumerate(data['meshes'][key]['slots']):
        assert obj.data.materials[i].name.split('.')[0]==name
        obj.data.materials[i]=bpy.data.materials[name]
bpy.context.view_layer.update()
items={o.name:o for o in scene.objects if o.get('Pearl')}
assert len(items)==len(data['actors'])
for row in data['actors']:
    obj=items[row['name']]
    assert obj.data.name==row['mesh'] and not obj.hide_render
    assert max(abs(a-b) for a,b in zip(obj.location,row['xyz']))<.001,row
assert bpy.ops.wm.save_as_mainfile(filepath=str(out),compress=True)=={'FINISHED'}
print('FINAL',len(items),len(data['meshes']),out)
