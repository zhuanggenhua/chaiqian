"""Read-only check after export, independently of the Blender process."""
from pathlib import Path
import argparse
import json
import struct
import sys
import zlib
import numpy as np

parser=argparse.ArgumentParser()
parser.add_argument('project',type=Path,help='UE MechaMayhem project directory')
project=parser.parse_args().project.resolve()
sys.dont_write_bytecode=True
sys.path.insert(0,str(project/'Tools/Pearl'))
from manifest import read_scene

site=project/'SourceArt/Pearl'
source=read_scene(site)
web=Path(__file__).resolve().parents[1]/'gz-lab'
payload=zlib.decompress((web/'pearl.bin').read_bytes())
header=4+struct.unpack_from('<I',payload)[0]
meta=json.loads(payload[4:header])
assert meta['version']==1
assert sorted(source['retire'])==meta['retired']
meshes={r['name']:r for r in meta['meshes']}
assert len(meta['meshes'])==len(meshes)==286
assert json.loads((web/'waterfront.json').read_text('utf8'))['centre']==[-16,-57]
report=json.loads((site/'Readback.json').read_text('utf8'))
assert report['readback'] and report['map']=='/Game/Maps/Canton.Canton'

def positions(row):
    return np.frombuffer(payload,'<i4',3*row['n'],header+row['xyz']).reshape(3,-1).T

def faces(row):
    dtype='<u2' if row['n']<=65535 else '<u4'
    return np.frombuffer(payload,dtype,3*row['tri'],header+row['faces']).reshape(-1,3)

for row in meshes.values():
    idx=faces(row)
    assert idx.size and idx.max()<row['n'],row['name']
    assert sum(n for _,n in row['groups'])==len(idx)
    assert all(mat in meta['materials'] for mat,_ in row['groups'])

errors=[]
with (project/'Content/Fabrication/Plaza.bin').open('rb') as plaza:
    while block:=plaza.read(12):
        i,n,k=struct.unpack('<iii',block)
        row=meshes['SM_GZ%03d'%i]
        assert (n,k)==(row['n'],row['tri'])
        actual=np.frombuffer(plaza.read(n*12),'<f4').reshape(n,3)
        expected=np.frombuffer(plaza.read(k*12),'<i4').reshape(k,3)
        assert np.array_equal(faces(row),expected),i
        d=row['damage']
        spans=np.frombuffer(payload,'<u2',d['count']*2,header+d['offset']).reshape(-1,2)
        assert d['id']==i and np.array_equal(spans.sum(axis=0),[n,k])
        errors.append(np.abs(positions(row)-actual[:,[0,2,1]].astype('float64')*10).max())
assert len(errors)==82 and max(errors)<=.500001,errors

actors={}
for a in source['actors']:
    actors.setdefault(a['mesh'],[]).append([*a['xyz'],a['yaw'],*a['scale']])
assert sum(map(len,actors.values()))==report['actors']==621
assert len(actors)==report['meshes']==156
for key,instances in actors.items():
    info=source['meshes'][key]
    row=meshes[key]
    assert row['instances']==instances and row['tri']==info['tri'],key
    pos=positions(row)[:,[0,2,1]]*[.001,-.001,.001]
    for fn in ('min','max'):
        delta=np.abs(getattr(pos,fn)(axis=0)-info[fn]).max()
        assert delta<.002,key
tiles=json.loads((site/'Terrain/Tiles.json').read_text('utf8'))
assert len(tiles)==len(meta['terrain'])==4
for tile in meta['terrain']:
    name=tile['name']
    assert all(v==tile[k] for k,v in tiles[name].items())
    start=header+tile['offset']
    heights=(site/'Terrain'/(name+'.r16')).read_bytes()
    assert payload[start:start+len(heights)]==heights
    assert report['terrain'][name]['error_cm']==0.
print('PEARL EXPORT OK',len(meshes),'surfaces, 621 placements, 4 R16, 82 damage surfaces, max absolute component error',max(errors),'mm')
