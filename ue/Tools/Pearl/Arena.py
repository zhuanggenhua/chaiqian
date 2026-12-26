"""从广州关卡的米制参数生成 UE 厘米常量。--verify 用于构建前检查。"""
import argparse
import json
from pathlib import Path

project = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=project/'SourceArt/Pearl/canton-arena.json')
parser.add_argument('--verify', action='store_true')
args = parser.parse_args()
data = json.loads(args.source.read_text(encoding='utf-8'))
names = ('west', 'east', 'north', 'south', 'lava')
if not all(type(data[k]) is int for k in names) or data['lava'] >= 0:
    raise ValueError('战场范围须以整数米填写，岩浆底面须在零标高以下')
for width in (data['east'] - data['west'], data['south'] - data['north'], -data['lava']):
    if width <= 0 or width % 32:
        raise ValueError('地形必须由完整的 32 米块构成')
target = project / 'Source/MechaMayhem/CantonArena.h'
content = """#pragma once

// 由 Tools/Pearl/Arena.py 从 SourceArt/Pearl/canton-arena.json 生成，单位厘米。
namespace CantonArena
{
"""
for k in names:
    content += f'    constexpr int32 {k.title()} = {data[k]*100};\n'
content += """    inline double Margin(const FVector& P)
    {
        return FMath::Min(FMath::Min(P.X-West,East-P.X), FMath::Min(P.Y-North,South-P.Y));
    }
    inline bool Inside(const FVector& P) { return Margin(P)>=0 && P.Z>Lava; }
}
"""
if args.verify:
    if target.read_text('utf-8') != content:
        raise SystemExit('广州战场参数过期，请先运行 Tools/Pearl/Arena.py')
else:
    target.write_text(content, encoding='utf-8')
print('Canton arena', {k: data[k] for k in names})
