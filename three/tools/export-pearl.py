"""Run with Blender 5.2 in background on the UE project's PearlFinal.blend.
The renderer can synchronously decode this payload in both Vite and file://.
"""
from pathlib import Path
import json, struct, sys, zlib
import bpy
import numpy as np

source = Path(bpy.data.filepath)
assert source.name == 'PearlFinal.blend'
project = source.parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(project / 'Tools/Pearl'))
from manifest import read_scene

def read(path):
    return json.loads(path.read_text('utf-8-sig'))

site = source.parent
legacy = site.parent / 'Canton'
roster = read_scene(site)
report = read(site / 'Readback.json')
assert report['readback'] and report['map'] == '/Game/Maps/Canton.Canton'
assert len(roster['actors']) == report['actors'] == 621
assert len(roster['meshes']) == report['meshes'] == 156
assert set(report['retired']) == set(roster['retire'])
placement = read(legacy / 'Placement.json')
scene = bpy.context.scene
assert scene['CantonTower'] == '135 degrees / 24 columns / 46 rings'
old = {int(o['SourceTag'][-3:]):o for o in scene.objects if o.get('SourceTag')}
assert len(old) == 162
palette = read(legacy / 'Palette.json')
for key, mat in roster['materials'].items():
    if 'legacy' in mat:
        mat = palette[placement['SM_GZ%03d'%mat['legacy']]['mats'][0]]
    palette[key] = mat
data = dict(version=1, meshes=[], materials=palette, terrain=[], retired=sorted(roster['retire']))
raw = bytearray()

def put(array):
    while len(raw) % 4:
        raw.append(0)
    offset = len(raw)
    raw.extend(array.tobytes())
    return offset

def coordinates(obj, world=True):
    v = np.empty((len(obj.data.vertices),3),'<f4')
    obj.data.vertices.foreach_get('co',v.ravel())
    if world:
        m = np.array(obj.matrix_world)
        v = v @ m[:3,:3].T + m[:3,3]
    return v

def triangles(mesh):
    mesh.calc_loop_triangles()
    t = np.empty((len(mesh.loop_triangles),3),'<i4')
    mesh.loop_triangles.foreach_get('vertices',t.ravel())
    return t

def write_mesh(name, v, t, groups, actors=None, damage=None):
    assert len(t) and t.min() >= 0 and t.max() < len(v)
    assert sum(g[1] for g in groups) == len(t)
    # Blender XYZ metres to Three X/up/south. The shared web origin is added once.
    atlas = np.rint(v[:,[0,2,1]] * [1000,1000,-1000]).astype('<i4')
    record = dict(name=name,n=len(v),tri=len(t),xyz=put(atlas.T),groups=groups,
                  faces=put(t.astype('<u2' if len(v)<=65535 else '<u4')))
    if actors is not None:record['instances'] = actors
    if damage is not None:record['damage'] = damage
    data['meshes'].append(record)

# Actual preserved city meshes and 82 damage surfaces, including the 19 tower parts.
damage = {}
with (project / 'Content/Fabrication/Plaza.bin').open('rb') as stream:
    while header := stream.read(12):
        i,n,k = struct.unpack('<iii',header)
        x = np.frombuffer(stream.read(12*n),'<f4').reshape(n,3)
        t = np.frombuffer(stream.read(12*k),'<i4').reshape(k,3)
        damage[i]=(x * [.01,-.01,.01],t)
assert len(damage)==82 and set(range(72))<=damage.keys()
for i,obj in sorted(old.items()):
    if i in roster['retire'] or i==113:continue
    key = 'SM_GZ%03d'%i
    row = placement[key]
    assert len(row['mats'])==1
    v,t = coordinates(obj),triangles(obj.data)
    if i in damage:
        actual,faces = damage[i]
        err = float(np.max(np.abs(v-actual)))
        assert err<.002 and np.array_equal(t,faces),(key,err)
        if i<19:assert obj['TwistDegrees']==135
        # Contiguous, independently modelled solids in the source topology.
        first = np.maximum.accumulate(t.max(axis=1))
        last = np.minimum.accumulate(t.min(axis=1)[::-1])[::-1]
        ends = np.r_[np.flatnonzero(first[:-1] < last[1:]),len(t)-1]
        blocks = np.stack([first[ends]+1,ends+1],axis=1)
        spans = np.diff(blocks,axis=0,prepend=[[0,0]]).astype('<u2')
        assert np.all(spans.sum(axis=0)==[len(v),len(t)])
        if i in (6,8):assert np.all(spans==[16,28])
        if i==17:assert len(spans)==24 and np.all(spans==[24,44])
        if i>=19:assert np.all(spans==[8,12]),(i,spans[:3])
        write_mesh(key,actual,faces,[(row['mats'][0],len(t))],damage=dict(
            id=i,kind=row['label'].split()[0],offset=put(spans),count=len(spans)))
    else:
        write_mesh(key,v,t,[(row['mats'][0],len(t))])
# Export one local mesh per source asset. Reuse transforms via InstancedMesh.
actors = {}
for row in roster['actors']:
    obj = scene.objects[row['name']]
    assert obj.data.name == row['mesh'] and obj.get('Pearl') and not obj.hide_render
    assert np.allclose(obj.location,row['xyz'],atol=.001)
    assert np.allclose(obj.scale,row['scale'],atol=.0001)
    assert abs((np.degrees(obj.rotation_euler.z)-row['yaw']+180)%360-180)<.001
    actors.setdefault(row['mesh'],[]).append([*row['xyz'],row['yaw'],*row['scale']])
for key,rows in sorted(actors.items()):
    obj = bpy.data.meshes[key]
    info = roster['meshes'][key]
    t=triangles(obj)
    assert len(t)==info['tri'],key
    ids=np.empty(len(t),'<i4')
    obj.loop_triangles.foreach_get('material_index',ids)
    counts=np.bincount(ids)
    assert len(counts)<=len(info['slots'])
    groups=[(info['slots'][i],int(n)) for i,n in enumerate(counts) if n]
    v=np.empty((len(obj.vertices),3),'<f4')
    obj.vertices.foreach_get('co',v.ravel())
    assert np.allclose(v.min(0),info['min'],atol=.002) and np.allclose(v.max(0),info['max'],atol=.002),key
    write_mesh(key,v,t[np.argsort(ids,kind='stable')],groups,rows)

for name,tile in read(site/'Terrain/Tiles.json').items():
    heights=np.fromfile(site/'Terrain'/(name+'.r16'),'<u2')
    assert len(heights)==np.prod(tile['size']) and report['terrain'][name]['error_cm']==0.
    data['terrain'].append(dict(name=name,offset=put(heights),**tile))

assert len(data['meshes'])==286 and len(actors)==156
header=json.dumps(data,ensure_ascii=False,separators=(',',':')).encode('utf8')
header+=b' '*(-len(header)%4)
payload=struct.pack('<I',len(header))+header+raw
packed=zlib.compress(payload,8)
out=Path(__file__).resolve().parents[1]/'gz-lab/pearl.bin'
assert zlib.decompress(packed)==payload
out.write_bytes(packed)
print('PEARL WEB',len(actors),len(damage),len(data['meshes']),len(raw),len(packed),out)
