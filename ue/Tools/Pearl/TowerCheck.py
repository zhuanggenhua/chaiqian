"""空白 Blender 读回 FBX，逐顶点与厘米制破坏面配对。反推柱脚、扭角、环节点和接缝。"""
from pathlib import Path
from hashlib import sha256
import struct,sys,json,math
import bpy
import numpy as np

root=Path(__file__).resolve().parents[2]
folder=Path(sys.argv[sys.argv.index('--')+1])
spec=json.loads((folder/'Tower135.json').read_text('utf8'))
for key,digest in spec['files'].items():assert sha256((folder/key).read_bytes()).hexdigest()==digest
original=Path(sys.argv[sys.argv.index('--base')+1]) if '--base' in sys.argv else root/'Content/Fabrication/Plaza.bin'
assert sha256(original.read_bytes()).hexdigest()==spec['base_sha256']
assert bpy.ops.import_scene.fbx(filepath=str(folder/'Tower135.fbx'),use_anim=False)=={'FINISHED'}
objects={o.name:o for o in bpy.context.scene.objects if o.name.startswith('SM_T135_')}
assert set(objects)==set(spec['meshes'])

def read(path):
    parts={}
    with path.open('rb') as f:
        while head:=f.read(12):
            i,n,t=struct.unpack('<iii',head)
            assert i not in parts
            vs=np.frombuffer(f.read(n*12),'<f4').reshape(n,3)*[.01,-.01,.01]
            tris=np.frombuffer(f.read(t*12),'<i4').reshape(t,3)
            assert tris.min()>=0 and tris.max()<n
            parts[i]=(vs,tris)
    return parts

prior=read(original)
after=read(folder/'Plaza.bin')
assert set(after)==set(prior) and len(after)==82
for i,(xyz,tri) in after.items():
    assert xyz.shape==prior[i][0].shape and tri.shape==prior[i][1].shape
    if i<19 and i not in (0,1,3,11):continue
    assert np.array_equal(xyz,prior[i][0]) and np.array_equal(tri,prior[i][1]),i

errors={}
for i,r in enumerate(spec['parts']):
    key=r['mesh']
    o=objects[key]
    m=o.data
    m.calc_loop_triangles()
    row=spec['meshes'][key]
    assert len(m.loop_triangles)==row['tri']==len(after[i][1]),key
    assert [mat.name for mat in m.materials]==row['slots'],key
    assert o.location.length<.00001
    vs=np.asarray([list(o.matrix_world@v.co) for v in m.vertices])
    error=np.linalg.norm(vs+r['xyz']-after[i][0],axis=1).max()
    assert error<.0002,(key,error)
    errors[key]=float(error)

def disks(parts,i,n=8):
    return parts[i][0].reshape(-1,2,n,3).mean(axis=2)
def direction(parts):
    shaft=disks(parts,17,12)
    x,y,z=shaft[0,0]
    a=np.arctan2(y,x)
    c,s=math.cos(a),math.sin(a)
    unit=shaft[:,:,:2]@np.array([[c,-s],[s,c]])/[[40,30],[27,20]]
    assert np.max(abs(np.linalg.norm(unit,axis=2)-1.))<1.e-5
    theta=np.arctan2(unit[:,:,1],unit[:,:,0])
    turns=np.degrees(theta[:,1]-theta[:,0])%360
    return turns,shaft

turn0,old=direction(prior)
turn1,shaft=direction(after)
assert np.max(abs(turn0-math.degrees(2.42)))<.0001
assert np.max(abs(turn1-135))<.0001
foot=np.max(np.linalg.norm(shaft[:,0]-old[:,0],axis=1))
assert foot<.0001 and len(shaft)==24
joints={}
def test(k,got,expected):
    err=float(np.linalg.norm(got-expected,axis=-1).max())
    assert err<.0002,(k,err)
    joints[k]=err

t=np.arange(46)[:,None,None]/45
nodes=(1-t)*shaft[:,0]+t*shaft[:,1]
rings=disks(after,8).reshape(46,24,2,3)
test('ring_start',rings[:,:,0],nodes)
test('ring_end',rings[:,:,1],np.roll(nodes,-1,axis=1))
diagonal=disks(after,6).reshape(45,24,2,3)
test('diagonal_start',diagonal[:,:,0],nodes[:-1]*[.98,.98,1])
test('diagonal_end',diagonal[:,:,1],np.roll(nodes[1:],-1,axis=1)*[.98,.98,1])
unit=nodes[1:]-nodes[:-1]
unit/=np.linalg.norm(unit,axis=2,keepdims=True)
tangent=rings[:-1,:,1]-rings[:-1,:,0]
for name,i,n,delta1,delta2 in [
    ('seam_white',15,12,-.13*unit,.24*unit),
    ('seam_dark',16,12,.41*unit,.48*unit),
    ('welds',18,10,.08*tangent,.18*tangent),
    ('brackets',2,8,.45*unit,.14*(diagonal[:,:,1]-nodes[:-1]))]:
    pair=disks(after,i,n).reshape(45,24,2,3)
    test(name+'_start',pair[:,:,0],nodes[:-1]+delta1)
    test(name+'_end',pair[:,:,1],nodes[:-1]+delta2)
for i in (4,5):
    layers=[j for j in range(1,46) if (j in (10,33,36,44))==(i==4)]
    test('cove_'+str(i),disks(after,i).reshape(-1,24,2,3),rings[layers]*[1.018,1.018,1])
top=float(after[1][0][:,2].max())
assert abs(top-600)<.0001
result=dict(sha256=spec['files']['Plaza.bin'],fbx_sha256=spec['files']['Tower135.fbx'],
            tower_parts=len(objects),unchanged_others=len(after)-19,
            triangles=sum(len(after[i][1]) for i in range(19)),max_render_damage_error_m=max(errors.values()),
            original_turn_deg=float(turn0.mean()),turn_deg=float(turn1.mean()),turn_max_error_deg=float(np.max(abs(turn1-135))),
            columns=len(shaft),footing_error_m=float(foot),rings=len(rings),nodes=46*24,diagonals=45*24,
            top_m=top,joint_errors_m=joints)
(folder/'Checks.json').write_text(json.dumps(result,indent=2),'utf8')
print('TOWER VERIFIED',result)
