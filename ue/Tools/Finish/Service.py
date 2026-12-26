"""UE commandlet. Update only the material assets used by the service block and cuts."""
from datetime import datetime
from pathlib import Path
import hashlib
import runpy
import shutil
import unreal as u

ROOT=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
folder='/Game/Finish/Materials/'
breaks='/Game/Canton/Fracture/'
rock='/Game/Canton/Materials/MI_GZ_029'
kinds=('Stone','Glass','Office','Steel')
collections=('GC_Diagrid','GC_Hoop')
lib=u.EditorAssetLibrary
mat=u.MaterialEditingLibrary

def backup():
    stamp=datetime.now().strftime('%Y%m%d_%H%M%S_%f')
    stage=ROOT/'Saved/ServiceMaterials'/stamp
    targets=[rock]+[breaks+k for k in (*collections,'MI_SteelCut')]
    targets+=[folder+k for k in ('M_Service','M_Granite','M_SteelCut','M_Magma')]
    targets+=[folder+'MI_Service'+k for k in kinds]
    for path in targets:
        source=ROOT/'Content'/(path[6:]+'.uasset')
        if not source.is_file():continue
        dest=stage/source.relative_to(ROOT)
        dest.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(source,dest)
        assert hashlib.sha256(source.read_bytes()).digest()==hashlib.sha256(dest.read_bytes()).digest()
    u.log('SERVICE BACKUP '+str(stage))

def instances(parent):
    for i,kind in enumerate(kinds):
        key='MI_Service'+kind
        path=folder+key
        ins=lib.load_asset(path) if lib.does_asset_exist(path) else u.AssetToolsHelpers.get_asset_tools().create_asset(
            key,folder.rstrip('/'),u.MaterialInstanceConstant,u.MaterialInstanceConstantFactoryNew())
        assert ins,key
        mat.set_material_instance_parent(ins,parent)
        mat.set_material_instance_scalar_parameter_value(ins,'Kind',float(i))
        mat.set_material_instance_scalar_parameter_value(ins,'Power',1.)
        mat.update_material_instance(ins)
        assert lib.save_loaded_asset(ins,False),key

def verify():
    for i,kind in enumerate(kinds):
        ins=lib.load_asset(folder+'MI_Service'+kind)
        assert ins and ins.get_editor_property('parent').get_name()=='M_Service',kind
        assert mat.get_material_instance_scalar_parameter_value(ins,'Kind')==float(i),kind
        assert mat.get_material_instance_scalar_parameter_value(ins,'Power')==1.,kind
    assert lib.load_asset(rock).get_editor_property('parent').get_name()=='M_Granite'
    for key in (*collections,'GC_Pier','GC_DeckSmall','GC_DeckLarge'):
        gc=lib.load_asset(breaks+key)
        names=[m.get_name() for m in gc.get_editor_property('materials')]
        if key in collections:
            assert 'MI_SteelCut' in names and 'MI_Cut' not in names and gc.get_editor_property('enable_nanite'),names
        else:
            assert set(names)=={'MI_BrokenPier','MI_Cut'},names
            assert gc.get_editor_property('enable_nanite') and gc.get_editor_property('enable_nanite_fallback'),key
        u.log('SERVICE READBACK '+key+' '+str(names))
    u.log('SERVICE VERIFIED 4 PANELS 2 STEEL 3 CONCRETE GRANITE')

def build():
    backup()
    make=runpy.run_path(str(ROOT/'Tools/Finish/Materials.py'))['make']
    instances(make('M_Service'))
    granite=make('M_Granite')
    stone=lib.load_asset(rock)
    mat.set_material_instance_parent(stone,granite)
    mat.update_material_instance(stone)
    assert lib.save_loaded_asset(stone,False)
    make('M_SteelCut')
    runpy.run_path(str(ROOT/'Tools/Pearl/BuildBreaks.py'))['material']('MI_SteelCut',None)
    steel=lib.load_asset(breaks+'MI_SteelCut')
    mat.set_material_usage_override(steel,u.MaterialUsage.MATUSAGE_NANITE,True,True)
    mat.update_material_instance(steel)
    assert lib.save_loaded_asset(steel,False)
    for key in collections:
        gc=lib.load_asset(breaks+key)
        slots=list(gc.get_editor_property('materials'))
        assert any(m.get_name() in ('MI_SteelCut','MI_Cut') for m in slots),key
        if any(m.get_name()=='MI_Cut' for m in slots):
            gc.set_editor_property('materials',[steel if m.get_name()=='MI_Cut' else m for m in slots])
            assert lib.save_loaded_asset(gc,False)
    verify()

if __name__=='__main__':
    build()
    runpy.run_path(str(ROOT/'Tools/Pearl/Magma.py'))
