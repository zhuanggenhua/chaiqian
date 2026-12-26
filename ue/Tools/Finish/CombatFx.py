"""Project ribbon materials and lightweight impact emitters. Never edit plugin assets."""
from pathlib import Path
import unreal as u

lib = u.EditorAssetLibrary
mat = u.MaterialEditingLibrary
tools = u.AssetToolsHelpers.get_asset_tools()
root = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
folder = '/Game/Finish/Materials'


def material(name, niagara=False):
    path = folder + '/' + name
    m = (lib.load_asset(path) if lib.does_asset_exist(path)
         else tools.create_asset(name, folder, u.Material, u.MaterialFactoryNew()))
    mat.delete_all_material_expressions(m)
    m.set_editor_property('blend_mode', u.BlendMode.BLEND_ADDITIVE)
    m.set_editor_property('shading_model', u.MaterialShadingModel.MSM_UNLIT)
    m.set_editor_property('two_sided', True)
    if niagara:
        m.set_editor_property('used_with_niagara_sprites', True)

    def expr(cls, **props):
        e = mat.create_material_expression(m, getattr(u, 'MaterialExpression' + cls), -420, 0)
        for k, v in props.items():
            e.set_editor_property(k, v)
        return e

    if niagara:
        data = {'UV': expr('TextureCoordinate'), 'Lifetime': expr('ParticleRelativeTime')}
        source = """
float2 p = UV*2.-1.;
float tip = saturate(1.-length(p*float2(1.25,1.)));
float fade = saturate(1.-Lifetime);
float3 hot = lerp(float3(9.,.5,.045), float3(40.,16.,3.4), fade*fade);
return hot * (tip*tip + .14*tip) * fade;"""
    else:
        local = expr('TransformPosition',
                     transform_source_type=u.MaterialPositionTransformSource.TRANSFORMPOSSOURCE_WORLD,
                     transform_type=u.MaterialPositionTransformSource.TRANSFORMPOSSOURCE_LOCAL)
        assert mat.connect_material_expressions(expr('WorldPosition'), '', local, '')
        data = {'Local': local,
                'Radial': expr('ScalarParameter', parameter_name='Radial', default_value=0.),
                'Gain': expr('ScalarParameter', parameter_name='Gain', default_value=1.),
                'Core': expr('VectorParameter', parameter_name='Core', default_value=u.LinearColor(9, 18, 26, 1)),
                'Aura': expr('VectorParameter', parameter_name='Aura', default_value=u.LinearColor(.1, .75, 2, 1))}
        source = (root / 'SourceArt/Finish/Shaders/Lance.ush').read_text('utf8')
    pins = []
    for key in data:
        pin = u.CustomInput()
        pin.set_editor_property('input_name', key)
        pins.append(pin)
    color = expr('Custom', description=name, code=source,
                 output_type=u.CustomMaterialOutputType.CMOT_FLOAT3, inputs=pins)
    for key, node in data.items():
        assert mat.connect_material_expressions(node, '', color, key), key
    assert mat.connect_material_property(color, '', u.MaterialProperty.MP_EMISSIVE_COLOR)
    assert mat.connect_material_property(expr('Constant', r=1.), '', u.MaterialProperty.MP_OPACITY)
    mat.layout_material_expressions(m)
    mat.recompile_material(m)
    assert lib.save_loaded_asset(m, False), name
    return m


def particle_system(sprite, *, powder=False):
    # Use the engine's lightweight directional emitter as a graph scaffold.
    # All edits are made to our own copy, never to the engine installation.
    name = 'NS_MasonryPlume' if powder else 'NS_MetalSpray'
    path = '/Game/Finish/FX/' + name
    template = '/Niagara/DefaultAssets/Templates/Systems/DirectionalBurstLightweight'
    if lib.does_asset_exist(path):
        ns = lib.load_asset(path)
    else:
        # Plugin assets may be absent from the project's commandlet registry.
        graph = u.load_object(None, template + '.DirectionalBurstLightweight')
        assert graph, template
        ns = tools.duplicate_asset(name, '/Game/Finish/FX', graph)
    assert ns, path
    handles = ns.get_editor_property('emitter_handles')
    assert len(handles) == 1, len(handles)
    emitter = handles[0].get_editor_property('stateless_emitter')
    assert emitter, 'Expected a lightweight emitter'
    print('COMBAT modules', [m.get_class().get_name() for m in emitter.get_editor_property('modules')])
    renderers = emitter.get_editor_property('renderer_properties')
    assert len(renderers) == 1
    renderer = renderers[0]
    renderer.set_editor_property('material', sprite)
    renderer.set_editor_property('alignment', u.NiagaraSpriteAlignment.UNALIGNED if powder
                                 else u.NiagaraSpriteAlignment.VELOCITY_ALIGNED)
    spawns = emitter.get_editor_property('spawn_infos')
    assert len(spawns) == 1
    spawn = spawns[0].copy()
    count = spawn.get_editor_property('amount')
    count.set_editor_property('min', 17 if powder else 12)
    count.set_editor_property('max', 17 if powder else 12)
    spawn.set_editor_property('amount', count)
    spawns[0] = spawn
    emitter.set_editor_property('spawn_infos', spawns)

    def span(module, key, lo, hi):
        dist = module.get_editor_property(key)
        dist.set_editor_property('mode', u.NiagaraDistributionMode.UNIFORM_RANGE)
        dist.set_editor_property('channel_constants_and_ranges', [lo, hi])
        dist.set_editor_property('min', lo)
        dist.set_editor_property('max', hi)
        module.set_editor_property(key, dist)

    configured = set()
    for mod in emitter.get_editor_property('modules'):
        kind = mod.get_class().get_name()
        if kind.endswith('_AddVelocity'):
            print('COMBAT direction', mod.get_editor_property('velocity_type'), mod.get_editor_property('module_enabled'))
        if kind.endswith('_InitializeParticle'):
            span(mod, 'lifetime_distribution', *((.84, 1.86) if powder else (.21, .58)))
            width, height = (870., 795.) if powder else (30., 172.)
            size = mod.get_editor_property('sprite_size_distribution')
            size.set_editor_property('mode', u.NiagaraDistributionMode.NON_UNIFORM_CONSTANT)
            size.set_editor_property('channel_constants_and_ranges', [width, height])
            for bound in ('min', 'max'):
                vec = size.get_editor_property(bound)
                vec.set_editor_property('x', width)
                vec.set_editor_property('y', height)
                size.set_editor_property(bound, vec)
            mod.set_editor_property('sprite_size_distribution', size)
            configured.add('size')
        if kind.endswith('_AddVelocity') and mod.get_editor_property('module_enabled'):
            span(mod, 'cone_velocity_distribution', *((315., 1230.) if powder else (1150., 4550.)))
            mod.set_editor_property('cone_angle', 151. if powder else 135.)
            configured.add('speed')
    assert configured == {'speed', 'size'}, configured
    assert lib.save_loaded_asset(ns, False)
    print('COMBAT FX SAVED', ns.get_path_name(), renderer.get_editor_property('material').get_path_name())


if __name__ == '__main__':
    material('M_Lance')
    particle_system(material('M_Ember', True))
