"""离线检查南街地块、楼间净距和旧模型穿插。不代替实机碰撞、破拆及画面验证。"""
from pathlib import Path
import math
import re
import struct
import numpy as np
from AvenueKeep import ARENA, TARGET
from Clearance import old, scene, meshes, triangles, overlap


def parcels():
    header = Path(__file__).resolve().parents[2] / 'Source/MechaMayhem/CantonStreetLots.h'
    text = header.read_text('utf8')
    rules = re.findall(r'\{\s*(-?\d+),\s*(\d+),\s*(\d+),\s*(-?\d+),\s*(true|false),\s*EUse::(\w+)\}', text)
    dimensions = re.findall(r'return Wide\?([.\d]+):([.\d]+);', text)
    assert len(dimensions) == 2, '重新核对地块宽度与进深'
    assert len(rules) == 12 and len({r[-1] for r in rules}) >= 4
    result = {}
    fronts = {-1: [], 1: []}
    for sx, sy, floors, direction, wide, use in rules:
        x, y, facing = int(sx)/100., int(sy)/100., int(direction)
        width, depth = (float(pair[0 if wide == 'true' else 1])/100. for pair in dimensions)
        # 50 cm 地台、雨棚和西坡入口台阶。仅原有贴地铺路允许埋在新地台下。
        extension = max(2.2, 3.6 if x < -74 else 0.)
        edge, rear = y + facing*extension, y - facing*(depth+.5)
        fronts[facing].append(edge)
        high_x = x + width*.5 + .5
        grade = -2.416 * min(1., max(0., (-74.-high_x)/18.))
        low = np.array([x-width*.5-.5, min(edge, rear), grade+.24])
        high = np.array([high_x, max(edge, rear), grade+3.6*int(floors)+3.3])
        assert ARENA['west'] < low[0] < high[0] < ARENA['east']
        assert ARENA['north'] < low[1] < high[1] < ARENA['south']
        key = (x, y, use)
        for other, (a, b) in result.items():
            assert not (np.minimum(high, b) > np.maximum(low, a)).all(), (key, other)
        result[key] = low, high
    clear = min(fronts[-1]) - max(fronts[1])
    assert clear >= 48., '东西通道净距被侵占'
    print('Avenue parcels', len(result), 'conservative clear width', round(clear, 2), 'm')
    return result


def inspect():
    lots = parcels()
    # 旧池水面在 Shot2 命中处以北 21.4 m。按实测最大坑口半径 33 m
    # 查完整外包框，连同人行道和灯带下缘都不能残留静态浮板。
    median = np.array([2.09429, 314.50125])
    clearance = dict(lots)
    clearance['Median'] = np.r_[median-33., -3.], np.r_[median+33., 1.4]
    clearance['OriginalBasin'] = np.array([-24.1, 245.1, -.08]), np.array([22.3, 294., 1.25])
    # 两端街口和主车道不能留有旧高架铺路或与地形分离的路心灯带。
    clearance['Carriageways'] = np.array([-94., 310., -7.]), np.array([94., 346., 1.4])
    clearance['Walkways'] = np.array([-89., 300., -7.]), np.array([89., 356., 1.4])

    def check(name, world):
        lo, hi = world.min((0, 1)), world.max((0, 1))
        for parcel, (a, b) in clearance.items():
            if np.all(hi > a) and np.all(lo < b):
                contacts = overlap(world, a, b)
                assert not len(contacts), (name, parcel, len(contacts))

    data = TARGET.read_bytes()
    count, = struct.unpack_from('<i', data)
    lights = np.frombuffer(data, offset=4, count=count*4, dtype='<f4').reshape(count, 4)/100.
    for site, (lo, hi) in lots.items():
        xy = lights[:, :2]
        assert not np.any(np.all((xy > lo[:2]-.12) & (xy < hi[:2]+.12), 1)), site
    offset = 4 + count*16
    actors, = struct.unpack_from('<i', data, offset)
    offset += 4
    replaced = set()
    for _ in range(actors):
        tag, n = struct.unpack_from('<32si', data, offset)
        offset += 36
        name = tag.rstrip(bytes([0])).decode('ascii')
        assert name not in replaced
        replaced.add(name)
        faces = np.frombuffer(data, dtype='<f4', offset=offset, count=n*9).reshape(n, 3, 3)
        offset += 36*n
        assert (n == 0) == (name == 'SM_GZ073'), (name, n)
        if n:
            check(name, faces/100.)
    assert offset == len(data) and 'SM_GZ073' in replaced and actors == 14
    retired = {f'SM_GZ{i:03}' for i in scene['retire']} | {'SM_GZ113'}
    for package in ('Canton', 'Pearl', 'Ficus', 'Backshore'):
        for tag, (v, idx) in meshes(package):
            if tag in replaced or tag in retired or (package == 'Pearl' and tag in scene['replace']):
                continue
            if package == 'Canton':
                poses = [dict(xyz=old[tag]['xyz'], yaw=0, scale=[1, 1, 1])]
            else:
                poses = [r for r in scene['actors'] if r['mesh'] == tag]
            radius = np.linalg.norm(v, axis=1).max()
            for actor in poses:
                pos = np.asarray(actor['xyz'])
                if np.linalg.norm(pos[:2]-[0, -328]) > 130+radius*max(actor['scale']):
                    continue
                angle = math.radians(actor['yaw'])
                c, s = math.cos(angle), math.sin(angle)
                rot = np.array([[c, s, 0], [-s, c, 0], [0, 0, 1]])
                placed = ((v*actor['scale'])@rot+pos) * [1., -1., 1.]
                check(tag, placed[triangles(tag, v, idx)])
    print('FBX / retained geometry clear, lamp pairs', count, 'actor replacements', actors)


if __name__ == '__main__':
    inspect()
