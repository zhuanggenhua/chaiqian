"""Generate the shared Three/UE radar polygons from the exported mesh payload."""
from pathlib import Path
import json, struct, sys, zlib, math
import numpy as np
from shapely.geometry import Polygon, MultiPoint
from shapely.ops import unary_union

root = Path(__file__).resolve().parents[1] / 'gz-lab'
sys.path.insert(0, str(Path(sys.argv[1])/'Tools/Pearl'))
sys.dont_write_bytecode=True
from survey import LEFT, RIGHT, ERSHA, HAIXIN, CANAL
from manifest import read_scene

assets=read_scene(Path(sys.argv[1])/'SourceArt/Pearl')
districts={a['mesh']:a['district'] for a in assets['actors']}
site=json.loads((root/'waterfront.json').read_text('utf8'))
cx,cz=site['centre']
packed=zlib.decompress((root/'pearl.bin').read_bytes())
header=struct.unpack_from('<I',packed)[0]+4
meta=json.loads(packed[4:header])
atlas=[]
def add(color,points):
    p=[[round(float(x)+cx,2),round(float(z)+cz,2)] for x,z in points]
    if p[0]==p[-1]:p.pop()
    if len(p)<3:return
    assert len(p)<=96 and len(color)==9
    atlas.append(dict(color=color,points=p))

def from_blender(color,poly):
    add(color,[(x,-y) for x,y in poly])

def draw(geometry,color,epsilon=1):
    if geometry.is_empty:return
    if geometry.geom_type!='Polygon':
        for g in getattr(geometry,'geoms',[]):draw(g,color,epsilon)
    elif geometry.area>8:
        g=geometry.simplify(epsilon)
        while len(g.exterior.coords)>97:
            epsilon*=1.25;g=geometry.simplify(epsilon)
        add(color,g.exterior.coords)

def shape(m):
    v=np.frombuffer(packed,'<i4',3*m['n'],header+m['xyz']).reshape(3,-1)[[0,2]].T*.001
    tri=np.frombuffer(packed,'<u2' if m['n']<=65535 else '<u4',3*m['tri'],header+m['faces']).reshape(-1,3)
    return v,tri

def mesh(key):
    return next(m for m in meta['meshes'] if m['name']==key)

from_blender('#0a3b5bbc',RIGHT+LEFT[::-1])
for p in (ERSHA, HAIXIN):from_blender('#305848da',p)
from_blender('#0a3b5bbc',CANAL)
add('#23404bbe',site['deck'])
for m in meta['meshes']:
    d=districts.get(m['name'])
    if d not in ('Roads','HaixinBridge','Crossings','Finance','Culture','NewTown','Neighbourhoods','Haixinsha'):continue
    v,t=shape(m)
    for x,y,_,a,s,b,_ in m['instances']:
        c=math.cos(math.radians(a));h=math.sin(math.radians(a))
        pts=(v*[s,b])@np.array([[c,-h],[h,c]])+[x,-y]
        if d in ('Roads','Crossings','HaixinBridge'):
            if m['name'].endswith(('Arch','Pearls')):continue
            # Horizontal deck surfaces only, omitting lamp posts and vehicles.
            deck=pts[t[:m['groups'][0][1]]]
            shapes=[Polygon(tri) for tri in deck if abs(np.linalg.det(tri[1:]-tri[0]))>.1]
            draw(unary_union(shapes).buffer(.15).buffer(-.15),'#85c6ce79' if d=='Roads' else '#bfdddcad')
        else:
            draw(MultiPoint(pts).convex_hull,'#7eb2bb8f' if d in ('Culture','Finance') else '#5e818b90',1.5)

for i in (104,152,154):
    points,tris=shape(mesh('SM_GZ%03d'%i))
    for block in range(0,len(points),8):
        hull=MultiPoint(points[block:block+8]).convex_hull
        if 36<hull.area<12000:draw(hull,'#5e818b90')
for k in (24,34,44,54,57,60,63,66,69):
    points,_=shape(mesh('SM_GZ%03d'%k))
    draw(MultiPoint(points).convex_hull,'#86b9c0ad',.3)
# Perimeter of the exact 24 column feet at the 135-degree tower's base.
points,_=shape(mesh('SM_GZ017'))
feet=points.reshape(24,24,2)[:,:12].mean(axis=1)
add('#90c9d5e8',feet)
add('#315b6cef',feet*.88)
add('#a2d9dddf',feet*.23)
for x,z,w,d in [(-109.85,-35.152,16,11),(-118.09375,38.99675,26,21)]:
    add('#7191a1c9',[(x+a*w/2,z+b*d/2) for a,b in [(-1,-1),(1,-1),(1,1),(-1,1)]])
(root/'pearl-map.json').write_text(json.dumps(atlas,separators=(',',':'))+'\n','utf8')
print(len(atlas),'polygons',sum(len(p['points']) for p in atlas),'vertices')
