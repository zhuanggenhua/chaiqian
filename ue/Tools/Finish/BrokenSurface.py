"""Refresh only the native concrete exterior and streaming fragment materials."""
from pathlib import Path
import runpy
import unreal as u

tools=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))/'Tools'
make=runpy.run_path(str(tools/'Finish/Materials.py'))['make']
for name in ('M_SpalledConcrete','M_TornAsphalt'):
    material=make(name)
    assert material.get_editor_property('two_sided') is False
    u.log('FRACTURE SURFACE saved '+name)
lib=u.EditorAssetLibrary
mat=u.MaterialEditingLibrary
asset=lib.load_asset('/Game/Canton/Fracture/MI_BrokenPier')
u.log('FRACTURE SURFACE previous pier '+str(mat.get_material_instance_vector_parameter_value(asset,'Albedo')))
runpy.run_path(str(tools/'Pearl/BuildBreaks.py'))['material']('MI_BrokenPier',2)
assert mat.has_material_usage(asset,u.MaterialUsage.MATUSAGE_NANITE)
u.log('FRACTURE SURFACE verified pier '+str(mat.get_material_instance_vector_parameter_value(asset,'Albedo')))
