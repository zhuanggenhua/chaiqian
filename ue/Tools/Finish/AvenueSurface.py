"""Refresh the street, cuts and Landscape surface without changing map data."""
from pathlib import Path
import runpy
import unreal as u

tools=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))/'Tools'
make=runpy.run_path(str(tools/'Finish/Materials.py'))['make']
for name in ('M_Service','M_Street','M_Granite'):
    make(name)
    u.log('AVENUE SURFACE saved '+name)
runpy.run_path(str(tools/'Finish/ImportAvenue.py'))
runpy.run_path(str(tools/'Pearl/Landscape.py'))['terrain_material'](refresh=True)
u.log('AVENUE SURFACE saved paving and landscape')
