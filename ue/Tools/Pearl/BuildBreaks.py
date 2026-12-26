"""Run in MechaMayhemEditor with -run=pythonscript -script=<this file>."""
from pathlib import Path
import runpy
from struct import unpack, iter_unpack
from math import dist
import unreal as u

ROOT = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
OUT = '/Game/Canton/Fracture'
lib = u.EditorAssetLibrary
mat = u.MaterialEditingLibrary
tools = u.AssetToolsHelpers.get_asset_tools()


def check_sections():
    # A tower rod must never include a neighbouring rod's triangle.
    found = {}
    with (ROOT / 'Content/Fabrication/Plaza.bin').open('rb') as stream:
        while header := stream.read(12):
            index, count, faces = unpack('<iii', header)
            vertices = stream.read(count * 12)
            triangles = stream.read(faces * 12)
            if index not in (6, 8):
                continue
            radius = 29 if index == 6 else 45
            assert count % 16 == 0 and faces == count // 16 * 28
            points = list(iter_unpack('<fff', vertices))
            totals = [0] * (count // 16)
            for a, b, c in iter_unpack('<iii', triangles):
                assert 0 <= a // 16 == b // 16 == c // 16 < len(totals)
                totals[a // 16] += 1
            assert min(totals) == max(totals) == 28
            for off in range(0, count, 8):
                ring = points[off:off + 8]
                center = tuple(sum(x) / 8 for x in zip(*ring))
                assert all(abs(dist(p, center) - radius) < .02 for p in ring)
            found[index] = len(totals)
    assert found == {6: 1080, 8: 1104}, found
    u.log(f'Canton GC source rings verified {found}')


def material(name, source):
    path = OUT + '/' + name
    if lib.does_asset_exist(path):
        ins = lib.load_asset(path)
    else:
        ins = tools.create_asset(name, OUT, u.MaterialInstanceConstant, u.MaterialInstanceConstantFactoryNew())
    assert ins
    steel_cut = name == 'MI_SteelCut'
    base = lib.load_asset('/Game/Finish/Materials/' + ('M_SteelCut' if steel_cut else 'M_Street'))
    assert base
    mat.set_material_instance_parent(ins, base)
    if name == 'MI_BrokenPier':
        # Fresh structural concrete has a lower reflectance than painted trim.
        color = u.LinearColor(.178, .163, .139, 1.)
        metal, rough = 0., .83
    elif source is not None:
        old = lib.load_asset(f'/Game/Canton/Materials/MI_GZ_{source:03}')
        assert old
        color = mat.get_material_instance_vector_parameter_value(old, 'Albedo')
        metal = mat.get_material_instance_scalar_parameter_value(old, 'Metallic')
        rough = mat.get_material_instance_scalar_parameter_value(old, 'Roughness')
    elif steel_cut:
        color = u.LinearColor(.46, .55, .61, 1.)
        metal, rough = .91, .315
    else:
        color = u.LinearColor(.19, .17, .145, 1.)
        metal, rough = .03, .92
    mat.set_material_instance_vector_parameter_value(ins, 'Albedo', color)
    for key, value in [('Metallic', metal), ('Roughness', rough), ('Glazing', 0.), ('Radiance', 0.)]:
        mat.set_material_instance_scalar_parameter_value(ins, key, value)
    flag = next(getattr(u.MaterialUsage, key) for key in dir(u.MaterialUsage)
                if key.replace('_', '').upper().endswith('GEOMETRYCOLLECTIONS'))
    mat.set_material_usage_override(ins, flag, True, True)
    mat.update_material_instance(ins)
    assert mat.has_material_usage(ins, flag), name
    assert lib.save_loaded_asset(ins, False), name


if __name__ == '__main__':
    check_sections()
    for material_name, old_id in [('MI_BrokenSteel', 12), ('MI_BrokenDiagrid', 3), ('MI_BrokenPier', 2), ('MI_Cut', None), ('MI_SteelCut',None)]:
        material(material_name, old_id)
    assert u.CantonBreakField.bake_collections(), 'Geometry Collection bake failed'
    for key in ['Pier', 'DeckSmall', 'DeckLarge', 'Diagrid', 'Hoop']:
        obj = lib.load_asset(OUT + '/GC_' + key)
        assert obj and obj.get_class().get_name() == 'GeometryCollection', key
    # Keep freshly generated collections on the same verified rendering path
    # used by the migrations of pre-existing steel and concrete fragments.
    runpy.run_path(str(ROOT / 'Tools' / 'Pearl' / 'SteelNanite.py'))
    runpy.run_path(str(ROOT / 'Tools' / 'Pearl' / 'MasonryNanite.py'))['run']()
    u.log('CANTON GEOMETRY COLLECTIONS VERIFIED 5')
