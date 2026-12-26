"""Bake the 43 untouched plinths of SM_PR_Legacy153, preserving every FBX face."""
import argparse
from pathlib import Path
import struct
import numpy as np
from Clearance import meshes,triangles,scene

root=Path(__file__).resolve().parents[2]
target=root/'Content/Fabrication/ApronKeep.bin'
key='SM_PR_Legacy153'
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--verify',action='store_true')
args=parser.parse_args()

# Import.py reflects Blender Y when placing this actor. Mirroring also
# converts FBX winding to UE's outward Cross(C-A,B-A).
row,=[r for r in scene['actors'] if r['mesh']==key]
assert row['yaw']==0 and row['scale']==[1,1,1]
assert scene['meshes'][key]['slots']==['Old153'] and scene['materials']['Old153']==dict(legacy=153)
verts,indices=next(pair for name,pair in meshes('Pearl') if name==key)
xyz=(verts+row['xyz'])*[100.,-100.,100.]
faces=triangles(key,verts,indices)
assert xyz.shape==(360,3) and faces.shape==(540,3)
owners=faces//8
assert (owners==owners[:,:1]).all() and (np.bincount(owners[:,0])==12).all()
world=xyz[faces]
boxes=xyz.reshape(-1,8,3)
centres=boxes.mean(axis=1)
a,b,c=world.transpose(1,0,2)
out=np.einsum('ij,ij->i',np.cross(c-a,b-a),a-centres[owners[:,0]])
assert (out>0).all(),np.flatnonzero(out<=0)
services=[]
for x,y,w,d in [(-10985.,-3515.2,2000.,1400.),(-11808.9,3899.7,3000.,2400.)]:
    lo=np.array([x-w*.5,y-d*.5,-549.5])
    hi=np.array([x+w*.5,y+d*.5,-344.5])
    hit,=np.flatnonzero((np.abs(boxes.min(axis=1)-lo)<.1).all(1)&(np.abs(boxes.max(axis=1)-hi)<.1).all(1))
    services.append(hit)
    print('SERVICE PLINTH',hit,boxes[hit].min(0),boxes[hit].max(0))
keep=~np.isin(owners[:,0],services)
kept=world[keep].astype('<f4')
assert len(kept)==516
if not args.verify:
    target.write_bytes(struct.pack('<i',len(kept))+kept.tobytes())
payload=target.read_bytes()
count,=struct.unpack_from('<i',payload)
actual=np.frombuffer(payload,dtype='<f4',offset=4).reshape(count,3,3)
assert np.array_equal(actual,kept)
assert abs(actual-world[keep]).max()<.01
print('APRON VERIFIED',count,'triangles',len(payload),'bytes. Max cm error',abs(actual-world[keep]).max())
