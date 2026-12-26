"""Check custom vertex and pixel programs before Unreal imports them."""
from pathlib import Path
from subprocess import run
import argparse
import ast
import shutil
import sys

here = Path(__file__).resolve().parent
shaders = here.parents[1] / 'SourceArt/Finish/Shaders'
common = 'float3 World, float3 NormalWS, float3 Base, float Rough'
cases = {
    'Dust': ('float2 UV,float Age,float3 Tint,float Kind,float Density,float Variation', {'': 4}),
    'Service': ('float2 UV,float2 Panel,float3 NormalWS,float3 ViewDir,float Kind,float Power',
                {'color':3,'bump':3,'lit':3,'rough':1,'metal':1}),
    'Armor': (common + ', float Metal, float3 Local, float2 Channels, float3 Grain,'
              'float4 Mark0,float4 Mark1,float4 Mark2,float4 Mark3,float3 ViewDir,float3 Detail,'
              'float3 ThermalSite,float3 ThermalState',
              {'paint': 3, 'bump': 3, 'cavity': 1, 'metal': 1, 'rough': 1, 'lit': 3}),
    'ThermalSag': ('float3 Local,float3 ThermalSite,float3 ThermalState', {'': 3}),
    'Magma': ('float3 World,float3 NormalWS,float Seconds,float4 Splash0,float4 Splash1',
              {'rock': 3, 'bump': 3, 'rough': 1, 'lit': 3}),
    'Fittings': ('float3 World,float3 Local,float3 NormalWS,float3 ViewDir,float3 Color,'
                 'float2 UV,float2 Surface,float Glow',
                 {'paint': 3, 'bump': 3, 'metal': 1, 'rough': 1, 'lit': 3}),
    'Street': (common + ', float3 ViewDir,float3 Eye,float3 ObjectOrigin,float Glazing,'
               'float FloorHeight,float BayWidth,float FloorBase,float River,'
               'float Foliage,float Excavated,float Time',
               {'color': 3, 'bump': 3, 'lit': 3, 'rough': 1}),
    'Rain': ('float2 ScreenUV,float2 ViewSize,float3 SceneRGB,float Clock,float DepthCm', {'': 3}),
}

def check(dxc, output, fxc=None):
    ast.parse((here / 'Materials.py').read_text('utf8'))
    ast.parse((here.parent / 'Pearl/Magma.py').read_text('utf8'))
    output.mkdir(parents=True, exist_ok=True)
    for name, (signature, channels) in cases.items():
        source = (shaders / (name + '.ush')).read_text('utf8')
        if name=='Street':
            source=source.replace('// STRATA_INSERT',(shaders/'Strata.ush').read_text('utf8'))
        pins = signature.split(',')
        inputs = ', '.join(pin.strip() + ' : TEXCOORD' + str(i) for i, pin in enumerate(pins))
        for result, size in channels.items():
            program = output / (name + (f'_{result}' if result else '') + '.hlsl')
            body = source.replace('RESULT', result)
            stage = 'vs' if name == 'ThermalSag' else 'ps'
            entry = f'float{size} main({inputs}) : SV_Target {{\n{body}\n}}\n'
            if stage == 'vs':
                args = ', '.join(pin.split()[-1] for pin in pins)
                entry = (f'float{size} offset({signature}) {{\n{body}\n}}\n'
                         f'float4 main({inputs}) : SV_Position {{return float4(offset({args}),1.);}}\n')
            program.write_text(
                'Texture2D Scan; SamplerState ScanSampler;\n'
                'Texture2D Alloy,RockMap,RockDetail; SamplerState AlloySampler,RockMapSampler,RockDetailSampler;\n'
                '#define Texture2DSample(a,b,c) a.Sample(b,c)\n'
                + entry, encoding='utf8')
            run([dxc, '-T', stage + '_6_0', '-WX', '-Fo', str(program.with_suffix('.dxil')),
                 str(program)], check=True)
            if fxc:
                run([fxc, '/nologo', '/T', stage + '_5_0', '/WX', '/Fo',
                     str(program.with_suffix('.cso')), str(program)], check=True)
            print('PASS', program.stem, 'SM6 + SM5' if fxc else 'SM6')

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, help='Directory for verification artifacts')
    parser.add_argument('--dxc', default=shutil.which('dxc'))
    parser.add_argument('--fxc', help='Also check SM5 with Windows SDK fxc.exe.')
    args = parser.parse_args()
    if not args.dxc:
        sys.exit('Specify the Windows SDK dxc.exe with --dxc.')
    check(args.dxc, args.output, args.fxc)
