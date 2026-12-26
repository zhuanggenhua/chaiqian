"""Build the lit melt material for the outer pool, embankments and deep floor."""
from pathlib import Path
import unreal as u

lib, edit = u.EditorAssetLibrary, u.MaterialEditingLibrary
folder, name = '/Game/Finish/Materials', 'M_Magma'
path = folder + '/' + name
root = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
source = (root / 'SourceArt/Finish/Shaders/Magma.ush').read_text('utf8')
textures = {key: lib.load_asset('/Game/Finish/Textures/T_' + key) for key in ('mineral', 'strata')}
assert all(textures.values()), textures
if lib.does_asset_exist(path):
    material = lib.load_asset(path)
else:
    material = u.AssetToolsHelpers.get_asset_tools().create_asset(name, folder, u.Material, u.MaterialFactoryNew())
assert material
edit.delete_all_material_expressions(material)
material.set_editor_property('shading_model', u.MaterialShadingModel.MSM_DEFAULT_LIT)
material.set_editor_property('two_sided', True)
material.set_editor_property('tangent_space_normal', False)

def node(kind, **props):
    expr = edit.create_material_expression(material, getattr(u, 'MaterialExpression' + kind), -480, 0)
    for key, value in props.items():
        expr.set_editor_property(key, value)
    return expr

def contact(name):
    value = node('VectorParameter', parameter_name=name, default_value=u.LinearColor(0, 0, 0, 0))
    packed = node('AppendVector')
    assert edit.connect_material_expressions(value, '', packed, 'A')
    assert edit.connect_material_expressions(value, 'A', packed, 'B')
    return packed

data = {'World': node('WorldPosition'), 'Seconds': node('Time'), 'NormalWS': node('VertexNormalWS'),
        'Splash0': contact('Splash0'), 'Splash1': contact('Splash1')}
for pin, texture in [('Scan', 'mineral'), ('RockMap', 'strata')]:
    data[pin] = node('TextureObject', texture=textures[texture], sampler_type=u.MaterialSamplerType.SAMPLERTYPE_MASKS)

for channel, count, prop in [('rock', 3, 'BASE_COLOR'), ('bump', 3, 'NORMAL'),
                             ('rough', 1, 'ROUGHNESS'), ('lit', 3, 'EMISSIVE_COLOR')]:
    inputs = []
    for key in data:
        port = u.CustomInput()
        port.set_editor_property('input_name', key)
        inputs.append(port)
    output = node('Custom', description='Magma ' + channel, inputs=inputs,
                  output_type=getattr(u.CustomMaterialOutputType, 'CMOT_FLOAT' + str(count)),
                  code=source.replace('RESULT', channel))
    for key, expr in data.items():
        assert edit.connect_material_expressions(expr, '', output, key)
    assert edit.connect_material_property(output, '', getattr(u.MaterialProperty, 'MP_' + prop))
edit.layout_material_expressions(material)
edit.recompile_material(material)
assert lib.save_loaded_asset(material, False)
print('CANTON MAGMA MATERIAL SAVED')
