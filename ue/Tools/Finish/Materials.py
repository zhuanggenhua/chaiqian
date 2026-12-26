"""Editor-only asset compiler. Runtime state is owned by C++."""
from pathlib import Path
import unreal as u
lib=u.EditorAssetLibrary
mat=u.MaterialEditingLibrary
root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
folder='/Game/Finish/Materials'
shaders=root/'SourceArt'/'Finish'/'Shaders'
def make(name):
    path=folder+'/'+name
    m=lib.load_asset(path) if lib.does_asset_exist(path) else u.AssetToolsHelpers.get_asset_tools().create_asset(name,folder,u.Material,u.MaterialFactoryNew())
    mat.delete_all_material_expressions(m)
    def node(typ,**props):
        v=mat.create_material_expression(m,getattr(u,'MaterialExpression'+typ),-500,0)
        for k,val in props.items(): v.set_editor_property(k,val)
        return v
    def wire(a,b,pin='',port=''):
        assert mat.connect_material_expressions(a,port,b,pin),(str(a),str(b),pin,port)
    def out(a,prop,port=''):
        assert mat.connect_material_property(a,port,getattr(u.MaterialProperty,'MP_'+prop)),prop
    def vector(key,default=(0,0,0,0)):
        return node('VectorParameter',parameter_name=key,default_value=u.LinearColor(*default))
    def scalar(key,default=0.0):
        return node('ScalarParameter',parameter_name=key,default_value=default)
    def op(t,a,b):
        v=node(t)
        wire(a,v,'A')
        wire(b,v,'B')
        return v
    def custom(source,inputs,count):
        pins=[]
        for key in inputs:
            pin=u.CustomInput()
            pin.set_editor_property('input_name',key)
            pins.append(pin)
        c=node('Custom',description=name,code=source,output_type=getattr(u.CustomMaterialOutputType,'CMOT_FLOAT'+str(count)),inputs=pins)
        for key,o in inputs.items(): wire(o,c,key)
        return c
    if name=='M_Rain':
        m.set_editor_property('material_domain',u.MaterialDomain.MD_POST_PROCESS)
        m.set_editor_property('blendable_location',u.BlendableLocation.BL_SCENE_COLOR_BEFORE_BLOOM)
        data={'SceneRGB':node('SceneTexture',scene_texture_id=u.SceneTextureId.PPI_POST_PROCESS_INPUT0),
              'ScreenUV':node('ScreenPosition'),'ViewSize':node('ViewSize'),
              'DepthCm':node('SceneDepth'),'Clock':node('Time')}
        out(custom((shaders/'Rain.ush').read_text('utf8'),data,3),'EMISSIVE_COLOR')
    elif name in ('M_SpalledConcrete','M_TornAsphalt'):
        # UVs follow the fragment, including when a sleeping plate is lifted.
        # Vertex channels describe exposed faces, the original piece and contact.
        m.set_editor_property('two_sided',False)
        m.set_editor_property('tangent_space_normal',False)
        asphalt=name=='M_TornAsphalt'
        data={'ST':node('TextureCoordinate'),'FaceData':node('VertexColor'),
              'World':node('WorldPosition'),'NormalWS':node('VertexNormalWS')}
        for k,t in [('Coat','paving' if asphalt else 'mineral'),('Aggregate','mineral')]:
            data[k]=node('TextureObject',texture=lib.load_asset('/Game/Finish/Textures/T_'+t),
                         sampler_type=u.MaterialSamplerType.SAMPLERTYPE_MASKS)
        data['Relief']=node('TextureObject',texture=lib.load_asset('/Game/Finish/Textures/T_strata_normal'),
                            sampler_type=u.MaterialSamplerType.SAMPLERTYPE_NORMAL)
        code=(shaders/'BrokenSurface.ush').read_text('utf8').replace('IS_PAVING','1.' if asphalt else '0.')
        for expr,n,prop in [('albedo',3,'BASE_COLOR'),('roughness',1,'ROUGHNESS'),('bump',3,'NORMAL'),('occlusion',1,'AMBIENT_OCCLUSION')]:
            out(custom(code.replace('RESULT',expr),data,n),prop)
    elif name=='M_Fittings':
        m.set_editor_property('two_sided',True)
        m.set_editor_property('tangent_space_normal',False)
        data={'Color':node('VertexColor'),'World':node('WorldPosition'),'NormalWS':node('VertexNormalWS'),
              'ViewDir':node('CameraVectorWS'),'UV':node('TextureCoordinate'),
              'Surface':node('TextureCoordinate',coordinate_index=1),'Glow':scalar('Glow'),
              'Scan':node('TextureObject',texture=lib.load_asset('/Game/Finish/Textures/T_steel_wear'),sampler_type=u.MaterialSamplerType.SAMPLERTYPE_MASKS)}
        loc=node('TransformPosition',transform_source_type=u.MaterialPositionTransformSource.TRANSFORMPOSSOURCE_WORLD,transform_type=u.MaterialPositionTransformSource.TRANSFORMPOSSOURCE_LOCAL)
        wire(data['World'],loc)
        data['Local']=loc
        source=(shaders/'Fittings.ush').read_text('utf8')
        for expr,n,prop in [('paint',3,'BASE_COLOR'),('bump',3,'NORMAL'),('rough',1,'ROUGHNESS'),
                            ('metal',1,'METALLIC'),('lit',3,'EMISSIVE_COLOR')]:
            out(custom(source.replace('RESULT',expr),data,n),prop)
    elif name=='M_Service':
        m.set_editor_property('tangent_space_normal',False)
        import runpy
        runpy.run_path(str(root/'Tools/Finish/Import.py'),init_globals={'selected_assets':{'T_shop_names'}})
        def surface(key):
            asset=lib.load_asset('/Game/Finish/Textures/T_'+key)
            assert asset,key
            # One shared 1024 px mask. The custom UV atlas cannot advertise
            # per-glyph density to the texture streaming estimator.
            if key=='shop_names' and not asset.get_editor_property('never_stream'):
                asset.set_editor_property('never_stream',True)
                assert lib.save_loaded_asset(asset,False)
            return node('TextureObject',texture=asset,sampler_type=u.MaterialSamplerType.SAMPLERTYPE_MASKS)
        # A detached assembly retains its original building-local vertices.
        # Use these coordinates for finishes spanning several physical bays.
        local=node('TransformPosition',transform_source_type=u.MaterialPositionTransformSource.TRANSFORMPOSSOURCE_WORLD,transform_type=u.MaterialPositionTransformSource.TRANSFORMPOSSOURCE_LOCAL)
        wire(node('WorldPosition'),local)
        data={'Local':local,'UV':node('TextureCoordinate'),'Panel':node('TextureCoordinate',coordinate_index=1),
              'Facade':node('TextureCoordinate',coordinate_index=2),
              'NormalWS':node('VertexNormalWS'),'ViewDir':node('CameraVectorWS'),
              'Kind':scalar('Kind'),'Power':scalar('Power',1.),
              'Scan':surface('mineral'),'Alloy':surface('steel_wear'),'Signs':surface('shop_names')}
        source=(shaders/'Service.ush').read_text('utf8')
        for expr,n,prop in [('color',3,'BASE_COLOR'),('bump',3,'NORMAL'),('rough',1,'ROUGHNESS'),
                            ('metal',1,'METALLIC'),('specular',1,'SPECULAR'),('lit',3,'EMISSIVE_COLOR')]:
            out(custom(source.replace('RESULT',expr),data,n),prop)
    elif name in ('M_Dust','M_MasonryPlume'):
        # The deck-contact Niagara emitter and the larger entrained rolls
        # sample the same density field and translucent lighting volume.
        spray=name=='M_MasonryPlume'
        m.set_editor_property('blend_mode',u.BlendMode.BLEND_TRANSLUCENT)
        m.set_editor_property('two_sided',True)
        m.set_editor_property('shading_model',u.MaterialShadingModel.MSM_DEFAULT_LIT)
        m.set_editor_property('translucency_lighting_mode',u.TranslucencyLightingMode.TLM_VOLUMETRIC_NON_DIRECTIONAL)
        if spray:
            m.set_editor_property('used_with_niagara_sprites',True)
        data={'UV':node('TextureCoordinate'),'Age':node('ParticleRelativeTime') if spray else scalar('Age'),
              'Scan':node('TextureObject',texture=lib.load_asset('/Game/Finish/Textures/T_mineral'),sampler_type=u.MaterialSamplerType.SAMPLERTYPE_MASKS)}
        data['Tint']=vector('Tint',(.43,.38,.32,1) if spray else (.25,.225,.20,1))
        data.update(Kind=scalar('Kind'),Density=scalar('Density',.46 if spray else .73),
                    Variation=op('Multiply',node('ParticleRandom'),node('Constant',r=91.)) if spray else scalar('Variation'))
        plume=custom((shaders/'Dust.ush').read_text('utf8'),data,4)
        rgb=node('ComponentMask',r=True,g=True,b=True,a=False)
        falloff=node('ComponentMask',r=False,g=False,b=False,a=True)
        wire(plume,rgb)
        wire(plume,falloff)
        # Propellant incandescence is emissive. Concrete, dirt, soot and
        # exhaust receive the sun, skylight and nearby explosion lights.
        fire=custom('return 1.-step(.5,abs(Kind-1.));',{'Kind':data['Kind']},1)
        out(op('Multiply',rgb,op('Subtract',node('Constant',r=1.),fire)),'BASE_COLOR')
        out(op('Multiply',rgb,fire),'EMISSIVE_COLOR')
        fade=node('DepthFade',fade_distance_default=68. if spray else 138.)
        wire(falloff,fade,'Opacity')
        out(fade,'OPACITY')
    elif name=='M_Arc':
        m.set_editor_property('shading_model',u.MaterialShadingModel.MSM_UNLIT)
        out(vector('Spark',(35,6,.45,1)),'EMISSIVE_COLOR')
    else:
        paving=name=='M_Paving'
        armor=name=='M_Armor'
        world=node('WorldPosition')
        base=vector('Albedo',(.28,.30,.34,1))
        if paving:
            base=node('TextureSampleParameter2D',parameter_name='Paving',texture=lib.load_asset('/Game/Canton/Textures/T_Apron'))
            m.set_editor_property('blend_mode',u.BlendMode.BLEND_MASKED)
            # Share the street footprint between the depth pass and all BRDF channels.
            # The original apron texture contains transparent parcels south of the plaza.
            avenue=(shaders/'Avenue.ush').read_text('utf8')
            footprint,detail=avenue.split('// AVENUE_SURFACE')
            assert detail.strip()
            cover=custom(footprint+'\nreturn avCover;',{'World':world},1)
            opacity=node('Max')
            wire(base,opacity,'A','A')
            wire(cover,opacity,'B')
            out(opacity,'OPACITY_MASK')
        m.set_editor_property('two_sided',not armor)
        data={'Base':base,'Rough':scalar('Roughness',.42)}
        metal=scalar('Metallic',.15)
        mask=u.MaterialSamplerType.SAMPLERTYPE_MASKS
        if armor:
            data['Metal']=metal
            local=node('TransformPosition',transform_source_type=u.MaterialPositionTransformSource.TRANSFORMPOSSOURCE_WORLD,transform_type=u.MaterialPositionTransformSource.TRANSFORMPOSSOURCE_LOCAL)
            wire(world,local)
            data['Local']=local
            data['Channels']=node('TextureCoordinate',coordinate_index=1)
            data['World']=world
            data['NormalWS']=node('VertexNormalWS')
            data['ViewDir']=node('CameraVectorWS')
            m.set_editor_property('tangent_space_normal',False)
            data['Grain']=node('TextureSample',texture=lib.load_asset('/Game/Finish/Textures/T_steel_wear'),sampler_type=mask)
            data['Detail']=node('TextureSample',texture=lib.load_asset('/Game/Finish/Textures/T_steel_wear'),sampler_type=mask)
            wire(op('Multiply',node('TextureCoordinate'),node('Constant',r=6.73)),data['Detail'],'Coordinates')
            data['ThermalSite']=vector('ThermalSite')
            data['ThermalState']=vector('ThermalState')
            vertex={key:data[key] for key in ('Local','ThermalSite','ThermalState')}
            out(custom((shaders/'ThermalSag.ush').read_text('utf8'),vertex,3),'WORLD_POSITION_OFFSET')
            for i in range(4):
                param=vector('Mark'+str(i))
                four=node('AppendVector')
                wire(param,four,'A')
                wire(param,four,'B','A')
                data['Mark'+str(i)]=four
        else:
            data['World']=world
            data['NormalWS']=node('VertexNormalWS')
            data['ViewDir']=node('CameraVectorWS')
            data['Eye']=node('CameraPositionWS')
            data['Glazing']=scalar('Glazing')
            data['FloorHeight']=scalar('FloorHeight')
            data['FloorBase']=scalar('FloorBase')
            data['BayWidth']=scalar('BayWidth')
            data['ObjectOrigin']=node('ObjectPositionWS')
            data['Excavated']=scalar('Excavated')
            data['Time']=node('Time')
            data['River']=scalar('River')
            data['Foliage']=scalar('Foliage')
            m.set_editor_property('tangent_space_normal',False)
            scan='paving' if paving else 'steel_wear' if name=='M_SteelCut' else 'mineral'
            data['Scan']=node('TextureObject',texture=lib.load_asset('/Game/Finish/Textures/T_'+scan),sampler_type=mask)
            if name=='M_Granite':
                data['RockMap']=node('TextureObject',texture=lib.load_asset('/Game/Finish/Textures/T_strata'),sampler_type=mask)
                data['RockDetail']=node('TextureObject',texture=lib.load_asset('/Game/Finish/Textures/T_strata_normal'),sampler_type=u.MaterialSamplerType.SAMPLERTYPE_NORMAL)
        source=(shaders/('Armor.ush' if armor else 'Street.ush')).read_text('utf8')
        if paving:
            # Put the new substrates below the same rain film as the older square.
            anchor='// Water collects on shallow, upward-facing paving.'
            assert source.count(anchor)==1
            source=source.replace(anchor,avenue+'\n'+anchor)
            outside=node('OneMinus')
            wire(cover,outside)
            metal=op('Multiply',metal,outside)
        if name=='M_Granite':
            source=source.replace('// STRATA_INSERT',(shaders/'Strata.ush').read_text('utf8'))
        def channel(expr,n): return custom(source.replace('RESULT',expr),data,n)
        out(channel('paint' if armor else 'color',3),'BASE_COLOR')
        out(channel('rough',1),'ROUGHNESS')
        out(channel('metal',1) if armor else metal,'METALLIC')
        if armor:
            out(channel('bump',3),'NORMAL')
            out(channel('cavity',1),'AMBIENT_OCCLUSION')
        else: out(channel('bump',3),'NORMAL')
        emission=op('Multiply',vector('LightColor'),scalar('Radiance'))
        out(op('Add',emission,channel('lit',3)),'EMISSIVE_COLOR')
    mat.layout_material_expressions(m)
    mat.recompile_material(m)
    assert lib.save_loaded_asset(m,False),name
    if name=='M_Dust':
        import runpy
        fx=runpy.run_path(str(root/'Tools/Finish/CombatFx.py'))
        fx['particle_system'](make('M_MasonryPlume'),powder=True)
    return m

def apply():
    make('M_Rain')
    armor=make('M_Armor')
    street=make('M_Street')
    granite=make('M_Granite')
    paving=make('M_Paving')
    make('M_Arc')
    make('M_Fittings')
    make('M_Dust')
    for path in lib.list_assets('/Game/ZH01/Materials')+lib.list_assets('/Game/Canton/Materials'):
        name=path.split('.')[-1]
        if not name.startswith('MI_'):continue
        inst=lib.load_asset(path)
        if name.startswith('MI_ZH_'):parent=armor
        elif name=='MI_GZ_037':parent=paving
        elif name=='MI_GZ_029':parent=granite
        elif name in ('MI_GZ_003','MI_GZ_006','MI_GZ_008','MI_GZ_011','MI_GZ_012'):
            mat.set_material_instance_scalar_parameter_value(inst,'Radiance',.58 if name in ('MI_GZ_008','MI_GZ_006') else .22)
            mat.update_material_instance(inst)
            lib.save_loaded_asset(inst,False)
            continue
        else:parent=street
        params={k:mat.get_material_instance_scalar_parameter_value(inst,k) for k in ('Metallic','Roughness','Radiance')}
        colors={k:mat.get_material_instance_vector_parameter_value(inst,k) for k in ('Albedo','LightColor') if k!='Albedo' or parent!=paving}
        mat.set_material_instance_parent(inst,parent)
        for k,v in params.items(): mat.set_material_instance_scalar_parameter_value(inst,k,v)
        for k,v in colors.items(): mat.set_material_instance_vector_parameter_value(inst,k,v)
        if name in ('MI_GZ_014','MI_GZ_041'): mat.set_material_instance_scalar_parameter_value(inst,'River',1)
        if name in ('MI_GZ_032','MI_GZ_033'): mat.set_material_instance_scalar_parameter_value(inst,'Foliage',1)
        if parent==street:
            # Steel supports and individual glass panels have no interior.
            # Write 0 as well to clear a stale override from an earlier run.
            glazing=name in ('MI_GZ_004','MI_GZ_035','MI_GZ_039','MI_GZ_046')
            mat.set_material_instance_scalar_parameter_value(inst,'Glazing',float(glazing))
        mat.update_material_instance(inst)
        lib.save_loaded_asset(inst,False)
    make('M_Service')
    make('M_SteelCut')
    print('FINISH PBR SAVED')
if __name__=='__main__':apply()
