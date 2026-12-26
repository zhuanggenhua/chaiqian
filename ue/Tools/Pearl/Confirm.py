"""另开编辑器读回落盘后的全部环境、地形、塔体和二进制破坏数据。"""
import runpy,unreal as u
from pathlib import Path
root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
runpy.run_path(str(root/'Tools/Pearl/Integrate.py'))['main'](True)
