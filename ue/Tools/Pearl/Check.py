"""单独重开已保存的关卡，只读核对。"""
import runpy,unreal as u
from pathlib import Path
root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
runpy.run_path(str(root/'Tools/Pearl/Import.py'))['sync'](True)
