"""Run with UnrealEditor-Cmd after the offline terrain and shader checks."""
from pathlib import Path
import runpy
import unreal as u

tools=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))/'Tools'
runpy.run_path(str(tools/'Finish/Import.py'),init_globals={'selected_assets':{'T_Terrain','T_Survey'}})
assert u.EditorAssetLibrary.does_asset_exist('/Game/Finish/HUD/T_Terrain')
assert u.EditorAssetLibrary.does_asset_exist('/Game/Finish/HUD/T_Survey')
make=runpy.run_path(str(tools/'Finish/Materials.py'))['make']
for material in ('M_Dust','M_Armor','M_Service','M_Paving','M_Street','M_Granite','M_SteelCut'):
    make(material)
runpy.run_path(str(tools/'Pearl/Magma.py'))
print('COMBAT REBUILD SAVED')
