"""Build or verify individual solid building shells in UE centimetres."""
from collections import Counter
import argparse
import json
from math import cos,sin,radians
from pathlib import Path
import struct
import zlib
import numpy as np

root=Path(__file__).resolve().parents[1]/'gz-lab'
source=zlib.decompress((root/'pearl.bin').read_bytes())
offset=4+struct.unpack_from('<I',source)[0]
data=json.loads(source[4:offset])
out=root/'pearl-roofs.json'
parser=argparse.ArgumentParser()
parser.add_argument('--verify',action='store_true')
options=parser.parse_args()
# East and west residence, office and skyline solids. The remaining slots
# contain lamps, roofs, shop fronts or other details without a closed volume.
legacy={'SM_GZ104','SM_GZ106','SM_GZ152','SM_GZ154','SM_GZ156'}
result=[]
for row in data['meshes']:
    name=row['name']
    if name not in legacy and not name.startswith('SM_PR_Quarter'):continue
    n=row['n']
    vertices=np.frombuffer(source,'<i4',3*n,offset+row['xyz']).reshape(3,-1).T*.001
    faces=np.frombuffer(source,'<u2' if n<=65535 else '<u4',3*row['tri'],offset+row['faces']).reshape(-1,3)
    if name in legacy:
        assert n%8==0 and row['tri']==n//8*12
        count=n//8
    else:
        # districts.py builds a single closed house first, before any trim.
        assert row['groups'][0][0] in ('P_Home','P_Home2','P_Home3','P_Office2')
        assert row['groups'][0][1]==12
        count=1
    for number,(x,y,z,a,sx,sy,sz) in enumerate(row.get('instances',[]) or [[0,0,0,0,1,1,1]]):
        c,s=cos(radians(a)),sin(radians(a))
        for index in range(count):
            # Test topology before assigning collision. Never bridge disjoint
            # components, and never infer a volume from the combined bounds.
            tri=faces[index*12:index*12+12]-8*index
            assert set(tri.ravel())==set(range(8)),(name,index)
            edges=Counter(tuple(sorted((u,v))) for f in tri for u,v in zip(f,np.roll(f,-1)))
            assert len(edges)==18 and set(edges.values())=={2},(name,index)
            verts=vertices[index*8:index*8+8]
            plan=verts[:,[0,2]]*[sx,sy]@np.array([[c,-s],[s,c]])+[x,-y]
            if np.linalg.norm(plan.mean(axis=0))>640:continue
            points=np.column_stack((plan,verts[:,1]*sz+z))
            bottom,top=np.unique(points[:,2])
            assert bottom<=.01 and top>5 and top-bottom>8,(name,index,bottom,top)
            assert len(np.unique(np.round(plan,4),axis=0))==4
            # All vertices must lie on or to one side of every face plane.
            for v0,v1,v2 in points[tri]:
                normal=np.cross(v1-v0,v2-v0)
                dist=(points-v0)@normal/np.linalg.norm(normal)
                assert dist.min()>-.002 or dist.max()<.002,(name,index)
            result.append(dict(id=f'{name}/{number}/{index}',hull=np.round(points*100,2).tolist()))

assert len({part['id'] for part in result})==len(result)
assert len([part for part in result if part['id'].startswith('SM_GZ154/')])==9
payload=json.dumps(result,separators=(',',':'))+'\n'
if options.verify:
    assert out.read_text('utf8')==payload,'Regenerate pearl-roofs.json'
else:
    out.write_bytes(payload.encode())
print(len(result),'building hulls,',len(payload),'bytes',Counter(row['id'].split('/')[0] for row in result))
