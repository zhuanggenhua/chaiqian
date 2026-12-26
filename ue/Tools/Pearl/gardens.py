"""把原 GZ032 中与服务楼冲突的三棵榕树移到台基外，保留其他树木的形状、位置和材质。"""
import bpy,sys
from pathlib import Path
import numpy as np
from mathutils import Vector
sys.dont_write_bytecode=True
sys.path.insert(0,str(Path(__file__).resolve().parent))
from kit import collection,uv_project
from survey import FICUS

# 原树在 GZ032 批次内有固定次序。树干来自西区合批，用实测位置反查。
MOVES={1:(-103.54,31.58,5.50),9:(-101.23,-29.01,.85),10:(-102.17,-34.9,1.57)}
def rebuild():
    original={int(o['SourceTag'][-3:]):o for o in bpy.context.scene.objects if o.get('SourceTag')}
    transforms={}
    bark=original[145]
    trunks=np.array([tuple(bark.matrix_world@v.co) for v in bark.data.vertices]).reshape(-1,8,3)
    def ground(x):
        # 西缘新旧地面在 -96 至 -112 之间略有差异。树根埋入两者较低的一侧。
        return min(-2.416+(.1342*(x+92)),-2.416+.16775*(x+96))-.08
    for i,(x,y,shift) in MOVES.items():
        distance=np.linalg.norm(trunks.mean(1)[:,:2]-np.array([x,y]),axis=1)
        assert distance.min()<.005
        j=int(distance.argmin())
        transforms[i]=(j,(shift,0,ground(x+shift)-trunks[j,:,2].min()))
    for idx in FICUS:
        o=original[idx]
        assert not o.hide_render,idx
        key='SM_PR_Legacy%03d'%idx
        mesh=o.data.copy()
        mesh.name=key
        mesh.materials[0]=o.data.materials[0].copy()
        verts=np.array([tuple(o.matrix_world@v.co) for v in mesh.vertices])
        n={125:324,126:216,145:8}[idx]
        assert len(verts)==n*(92 if idx==145 else 304)
        trees=verts.reshape(-1,n,3)
        for i,(trunk,offset) in transforms.items():
            group=trees[trunk if idx==145 else i]
            assert np.linalg.norm(group.mean(0)[:2]-MOVES[i][:2])<1.1
            group+=offset
        pivot=np.array([*(((verts.min(0)+verts.max(0))*.5)[:2]),verts[:,2].min()])
        changed=verts-pivot
        # 同一簇的南北极各重复 9 个点。合成单点，恢复非退化三角形端盖。
        if idx!=145:
            lobes=changed.reshape(-1,54,3)
            pts=np.concatenate([lobes[:,:1],lobes[:,9:45],lobes[:,45:46]],axis=1).reshape(-1,3)
            fresh=bpy.data.meshes.new(key+'_Caps')
            faces=[]
            for j in range(len(lobes)):
                start=j*38
                for c in range(9):
                    k=start+1+c;t=start+1+(c+1)%9
                    faces.append((start,t,k))
                    for offset in (0,9,18):faces.append((k+offset,t+offset,t+9+offset,k+9+offset))
                    faces.append((k+27,t+27,start+37))
            fresh.from_pydata(pts.tolist(),[],faces)
            fresh.materials.append(mesh.materials[0])
            mesh.name=key+'_Raw'
            mesh=fresh
            mesh.name=key
            mesh.polygons.foreach_set('use_smooth',np.ones(len(mesh.polygons),dtype=bool))
        else:
            mesh.vertices.foreach_set('co',changed.astype(np.float32).ravel())
        mesh.update()
        uv_project(mesh)
        obj=bpy.data.objects.new(key,mesh)
        obj.location=pivot
        collection('Planting').objects.link(obj)
        obj['Pearl']=key[6:]
        obj['District']='Planting'
        obj['Legacy']=idx
        o.hide_render=True;o.hide_viewport=True
        for c in list(o.users_collection):c.objects.unlink(o)
        collection('Original / Archive').objects.link(o)
    print('FICUS',transforms)
    bpy.context.view_layer.update()

if __name__=='__main__':
    target=Path(sys.argv[sys.argv.index('--')+1])
    assert not target.exists()
    rebuild()
    assert bpy.ops.wm.save_as_mainfile(filepath=str(target),compress=True)=={'FINISHED'}

