"""收住 Landscape 数据范围外的远山和城市底面，保留原场地范围和地形可编辑性。"""
import bpy,sys,json,runpy
from pathlib import Path
sys.dont_write_bytecode=True
here=Path(__file__).resolve().parent
sys.path.insert(0,str(here))
from kit import Batch
from survey import WATER

def make():
    # 大面积环带仅供远景。内边略低于景观外圈，下方无面穿过广场、隧道或可钻区。
    def band(name,x1,x2,y1,y2,top,mat):
        b=Batch('Exterior'+name,'Panorama')
        b.box(mat,(x1+x2)/2,(y1+y2)/2,top-11,x2-x1,y2-y1,22)
        return b.finish()
    band('North',-5100,5100,2179.5,5100,-.55,'Earth')
    band('South',-5100,5100,-5100,-1659.5,-.64,'Earth')
    for name,x1,x2,d,u in [('West',-5100,-1535.5,-252,758),('East',1535.5,5100,201,640)]:
        band(name+'N',x1,x2,u,2180,-.49,'Earth')
        band(name+'S',x1,x2,-1660,d,-5.27,'Earth')
        band(name+'River',x1,x2,d,u,WATER-.072,'Water')
    band('Ersha',-2780,-1535.5,120,652,-.28,'Earth')

if __name__=='__main__':
    import bridges
    target=Path(sys.argv[sys.argv.index('--')+1])
    target.mkdir(exist_ok=True,parents=True)
    bridges.haixin()
    bridges.crossings()
    make()
    for o in list(bpy.context.scene.objects):
        if not o.name.startswith('SM_PR_Exterior') and o.name not in ('SM_PR_HaixinPromenade','SM_PR_LiedePearls'):
            bpy.context.scene.collection.objects.unlink(o) if o.name in bpy.context.scene.collection.objects else o.users_collection[0].objects.unlink(o)
    bpy.context.view_layer.update()
    assert not (target/'Backshore.blend').exists()
    assert bpy.ops.wm.save_as_mainfile(filepath=str(target/'Backshore.blend'),compress=True)=={'FINISHED'}
    sys.argv=['blender','--','Backshore']
    runpy.run_path(str(here/'export.py'),run_name='__main__')
