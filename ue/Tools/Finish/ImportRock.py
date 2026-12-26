"""Run with UnrealEditor-Cmd after the offline terrain and shader checks."""
from pathlib import Path
import runpy
import unreal as u

tools=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))/'Tools'
make=runpy.run_path(str(tools/'Finish/Materials.py'))['make']
make('M_Granite')
print('ROCK SAVED')
