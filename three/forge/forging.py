"""Solid sections and workshop finishes for the breakable ZH frame.
Author in shoulder-space x, up, aft. One unit on the drawings is 2.8 m.
The Blender shop faces -Y. The exported mesh stays joint-local.
"""
import math
from math import pi,cos,sin
import bpy,bmesh
from mathutils import Vector as V,Matrix as M,Euler,Quaternion

U=2.8
P=M(((1,0,0),(0,0,-1),(0,1,0)))
STAND=M.Rotation(pi,3,'Z')
ZERO=(0.,0.,0.)
X=(1.,0.,0.)
Y=(0.,1.,0.)
Z=(0.,0.,1.)
sides=(-1,1)
# Each name is also a colour channel in the deployed livery.
swatches={
 'Porcelain':('CFD1C9',.39,0), 'Clay':('989F9D',.51,0),
 'Storm':('5C6A70',.49,0), 'Deep':('35424A',.46,0),
 'Coal':('222C32',.6,0), 'Gasket':('181D22',.7,0),
 'Chrome':('BAC7CE',.28,1), 'Titanium':('89969E',.4,1),
 'Bronze':('B38A61',.34,1), 'Cinder':('CB481F',.42,0),
 'Signal':('F4AC38',.38,0), 'Chalk':('ECEADB',.47,0),
 'Lamp':('52F5FA',.22,0), 'Pilot':('FF872E',.22,0),
 'Glass':('11343D',.15,1)
}
A,B,G,D,K,R,S,T,C,F,W,N,L,H,Q=swatches
mats={}
def lin(c):
 c=int(c,16)/255
 return c/12.92 if c<=.04045 else ((c+.055)/1.055)**2.4

def material(tag):
 if tag not in mats:
  rgb,rough,metal=swatches[tag]
  mat=bpy.data.materials.new('ZH_'+tag)
  mat.use_nodes=True
  color=tuple(lin(rgb[i:i+2]) for i in range(0,6,2))+(1.,)
  mat.diffuse_color=color
  n=next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
  n.inputs['Base Color'].default_value=color
  n.inputs['Roughness'].default_value=rough
  n.inputs['Metallic'].default_value=metal
  if tag in (L,H):
   n.inputs['Emission Color'].default_value=color
   n.inputs['Emission Strength'].default_value=3
  mats[tag]=mat
 return mats[tag]

def rot(r):
 return r if isinstance(r,M) else Euler(r,'XYZ').to_matrix()
def point(x,y,z): return V((x,y,z))
def frame(pos,angles=ZERO):
 f=rot(angles).to_4x4(); f.translation=V(pos)
 return f
def transform(f):
 # Convert the rigid joint from the drawing to the right-handed Blender frame.
 m=(STAND @ P @ f.to_3x3() @ P.transposed()).to_4x4()
 m.translation=U*(STAND @ P @ f.translation)
 return m

class Part:
 def __init__(self,name,pose,detail=True):
  self.name,self.pose,self.d=name,pose,detail
  self.v=[];self.f=[];self.tags=[];self.owners=[];self.ids={}
  self.index=0
  self.local=M.Identity(4)
 def work(self,pos,angle=ZERO):
  return Workspace(self,pos,angle)
 def solid(self,tag,rings,label=''):
  self.index+=1
  n=len(rings[0]);start=len(self.v)
  for row in rings:
   assert len(row)==n
   for p in row:self.v.append(tuple(U*(P@(self.local@V(p)))))
  faces=[tuple(range(start,start+n))[::-1]]
  for j in range(len(rings)-1):
   a=start+n*j
   for i in range(n):
    b=(i+1)%n
    faces.append((a+i,a+b,a+n+b,a+n+i))
  last=start+n*(len(rings)-1)
  faces.append(tuple(range(last,last+n)))
  self.f.extend(faces);self.tags.extend([tag]*len(faces))
  self.owners.extend([self.index]*len(faces))
  self.ids[self.index]=[tag,label,tuple(round(x,3) for x in (sum((V(p) for p in rings[0]),V())/n))]
 def prism(self,tag,pos,outline,depth,angles=ZERO,bevel=.025,taper=1.,offset=(0,0),label=''):
  # Planar face profile, double edge break and an optional swept rear face.
  f=frame(pos,angles)
  center=sum((V(v) for v in outline),V((0.,0.)))/len(outline)
  b=min(bevel,depth*.28)
  seq=[(-depth*.5,1,0),(depth*.5,taper,1)]
  if b>.0001:seq=[(-depth*.5,1,0),(-depth*.5+b,1,0),(depth*.5-b,taper,1),(depth*.5,taper,1)]
  rings=[]
  for k,(z,sz,back) in enumerate(seq):
   ring=[]
   for i,p in enumerate(outline):
    u=V(p)
    if b>.0001 and k in (0,3):
     u+=((V(outline[i-1])-u).normalized()+(V(outline[(i+1)%len(outline)])-u).normalized())*b*.73
    q=center+(u-center)*sz+V(offset)*back
    ring.append(f@V((q.x,q.y,z)))
   rings.append(ring)
  self.solid(tag,rings,label)
 def box(self,tag,pos,size,angles=ZERO,cut=.13,b=.017,taper=1.,offset=(0,0)):
  w,h,d=size;a=w*.5;v=h*.5;m=min(w,h)*cut
  path=[(-a,-v),(a,-v),(a,v),(-a,v)] if cut==0 else [
   (-a+m,-v),(a-m,-v),(a,-v+m),(a,v-m),(a-m,v),(-a+m,v),(-a,v-m),(-a,-v+m)]
  self.prism(tag,pos,path,d,angles,min(b,min(w,h)*.052),taper,offset)
 def hull(self,tag,rows,angle=ZERO,pos=ZERO):
  # stations run vertically, with independently swept leading and aft edges
  f=frame(pos,angle); rings=[]
  for y,x,z,w,d,corner,*o in rows:
   a=w*.5;v=d*.5;m=min(w,d)*corner
   left=o[0] if o else 0
   flare=o[1] if len(o)>1 else 0
   path=[(-a+m,-v),(a-m,-v),(a,-v+m),(a+flare,v-m),(a+flare-m,v),(-a-flare+m,v),(-a-flare,v-m),(-a,-v+m)]
   rings.append([f@V((x+u,y+left*u/a,z+r)) for u,r in path])
  self.solid(tag,rings)
 def lathe(self,tag,pos,stations,axis=Z,n=12,phase=0):
  m=V(Z).rotation_difference(V(axis).normalized()).to_matrix()
  self.solid(tag,[[V(pos)+m@V((r*cos(a*2*pi/n+phase),r*sin(a*2*pi/n+phase),z)) for a in range(n)] for z,r in stations])
 def rod(self,tag,a,b,r,n=10,tip=None,lip=0.):
  a=V(a);d=V(b)-a;t=tip or r
  l=d.length;bevel=min(lip,l*.28,min(t,r)*.31)
  s=[(0,r),(l,t)] if not bevel else [(0,r-bevel),(bevel,r),(l-bevel,t),(l,t-bevel)]
  self.lathe(tag,a,s,d,n,pi/n)
 def pin(self,tag,pos,axis,r,d,n=12,b=.012):
  k=V(axis).normalized()*(d/2)
  self.rod(tag,V(pos)-k,V(pos)+k,r,n,lip=b)
 def hose(self,tag,r,pts,n=7,steps=4):
  # Cubic hoses follow their actual sockets. Transport the section to avoid twists.
  p=[V(pt) for pt in pts]
  path=[]
  for j in range(len(p)-1):
   a,b,c,d=p[max(0,j-1)],p[j],p[j+1],p[min(j+2,len(p)-1)]
   for i in range(steps):
    u=i/steps
    path.append((b*2+(c-a)*u+(a*2-b*5+c*4-d)*u*u+(-a+b*3-c*3+d)*(u**3))*.5)
  path.append(p[-1]);rings=[]
  for i,pt in enumerate(path):
   normal=(path[min(i+1,len(path)-1)]-path[max(0,i-1)]).normalized()
   if i==0:side=normal.orthogonal().normalized()
   else:side=(side-normal*side.dot(normal)).normalized()
   top=normal.cross(side)
   rings.append([pt+r*(cos(2*pi*j/n)*side+sin(2*pi*j/n)*top) for j in range(n)])
  self.solid(tag,rings)
 def bolt(self,pos,axis=Z,r=.034,depth=.041,tag=T):
  self.pin(tag,pos,axis,r,depth,6,0)
 def vent(self,pos,w,h,rows=5,angle=ZERO,glow=None):
  # Positive local Z faces the viewer.
  with self.work(pos,angle):
   self.box(R,ZERO,(w,h,.083),cut=.088,b=.009)
   for j in range(rows):
    self.box(glow if glow and j==0 else G,(0,h*((j+.52)/rows-.5),.047),(w*.875,h*.42/rows,.073),(.35,0,0),cut=0,b=0)
 def build(self,coll):
  mesh=bpy.data.meshes.new('SM_'+self.name)
  mesh.from_pydata(self.v,[],self.f)
  tags=list(dict.fromkeys(self.tags))
  for t in tags:mesh.materials.append(material(t))
  ids={tag:i for i,tag in enumerate(tags)}
  mesh.polygons.foreach_set('material_index',[ids[t] for t in self.tags])
  # Keep island indices in the workshop for selecting individual castings.
  groups=mesh.attributes.new('section','INT','FACE')
  groups.data.foreach_set('value',self.owners)
  mesh.update()
  bm=bmesh.new();bm.from_mesh(mesh)
  bmesh.ops.recalc_face_normals(bm,faces=list(bm.faces))
  bmesh.ops.triangulate(bm,faces=[f for f in bm.faces if len(f.verts)>4])
  bm.normal_update()
  uv=bm.loops.layers.uv.new('UV_Finish')
  for f in bm.faces:
   # Project per face in real metres. The same 4.8 m tiling maps are
   # intentionally stacked across castings instead of unique lightmap UVs.
   idx=max(range(3),key=lambda i:abs(f.normal[i]))
   basis=((1,2),(0,2),(0,1))[idx]
   for l in f.loops:
    p=l.vert.co
    l[uv].uv=(p[basis[0]]/4.8,p[basis[1]]/4.8)
  bm.to_mesh(mesh);bm.free();mesh.update()
  obj=bpy.data.objects.new(self.name,mesh);coll.objects.link(obj)
  obj['joint']=self.name;obj['meters']=U
  obj.matrix_world=transform(self.pose)
  return obj

class Workspace:
 def __init__(self,part,pos,r):self.p=part;self.f=frame(pos,r)
 def __enter__(self):
  self.old=self.p.local;self.p.local=self.old@self.f
  return self.p
 def __exit__(self,*args):self.p.local=self.old
