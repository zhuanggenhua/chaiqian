"""Enable Nanite on the existing concrete fracture collections, keeping Chaos and fallback data."""
from datetime import datetime
from hashlib import sha256
from pathlib import Path
import json
import shutil
import unreal as u

ROOT = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
FOLDER = ROOT / 'Content/Canton/Fracture'
COLLECTIONS = ('GC_Pier', 'GC_DeckSmall', 'GC_DeckLarge')
MATERIALS = ('MI_BrokenPier', 'MI_Cut')
lib = u.EditorAssetLibrary
mat = u.MaterialEditingLibrary


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def slots(collection):
    return [m.get_name() if m else None for m in collection.get_editor_property('materials')]


def run():
    files = {name: FOLDER / (name + '.uasset') for name in COLLECTIONS + MATERIALS}
    assets = {name: lib.load_asset('/Game/Canton/Fracture/' + name) for name in files}
    assert all(assets.values()), 'Missing concrete fracture assets'
    original = {}
    for name in COLLECTIONS:
        gc = assets[name]
        assert gc.get_class().get_name() == 'GeometryCollection', name
        original[name] = slots(gc)
        assert set(original[name]) == set(MATERIALS), (name, original[name])
        u.log(f'MASONRY PRECHECK {name} materials={original[name]} Nanite={gc.get_editor_property("enable_nanite")} fallback={gc.get_editor_property("enable_nanite_fallback")}')
    flags = [u.MaterialUsage.MATUSAGE_NANITE,
             next(getattr(u.MaterialUsage, key) for key in dir(u.MaterialUsage)
                  if key.replace('_', '').upper().endswith('GEOMETRYCOLLECTIONS'))]
    backup = ROOT / 'Saved/MasonryNanite' / datetime.now().strftime('%Y%m%d_%H%M%S_%f')
    backup.mkdir(parents=True)
    before = {f.name: digest(f) for f in files.values()}
    for source in files.values():
        copy = backup / source.name
        shutil.copy2(source, copy)
        assert digest(copy) == before[source.name], source
    manifest = {'source': str(FOLDER), 'sha256': before, 'materials': original}
    (backup / 'manifest.json').write_text(json.dumps(manifest, indent=2), 'utf8')
    u.log('MASONRY BACKUP VERIFIED 5 ' + str(backup))
    for name in MATERIALS:
        instance = assets[name]
        for flag in flags:
            mat.set_material_usage_override(instance, flag, True, True)
        mat.update_material_instance(instance)
        assert all(mat.has_material_usage(instance, flag) for flag in flags), name
        assert lib.save_loaded_asset(instance, False), name
    for name in COLLECTIONS:
        gc = assets[name]
        # Property change notifications invalidate the old render data GUID.
        gc.set_editor_property('enable_nanite_fallback', True)
        gc.set_editor_property('enable_nanite', True)
        assert gc.get_editor_property('enable_nanite') and gc.get_editor_property('enable_nanite_fallback'), name
        assert slots(gc) == original[name], name
        assert lib.save_loaded_asset(gc, False), name
        u.log(f'MASONRY SAVED {name} Nanite=1 fallback=1 materials={slots(gc)} bytes={files[name].stat().st_size}')
    after = {f.name: digest(f) for f in files.values()}
    (backup / 'written.json').write_text(json.dumps(after, indent=2), 'utf8')
    u.log('MASONRY NANITE VERIFIED 3 COLLECTIONS 2 MATERIALS')


if __name__ == '__main__':
    run()
