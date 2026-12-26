"""UE editor commandlet. Refresh shop-name masks independently of material compilation."""
from pathlib import Path
import hashlib
import runpy
import unreal as u

root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
runpy.run_path(str(root/'Tools/Finish/Import.py'),init_globals={'selected_assets':{'T_shop_names'}})
asset=u.EditorAssetLibrary.load_asset('/Game/Finish/Textures/T_shop_names')
expected=hashlib.sha256((root/'SourceArt/Finish/Textures/T_shop_names.png').read_bytes()).hexdigest()
assert asset and u.EditorAssetLibrary.get_metadata_tag(asset,'Canton.SourceSHA256')==expected
u.log('AVENUE shop signs verified '+expected)
