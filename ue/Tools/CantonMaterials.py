"""Generate shared master graphs and source material instances in Unreal."""
import unreal as u
import json
from pathlib import Path
ROOT=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
SRC=ROOT/'SourceArt'/'Canton'
LIB=u.EditorAssetLibrary
DEST='/Game/Canton/Materials'
MAT=u.MaterialEditingLibrary
tools=u.AssetToolsHelpers.get_asset_tools()
palette=json.loads((SRC/'Palette.json').read_text('utf8'))
rows=json.loads((SRC/'Placement.json').read_text('utf8'))

def asset(name,typ,factory):
    path=DEST+'/'+name
    return LIB.load_asset(path) if LIB.does_asset_exist(path) else tools.create_asset(name,DEST,typ,factory())

def color(seq):
    return u.LinearColor(*seq[:3],1.0)

def master(kind):
    mat=asset('M_'+kind,u.Material,u.MaterialFactoryNew)
    MAT.delete_all_material_expressions(mat)
    mat.set_editor_property('two_sided',True)
    def node(t,x,y,**values):
        n=MAT.create_material_expression(mat,getattr(u,'MaterialExpression'+t),x,y)
        for k,v in values.items(): n.set_editor_property(k,v)
        return n
    def link(a,b,slot='',out=''):
        if not MAT.connect_material_expressions(a,out,b,slot): raise RuntimeError(str((a,b,slot,out)))
    def output(a,key):
        if not MAT.connect_material_property(a,'',getattr(u.MaterialProperty,'MP_'+key)): raise RuntimeError(key)
    def scalar(name,y,value,x=-400):
        return node('ScalarParameter',x,y,parameter_name=name,default_value=value)
    if kind=='Apron':
        base=node('TextureSampleParameter2D',-540,-400,parameter_name='Paving',texture=LIB.load_asset('/Game/Canton/Textures/T_Apron'))
    else:
        base=node('VectorParameter',-540,-400,parameter_name='Albedo',default_value=color([.3,.3,.3]))
    if kind=='Apron':
        mat.set_editor_property('blend_mode',u.BlendMode.BLEND_MASKED)
        assert MAT.connect_material_property(base,'A',u.MaterialProperty.MP_OPACITY_MASK)
    output(base,'BASE_COLOR')
    output(scalar('Metallic',-75,0.1),'METALLIC')
    output(scalar('Roughness',95,.48),'ROUGHNESS')
    if kind=='Lantern':
        z=node('ComponentMask',-2150,450,r=False,g=False,b=True,a=False)
        link(node('WorldPosition',-2400,450),z)
        height=node('Multiply',-1940,450,const_b=1/45000.)
        link(z,height,'A')
        ramp=palette['GZ_011']['ramp']
        glow=node('Constant3Vector',-2040,780,constant=color(ramp[0][1]))
        for idx,((lo,_),(hi,tint)) in enumerate(zip(ramp,ramp[1:])):
            x=-1880+idx*213
            weight=node('SmoothStep',x,1240+idx*150,const_min=lo,const_max=hi)
            link(height,weight,'Value')
            lerp=node('LinearInterpolate',x,710+idx*28)
            link(glow,lerp,'A')
            link(node('Constant3Vector',x-20,950+idx*28,constant=color(tint)),lerp,'B')
            link(weight,lerp,'Alpha')
            glow=lerp
    else:
        glow=node('VectorParameter',-740,400,parameter_name='LightColor',default_value=color([0,0,0]))
    gain=node('Multiply',-240,405)
    link(glow,gain,'A')
    link(scalar('Radiance',640,0,-620),gain,'B')
    output(gain,'EMISSIVE_COLOR')
    MAT.layout_material_expressions(mat)
    MAT.recompile_material(mat)
    LIB.save_loaded_asset(mat,False)
    return mat

def create():
    parents={k:master(k) for k in ['Surface','Apron','Lantern']}
    used={r['mats'][0] for r in rows.values()}
    for key in sorted(used):
        p=palette[key]
        kind='Lantern' if p['gradient'] else ('Apron' if p['texture'] else 'Surface')
        inst=asset('MI_'+key,u.MaterialInstanceConstant,u.MaterialInstanceConstantFactoryNew)
        MAT.set_material_instance_parent(inst,parents[kind])
        if not p['texture']: MAT.set_material_instance_vector_parameter_value(inst,'Albedo',color(p['base']))
        if not p['gradient']: MAT.set_material_instance_vector_parameter_value(inst,'LightColor',color(p['emit']))
        for name,value in [('Roughness',p['rough']),('Metallic',p['metal']),('Radiance',p['strength']*(.09 if p['gradient'] else .24))]:
            MAT.set_material_instance_scalar_parameter_value(inst,name,value)
        MAT.update_material_instance(inst)
        LIB.save_loaded_asset(inst,False)
    print('CANTON PBR',len(used))
if __name__=='__main__': create()
