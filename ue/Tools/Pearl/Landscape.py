"""UE 5.9 editor. 通过原生 Landscape 子系统写入和逐点回读围绕战斗区的高程。"""
from pathlib import Path
from array import array
import json
import unreal as u

project=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
src=project/'SourceArt/Pearl/Terrain'
dest='/Game/Pearl/Terrain'
lib=u.EditorAssetLibrary
mat=u.MaterialEditingLibrary
levels=u.get_editor_subsystem(u.LevelEditorSubsystem)
api=u.get_editor_subsystem(u.LandscapeEditorSubsystem)
editor=u.get_editor_subsystem(u.UnrealEditorSubsystem)
tiles=json.loads((src/'Tiles.json').read_text('utf8'))
layers=['PearlGrass','PearlGravel']

def terrain_material(refresh=False):
    path=dest+'/M_Riverside'
    exists=lib.does_asset_exist(path)
    if exists and not refresh:
        return lib.load_asset(path)
    scan=lib.load_asset('/Game/Finish/Textures/T_mineral')
    assert scan,'Import the mineral mask before creating the landscape material'
    code=(project/'SourceArt/Finish/Shaders/Riverside.ush').read_text('utf8')
    m=lib.load_asset(path) if exists else u.AssetToolsHelpers.get_asset_tools().create_asset('M_Riverside',dest,u.Material,u.MaterialFactoryNew())
    assert m
    mat.delete_all_material_expressions(m)
    def node(kind,**props):
        n=mat.create_material_expression(m,getattr(u,'MaterialExpression'+kind),-500,0)
        for k,v in props.items():n.set_editor_property(k,v)
        return n
    def wire(a,b,slot):
        assert mat.connect_material_expressions(a,'',b,slot),slot
    def color(r,g,b):return node('Constant3Vector',constant=u.LinearColor(r,g,b,1))
    def mix(a,b,factor):
        n=node('LinearInterpolate')
        wire(a,n,'A');wire(b,n,'B');wire(factor,n,'Alpha')
        return n
    def mask(name):
        w=node('LandscapeLayerWeight',parameter_name=name,const_base=u.Vector(0,0,0))
        wire(node('Constant',r=1.),w,'Layer')
        return w
    # 未绘制区同样显示草色，两个目标层可直接用 Landscape Paint 维护。
    grass=mix(color(.047,.072,.025),color(.103,.139,.039),mask(layers[0]))
    gravel=mask(layers[1])
    surface=mix(grass,color(.208,.182,.142),gravel)
    data={'Surface':surface,'Gravel':gravel,'GroundWS':node('WorldPosition'),
          'Patches':node('TextureObject',texture=scan,sampler_type=u.MaterialSamplerType.SAMPLERTYPE_MASKS)}
    for result,count,prop in [('albedo',3,'BASE_COLOR'),('rough',1,'ROUGHNESS'),('normalTS',3,'NORMAL')]:
        pins=[]
        for name in data:
            pin=u.CustomInput()
            pin.set_editor_property('input_name',name)
            pins.append(pin)
        shader=node('Custom',description='Pearl '+result,code=code.replace('RESULT',result),
                    output_type=getattr(u.CustomMaterialOutputType,'CMOT_FLOAT'+str(count)),inputs=pins)
        for name,expr in data.items():wire(expr,shader,name)
        assert mat.connect_material_property(shader,'',getattr(u.MaterialProperty,'MP_'+prop))
    mat.layout_material_expressions(m)
    mat.recompile_material(m)
    assert lib.save_loaded_asset(m,False)
    return m

def apply(check_only=False):
    assert editor.get_editor_world().get_path_name().startswith('/Game/Maps/Canton.')
    assert api,'本次会话需要完整 UE 编辑器的 LandscapeEditorSubsystem'
    report={}
    existing={a.get_actor_label():a for a in api.get_landscapes()}
    material=lib.load_asset(dest+'/M_Riverside') if check_only else terrain_material()
    assert material
    assert set(map(str,api.retrieve_target_layer_names_from_material(material)))==set(layers)
    infos={}
    for name in layers:
        path=dest+'/'+name+'_LayerInfo'
        if not lib.does_asset_exist(path):
            assert not check_only
            infos[name]=api.create_target_layer_info(name,dest)
            assert lib.save_loaded_asset(infos[name],False)
        else: infos[name]=lib.load_asset(path)
    for name,row in tiles.items():
        label='Pearl Landscape '+name
        a=existing.get(label)
        x,y=row['xy']
        nx,ny=row['components']
        w,h=row['size']
        step=row['step']
        sz=row['z_scale']
        raw=array('H',(src/(name+'.r16')).read_bytes())
        if a is None:
            assert not check_only,label
            a=api.create_landscape(u.Vector(x*100,y*100,0),u.Rotator(),u.Vector(step,step,sz),
                                   u.IntPoint(nx,ny),1,row['quads'],material,2)
            assert a,label
            a.set_actor_label(label)
            a.set_folder_path('Pearl/Landscape')
            for key,info in infos.items():a.set_target_layer_info(key,info)
            api.set_heightmap_data(a,'Layer',[(r-32768)*sz/128 for r in raw])
        res=api.get_landscape_resolution(a)
        assert (res.x,res.y)==(w,h),(res,w,h)
        pos=a.get_actor_location()
        assert abs(pos.x-(x-nx*128)*100)<.1 and abs(pos.y-(y-ny*128)*100)<.1
        for key in layers:assert a.get_target_layer_info(key),key
        heights=api.get_heightmap_data(a,'Layer')
        assert len(heights)==len(raw)==w*h
        err=max(abs(v-(r-32768)*sz/128) for v,r in zip(heights,raw))
        # 既有关卡若经过雕刻，不静默重刷人工修改。
        assert err<.05,(label,err,'高度与源不同，请核对手工雕刻')
        merged=api.get_heightmap_data(a,'')
        merged_err=max(abs(v-(r-32768)*sz/128) for v,r in zip(merged,raw))
        assert len(merged)==w*h and merged_err<.25,(label,merged_err)
        report[name]=dict(size=[w,h],error_cm=err,merged_error_cm=merged_err,paint=layers,actor=a.get_path_name())
        print('PEARL LANDSCAPE',name,w,h,err,merged_err)
    return report

if __name__=='__main__':
    print('PEARL TERRAIN PROBE',apply())


