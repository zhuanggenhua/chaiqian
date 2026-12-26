"""Recompile just the two existing near-field material parents, in place."""
from pathlib import Path
import runpy
import unreal as u

path = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir())) / 'Tools/Finish/Materials.py'
make = runpy.run_path(str(path))['make']
for name in ('M_Fittings', 'M_Armor'):
    assert u.EditorAssetLibrary.does_asset_exist('/Game/Finish/Materials/' + name), name
    make(name)
    print('CLOSEUP SAVED ' + name)
