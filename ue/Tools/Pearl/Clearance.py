"""独立 Python 对 FBX 和 R16 的占位回读。只加载 Blender 随附的纯 Python FBX 解析器。"""
from pathlib import Path
import json,sys,types,os,re,math
import numpy as np
from survey import QUADS,TILES,PITCH

root=Path(__file__).resolve().parents[2]
base=root/'SourceArt'
from manifest import read_scene
scene=read_scene(base/'Pearl')
old=json.loads((base/'Canton/Placement.json').read_text('utf8'))
p=types.ModuleType('io_scene_fbx')
p.__path__=[os.environ.get('PEARL_FBX_READER','C:/Program Files/Blender Foundation/Blender 5.2/5.2/scripts/addons_core/io_scene_fbx')]
sys.modules[p.__name__]=p
from io_scene_fbx import parse_fbx

def meshes(name):
    raw,ver=parse_fbx.parse(base/('Canton' if name=='Canton' else 'Pearl')/(name+'.fbx'))
    assert ver==7400
    for item in next(m for m in raw.elems if m.id==b'Objects').elems:
        if item.id!=b'Geometry':continue
        key=item.props[1].split(b'\0')[0].decode().split('.')[0]
        vertices=np.asarray(next(m for m in item.elems if m.id==b'Vertices').props[0]).reshape(-1,3)
        indices=np.asarray(next(m for m in item.elems if m.id==b'PolygonVertexIndex').props[0])
        yield key,(vertices,indices)

def triangles(key,vertices,idx):
    end=np.where(idx<0)[0]
    n=np.diff(np.r_[-1,end])
    if np.all(n==3):return np.where(idx<0,~idx,idx).reshape(-1,3)
    tris=[]
    for e,size in zip(end,n):
        first=e-size+1
        face=idx[first:e].tolist()+[~idx[e]]
        tris.extend((face[0],face[j-1],face[j]) for j in range(2,len(face)))
    return np.asarray(tris)

def overlap(tris,low,high):
    # 三角形和轴对齐建筑包围盒的分离轴测试。
    center=(low+high)*.5
    half=(high-low)*.5
    hits=np.all(tris.max(axis=1)>low,axis=1)&np.all(tris.min(axis=1)<high,axis=1)
    t=tris[hits]-center
    if not len(t):return []
    edges=np.roll(t,1,axis=1)-t
    axes=[np.cross(edges[:,0],edges[:,1])]
    axes.extend(np.cross(e,axis) for e in edges.transpose(1,0,2) for axis in np.eye(3))
    keep=np.ones(len(t),bool)
    for axis in axes:
        a=(t*axis[:,None,:]).sum(2)
        radius=(np.abs(axis)*half).sum(1)
        keep &= (a.min(1)<=radius)&(a.max(1)>=-radius)
    return t[keep]+center

def inspect():
    code=(root/'Source/MechaMayhem/ServiceBuildings.cpp').read_text('utf8')
    footprints={}
    for u,v,levels,w,d in re.findall(r'Add\((\d+),(\d+),(\d+),(\d+),(\d+)\);',code):
        x=(int(u)-632)*.54925;y=-(int(v)-710)*.54925
        a,b=(int(w)*.5,int(d)*.5)
        top=2.05 if levels=='1' else 3.755
        footprints['Service'+u]=(np.array([x-a,y-b,-3.443]),np.array([x+a,y+b,top]))
    assert len(footprints)==2
    for name in ('CTF','IFC','CBD00','Opera0','Opera1','GuangdongMuseum','GuangzhouLibrary'):
        key='SM_PR_'+name
        r=next(r for r in scene['actors'] if r['mesh']==key)
        assert r['yaw']==0 and r['scale']==[1,1,1]
        lo=np.asarray(scene['meshes'][key]['min'])+r['xyz']
        hi=np.asarray(scene['meshes'][key]['max'])+r['xyz']
        # 裙楼另作网格。对主体上部的轴对齐包围盒检查其他网格穿入。
        lo[2]=36 if name=='CTF' else 26 if name=='IFC' else 4
        footprints[key]=(lo,hi)
    # 异形剧院外壳的包围盒角部为空，用网格三角法线查找更紧的分离平面。
    shells={}
    for key,(xyz,inds) in meshes('Pearl'):
        if not key.startswith('SM_PR_Opera'):continue
        xyz=xyz+next(v for v in scene['actors'] if v['mesh']==key)['xyz']
        tri=xyz[triangles(key,xyz,inds)]
        normals=np.cross(tri[:,1]-tri[:,0],tri[:,2]-tri[:,0])
        normals/=np.linalg.norm(normals,axis=1,keepdims=True)
        shells[key]=(normals,(xyz@normals.T).min(0),(xyz@normals.T).max(0))
    issues={k:{} for k in footprints}
    issues['ActiveGround']={}
    tiles={}
    for folder in ['Canton',*scene['packages']]:
        for key,(vertices,indices) in meshes(folder):
            if folder=='Pearl' and key in scene['replace']:continue
            if folder=='Canton':
                if int(key[-3:]) in scene['retire']:continue
                rows=[dict(xyz=old[key]['xyz'],scale=[1]*3,yaw=0)]
            else:rows=[row for row in scene['actors'] if row['mesh']==key]
            for r in rows:
                a=math.radians(r['yaw'])
                rotation=np.array([[math.cos(a),math.sin(a),0],[-math.sin(a),math.cos(a),0],[0,0,1]])
                xyz=(vertices*r['scale'])@rotation+r['xyz']
                lo,hi=xyz.min(0),xyz.max(0)
                if key=='SM_GZ113':
                    tiles=xyz
                    continue
                if hi[0]<-395 or lo[0]>310 or hi[1]<-192 or lo[1]>1331:continue
                candidates=footprints.copy()
                if folder!='Canton' and 'Legacy' not in key:
                    candidates['ActiveGround']=(np.array([-96,-192,-194]),np.array([96,64,800]))
                for tag,(low,high) in candidates.items():
                    if key==tag or np.any(hi<=low) or np.any(lo>=high):continue
                    tris=xyz[triangles(key,vertices,indices)]
                    hits=overlap(tris,low,high)
                    if len(hits) and tag in shells:
                        normal,depth_min,depth_max=shells[tag]
                        z=hits@normal.T
                        clear=np.any((z.max(1)<depth_min)|(z.min(1)>depth_max),axis=1)
                        print('Shell separating planes',tag,key,len(hits),int(sum(clear)))
                        hits=hits[~clear]
                    if len(hits):
                        issues[tag][key]=dict(count=len(hits),lo=hits.min((0,1)).round(3).tolist(),hi=hits.max((0,1)).round(3).tolist())
    print('Interior intersections',json.dumps(issues))
    # 两侧边的高程按网格顶点逐个验算，中央铺装的折点也须反查到高度场。
    zerr={}
    for name,(x,y,nx,ny) in TILES.items():
        h=(np.fromfile(base/'Pearl/Terrain'/(name+'.r16'),dtype='<u2').astype(float)-32768)/512
        h=h.reshape(ny*QUADS+1,nx*QUADS+1)
        hor=name in ['North','South']
        u,v=(0,1) if hor else (1,0)
        edge={'North':132,'South':-380,'West':-256,'East':256}[name]
        sl=tiles[abs(tiles[:,v]-edge)<.001]
        sl=sl[np.argsort(sl[:,u])]
        assert len(sl)>=2
        points=np.arange((nx if hor else ny)*QUADS+1)*PITCH+(x if hor else y)
        elev={'North':h[-1,:],'South':h[0,:],'West':h[::-1,-1],'East':h[::-1,0]}[name]
        samples=np.unique(np.r_[sl[:,u],points[(points>=sl[:,u].min())&(points<=sl[:,u].max())]])
        difference=np.interp(samples,points,elev)-np.interp(samples,sl[:,u],sl[:,2])
        zerr[name]=dict(max_m=round(float(max(abs(difference))),5),at_m=round(float(samples[abs(difference).argmax()]),5))
        if name=='South':
            # Plaza.cpp 将南缘按实际 Landscape 顶点分段，避免斜坡折点在两格之间悬空。
            x=np.arange(-QUADS,QUADS+1)*PITCH
            profile=np.interp(x,[-112,-92,-74,94,108,123],[-5.1,-2.416,0,0,-2.462,-5.1])
            border=np.floor(profile.astype(np.float32)*512+.5)/512
            diff=border-elev[5*QUADS:7*QUADS+1]
            assert np.max(np.abs(diff))==0.,diff
            print('Runtime South 127 endpoints',float(max(abs(diff))),'m')
        else: assert zerr[name]['max_m']<.001
    print('Static GZ113 editor mesh edge residuals',zerr)
    assert not any(issues.values()),issues
    return issues,zerr

if __name__=='__main__':inspect()

