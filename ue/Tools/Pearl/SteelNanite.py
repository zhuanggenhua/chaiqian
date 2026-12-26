"""UE editor commandlet. Only the two existing steel GCs and their three materials."""
from datetime import datetime
from pathlib import Path
import hashlib
import json
import shutil
import unreal as u

ROOT = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
FOLDER = ROOT / 'Content' / 'Canton' / 'Fracture'
ASSETS = '/Game/Canton/Fracture/'
COLLECTIONS = {'GC_Diagrid': 'MI_BrokenDiagrid', 'GC_Hoop': 'MI_BrokenSteel'}
MATERIALS = ['MI_BrokenDiagrid', 'MI_BrokenSteel', 'MI_SteelCut']
lib = u.EditorAssetLibrary
mat = u.MaterialEditingLibrary


def slots(gc):
    return [m.get_name() if m else None for m in gc.get_editor_property('materials')]


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def run():
    names = [*COLLECTIONS, *MATERIALS]
    files = {name: FOLDER / (name + '.uasset') for name in names}
    before = {f.name: digest(f) for f in files.values()}
    objs = {name: lib.load_asset(ASSETS + name) for name in names}
    assert all(objs.values()), 'Missing fracture assets'
    original = {}
    for name, finish in COLLECTIONS.items():
        gc = objs[name]
        original[name] = slots(gc)
        assert finish in original[name] and 'MI_SteelCut' in original[name], original
        assert all(original[name]), original
        u.log(f'STEEL PRECHECK {name} {original[name]} Nanite={gc.get_editor_property("enable_nanite")} fallback={gc.get_editor_property("enable_nanite_fallback")}')
    flags = [u.MaterialUsage.MATUSAGE_NANITE,
             next(getattr(u.MaterialUsage, k) for k in dir(u.MaterialUsage)
                  if k.replace('_', '').upper().endswith('GEOMETRYCOLLECTIONS'))]
    backup = ROOT / 'Saved' / 'SteelNanite' / datetime.now().strftime('%Y%m%d_%H%M%S_%f')
    backup.mkdir(parents=True, exist_ok=False)
    for file in files.values():
        dst = backup / file.name
        shutil.copy2(file, dst)
        assert digest(dst) == before[file.name]
    (backup / 'manifest.json').write_text(json.dumps({'source': str(FOLDER), 'sha256': before, 'materials': original}, indent=2), 'utf-8')
    u.log('STEEL BACKUP VERIFIED 5 ' + str(backup))
    for name in MATERIALS:
        asset = objs[name]
        for flag in flags:
            mat.set_material_usage_override(asset, flag, True, True)
        mat.update_material_instance(asset)
        assert all(mat.has_material_usage(asset, flag) for flag in flags), name
        assert lib.save_loaded_asset(asset, False), name
    for name in COLLECTIONS:
        gc = objs[name]
        # Use property change notifications, not only the Blueprint setter.
        # They invalidate the collection GUID before rebuilding render data.
        gc.set_editor_property('enable_nanite_fallback', True)
        gc.set_editor_property('enable_nanite', True)
        assert gc.get_editor_property('enable_nanite') and gc.get_editor_property('enable_nanite_fallback')
        assert slots(gc) == original[name]
        assert lib.save_loaded_asset(gc, False), name
        u.log(f'STEEL SAVED {name} Nanite=1 fallback=1 materials={slots(gc)} size={files[name].stat().st_size}')
    after = {f.name: digest(f) for f in files.values()}
    (backup / 'written.json').write_text(json.dumps(after, indent=2), 'utf-8')
    u.log('STEEL NANITE VERIFIED 2 COLLECTIONS 3 MATERIALS')


run()
