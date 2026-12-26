"""Refresh destructible paving and enable the instanced lamp material."""
from pathlib import Path
import runpy
import unreal as u

tools=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))/'Tools'
finish=runpy.run_path(str(tools/'Finish/Materials.py'))
lib=u.EditorAssetLibrary
instance=lib.load_asset('/Game/Canton/Materials/MI_GZ_037')
assert instance,'Missing Canton apron instance'
material=finish['make']('M_Paving')
if instance.get_editor_property('parent')!=material:
    u.MaterialEditingLibrary.set_material_instance_parent(instance,material)
u.MaterialEditingLibrary.update_material_instance(instance)
assert lib.save_loaded_asset(instance,False),'MI_GZ_037'
street=lib.load_asset('/Game/Finish/Materials/M_Street')
usage=next(getattr(u.MaterialUsage,k) for k in dir(u.MaterialUsage)
           if k.replace('_','').upper().endswith('INSTANCEDSTATICMESHES'))
u.MaterialEditingLibrary.set_base_material_usage(street,usage,True)
assert u.MaterialEditingLibrary.has_material_usage(street,usage)
assert lib.save_loaded_asset(street,False),'M_Street'
print('AVENUE SAVED')
