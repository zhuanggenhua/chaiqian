"""共享高程。独立运行生成 UE 高程源，Blender 直接读取同一栅格。"""
from pathlib import Path
import json
import numpy as np
from survey import (RIGHT, LEFT, ERSHA, HAIXIN, CANAL, TILES, QUADS, PITCH, Z_SCALE)

def edge(x,points):
    u,v=zip(*points)
    return np.interp(x,u,v)

def boundary(x,y,poly):
    """多边形有符号距离。正号为陆地内侧。"""
    inside=np.zeros_like(x,dtype=bool)
    dist=np.full_like(x,1e9,dtype=float)
    for (u,v),(s,t) in zip(poly,poly[1:]+poly[:1]):
        a,b=s-u,t-v
        if b:
            inside ^= ((v>y)!=(t>y)) & (x<u+(y-v)*a/b)
        fraction=np.clip(((x-u)*a+(y-v)*b)/(a*a+b*b),0,1)
        np.minimum(dist,(x-u-a*fraction)**2+(y-v-b*fraction)**2,out=dist)
    return np.where(inside,1,-1)*np.sqrt(dist)

def sample(x,y):
    # 台基北沿、西沿及东沿为 -5.1 m。南缘有上升的广场轴线。
    base=-5.1
    ramp=np.clip((-380-y)/63,0,1)
    plaza=np.interp(x,[-112,-92,-74,94,108,123],[base,-2.416,0,0,-2.462,base])
    apron=np.clip((-360-y)/20,0,1)
    south=base+(plaza-base)*apron
    south+=( -.34-south)*ramp
    north= -.28 + np.clip((y-1640)/540,0,1)*(3+1.5*np.sin(x/84)+np.cos(y/51))
    land=lambda z,d: -15+(15+z)*np.clip(1+(d+1.5)/8,0,1)
    # 城市沿江高差来自工程剖面推估，非实测 DEM。江面与岸墙单独建模。
    a=land(south,np.minimum(edge(x,RIGHT)-y,-boundary(x,y,CANAL)))
    b=land(north,y-edge(x,LEFT))
    c=land(.05,boundary(x,y,ERSHA))
    d=land(.75,boundary(x,y,HAIXIN))
    return np.maximum(np.maximum(a,b),np.maximum(c,d))

def make(folder):
    folder.mkdir(exist_ok=True,parents=True)
    spec={}
    grids={}
    for key,(xmin,ymin,nx,ny) in TILES.items():
        # 第一行是 UE 最小 Y，即地理北端。
        width=nx*QUADS+1
        height=ny*QUADS+1
        xx,yy=np.meshgrid(np.linspace(xmin,xmin+nx*256,width),
                          np.linspace(ymin+ny*256,ymin,height))
        zz=sample(xx,yy)
        q=np.rint(32768+zz*12800/Z_SCALE)
        assert 0<q.min()<q.max()<65535
        raw=grids[key]=q.astype('<u2')
        raw.tofile(folder/(key+'.r16'))
        spec[key]=dict(xy=[xmin+nx*128,-(ymin+ny*128)],components=[nx,ny],size=[width,height],
                       quads=QUADS,step=PITCH*100,z_scale=Z_SCALE,min_m=float(zz.min()),max_m=float(zz.max()))
    for side,slice_x in [('West',slice(None,316)),('East',slice(-316,None))]:
        assert np.array_equal(grids['North'][-1,slice_x],grids[side][0,:])
        assert np.array_equal(grids['South'][0,slice_x],grids[side][-1,:])
    (folder/'Tiles.json').write_text(json.dumps(spec,indent=2),'utf8')
    print('LANDSCAPE_SEAMS_OK',sum(g.size for g in grids.values()),'samples')
    return spec
if __name__=='__main__':
    make(Path(__file__).resolve().parents[2]/'SourceArt/Pearl/Terrain')

