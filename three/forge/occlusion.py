"""Bake local occlusion and edge wear into the second UV stream.
No unique lightmap unwrap needed. Each loop is sampled in a posed assembly.
"""
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from math import sin,cos,sqrt

def bake(objects):
 points=[]; faces=[]
 for obj in objects:
  m=obj.matrix_world
  base=len(points)
  points.extend(m @ v.co for v in obj.data.vertices)
  faces.extend([base+i for i in p.vertices] for p in obj.data.polygons)
 bvh=BVHTree.FromPolygons(points,faces)
 count=14
 orbit=[]
 for i in range(count):
  t=2.39996323*i;z=(i+.5)/count
  orbit.append((cos(t)*sqrt(z),sin(t)*sqrt(z),sqrt(1-z)))
 for obj in objects:
  mesh=obj.data;world=obj.matrix_world
  basis=world.to_3x3()
  values=[0.]*(len(mesh.loops)*2)
  coords=[world @ v.co for v in mesh.vertices]
  for face in mesh.polygons:
   norm=basis @ face.normal
   tangent=norm.orthogonal().normalized()
   bit=norm.cross(tangent)
   rays=[tangent*a+bit*b+norm*z for a,b,z in orbit]
   center=world @ face.center
   width=2*face.area/max(.001,sum((coords[a]-coords[b]).length for a,b in face.edge_keys))
   # Narrow exposed bands on castings receive the most handling wear.
   lip=min(1,max(0,(.111-width)/.076))
   for li in face.loop_indices:
    pt=coords[mesh.loops[li].vertex_index].lerp(center,.155)
    start=pt+norm*.015
    s=0.
    for d in rays:
     dist=bvh.ray_cast(start,d,1.54)[3]
     if dist is not None:s+=1-dist/1.54
    value=max(.23,1.-s*.98/count)
    values[li*2]=round(value*100)/100
    values[li*2+1]=1.-round(lip*value*28)/28
  layer=mesh.uv_layers.new(name="Occlusion_Wear",do_init=False)
  layer.data.foreach_set('uv',values)
  mesh.uv_layers.active_index=0
  mesh.update()
 print('Stored occlusion and wear for',len(points),'positions',flush=True)
