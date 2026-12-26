"""Preserve untouched facade groups when a single Canton building fails."""
import argparse
import json
import struct
import zlib
from pathlib import Path
import numpy as np

project=Path(__file__).resolve().parents[2]
parser=argparse.ArgumentParser()
parser.add_argument('--verify',action='store_true')
parser.add_argument('--map',type=Path,default=project.parent/'three/gz-lab/pearl-roofs.json')
args=parser.parse_args()
hulls=json.loads(args.map.read_text('utf-8'))
src=zlib.decompress(args.map.with_name('pearl.bin').read_bytes())
offset=4+struct.unpack_from('<I',src)[0]
meshes={r['name']:r for r in json.loads(src[4:offset])['meshes']}
walls={104,106,152,154,156}
details={107,108,146,155,157,158}
bodies={h['id']:np.array(h['hull']) for h in hulls if 'SM_GZ' in h['id']}
def host(p):
    # Keep trim with its own building, including caps which overhang the roof.
    # Resolve overlapping footprints in the original local frame.
    candidates=[]
    for name,b in bodies.items():
        if p[2]<b[0,2]-10 or p[2]>b[4,2]+750:continue
        a,bx,by=b[0],b[1]-b[0],b[3]-b[0]
        local=[(p-a)@axis/(axis@axis) for axis in [bx,by]]
        over=[(abs(t-.5)-.5)*np.linalg.norm(axis) for t,axis in zip(local,[bx,by])]
        if max(over)>105:continue
        candidates.append((max(0,*over)*3+np.hypot(*[t-.5 for t in local])*300+max(0,p[2]-b[4,2])*.06,name))
    return min(candidates)[1] if candidates else None
lookup={h['id']:i for i,h in enumerate(hulls)}
out=bytearray(struct.pack('<3i',1,len(hulls),len(walls)+len(details)))
count=0
attached={}
for tag in sorted(walls|details):
    r=meshes['SM_GZ%03d'%tag]
    v=np.frombuffer(src,'<i4',3*r['n'],offset+r['xyz']).reshape(3,-1).T[:,[0,2,1]].reshape(-1,8,3)*.1
    assert np.max(abs(v[:,:4,:2]-v[:,4:,:2]))<.2
    assert np.max(abs(v[:,0]+v[:,2]-v[:,1]-v[:,3]))<.2
    assert np.all(v[:,4,2]>v[:,0,2]) and r['tri']==12*len(v)
    out.extend(struct.pack('<iii',tag,int(tag in walls),len(v)))
    for j,box in enumerate(v):
        if tag in walls:
            key=f"{r['name']}/0/{j}"
            if key in bodies:
                assert np.allclose(box,bodies[key],atol=.02)
                count+=1
        else:
            key=host(box.mean(axis=0))
            if key:attached[key]=attached.get(key,0)+1
        out.extend(struct.pack('<i',lookup.get(key,-1)))
        out.extend(box.astype('<f4').tobytes())
assert count==len(bodies)
assert all(attached.get('SM_GZ156/0/'+str(k),0)>0 for k in (6,14,15))
asset=project/'Content/Fabrication/BlockFaces.bin'
if args.verify:
    assert asset.read_bytes()==out, 'Rebuild with Tools/Pearl/BlockFaces.py'
else:
    asset.write_bytes(out)
print(count,'grouped buildings,',sum(attached.values()),'attached facade elements,',len(out),'bytes')
