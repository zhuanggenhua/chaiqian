"""烘焙城区独立路灯及南街保留面。运行后可用 --verify 对比 FBX 和磁盘数据。"""
from pathlib import Path
import argparse
import json
import re
import struct
import numpy as np
from Clearance import meshes, triangles, old, scene

ROOT = Path(__file__).resolve().parents[2]
TARGET = ROOT / 'Content/Fabrication/AvenueKeep.bin'
ARENA = json.loads((ROOT / 'SourceArt/Pearl/canton-arena.json').read_text('utf8'))
# 灯芯、铁杆及 512 m 战场内的配对数。退役的 Canton actor 必须取 Pearl 的现用网格。
PAIRS = [(81, 83, 58), (117, 118, 29), (99, 101, 14), (131, 133, 22), (148, 150, 21)]
SLOTS = {73, 82, 88, 93} | {k for a, b, _ in PAIRS for k in (a, b)}


class Parts:
    def __init__(self, tag, xyz, faces):
        self.tag = tag
        self.cells = xyz.reshape(-1, 8, 3)
        self.mid = self.cells.mean(1)
        self.size = np.ptp(self.cells, axis=1)
        self.removed = np.zeros(len(self.cells), dtype=bool)
        # 每件原始模型是带独立 8 顶点的闭合六面体，按整件裁切，避免穿孔。
        self.owner = faces[:, 0] // 8
        assert np.all(faces // 8 == self.owner[:, None]), tag
        assert np.all(np.bincount(self.owner, minlength=len(self.cells)) == 12), tag
        self.tris = xyz[faces]
        a, b, c = self.tris.transpose(1, 0, 2)
        outward = np.einsum('ij,ij->i', np.cross(c-a, b-a), a-self.mid[self.owner])
        assert np.all(outward > 0), (tag, 'UE 反射后绕序不符')

    def matching(self, width, height=None):
        x, y, _ = self.mid.T
        inside = ((x >= ARENA['west']) & (x <= ARENA['east']) &
                  (y >= ARENA['north']) & (y <= ARENA['south']))
        size = np.all(abs(self.size[:, :2] - width) < .001, axis=1)
        z = self.size[:, 2]
        return np.flatnonzero(inside & size & ((z > 3) if height is None else (abs(z-height) < .001)))

    def cut(self, x0, x1, y0, y1, count):
        x, y, _ = self.mid.T
        region = (x > x0) & (x < x1) & (y > y0) & (y < y1)
        assert region.sum() == count and not (self.removed & region).any(), self.tag
        self.removed |= region


def load_parts():
    parts = {}
    for package in ('Canton', 'Pearl'):
        for tag, (verts, indices) in meshes(package):
            if package == 'Pearl' and not tag.startswith('SM_PR_Legacy'):
                continue
            key = int(tag[-3:])
            if key not in SLOTS or (key in scene['retire']) != (package == 'Pearl'):
                continue
            if package == 'Pearl':
                actor, = [r for r in scene['actors'] if r['mesh'] == tag]
                assert actor['yaw'] == 0 and actor['scale'] == [1, 1, 1]
                assert scene['meshes'][tag]['slots'] == [f'Old{key:03}']
                assert scene['materials'][f'Old{key:03}'] == dict(legacy=key)
            else:
                actor = old[tag]
                assert len(actor['mats']) == 1
            # 反射 Blender Y 轴，同时把三角绕序转为 UE 的 Cross(C-A,B-A)。
            world = (verts + actor['xyz']) * [1., -1., 1.]
            assert key not in parts
            parts[key] = Parts(tag, world, triangles(tag, verts, indices))
    assert set(parts) == SLOTS
    return parts


def bake():
    parts = load_parts()
    lights = []
    for key, iron, expected in PAIRS:
        heads, poles = parts[key], parts[iron]
        caps = heads.matching(.23, 1.37)
        rods = poles.matching(.17)
        assert len(caps) == len(rods) == expected, (key, iron)
        for rod in rods:
            x, y, _ = poles.mid[rod]
            cap, = caps[np.linalg.norm(heads.mid[caps, :2] - [x, y], axis=1) < .001]
            assert not heads.removed[cap]
            bottom = poles.cells[rod, :, 2].min()
            top = heads.cells[cap, :, 2].max()
            assert abs(top - poles.cells[rod, :, 2].max() - .045) < .001
            lights.append([x, y, bottom, top-bottom])
            heads.removed[cap] = poles.removed[rod] = True

    # 水面原是悬在地表上方的独立闭合薄盒。池底原色已在可挖地表内。
    # 在旧模型中连同独立两列围边和灯带一并退役，避免开挖后挂空。
    basin = parts[73]
    assert basin.cells.shape == (1, 8, 3) and old[basin.tag]['mats'] == ['GZ_019']
    assert np.allclose(basin.cells[0].min(0), [-17.9, 245.1, .003], rtol=0, atol=.001)
    assert np.allclose(basin.cells[0].max(0), [16.1, 293.1, .085], rtol=0, atol=.001)
    basin.removed[0] = True
    for key in (82, 93):
        parts[key].cut(-28, 28, 244, 295, 64)
        # 移除弧墙与一一对应的嵌灯。
        parts[key].cut(-20, 32, 297, 366, 420)
    # 北侧步行道上原有的架高金属顶盖包含灯条、底座和十片屋面。
    for key, count in ((81, 2), (83, 1), (88, 10)):
        parts[key].cut(-60, -34, 290, 306, count)

    # 两条支路原本架在固定 +2 cm 高程，无法随坡面和挖坑变形。
    # 用 FBX 两端中点、宽度、厚度确认身份，不依赖不稳定的导出顺序。
    surf = (ROOT / 'SourceArt/Finish/Shaders/Avenue.ush').read_text('utf8')
    for side in ('West', 'East'):
        coord = re.search(r'\bav' + side + r'\s*=\s*float4\(([^)]+)\)', surf)[1]
        ends = np.fromstring(coord, sep=',').reshape(2, 2)
        center = ends.mean(axis=0)
        # 铺路和发光中心线分属两个 actor，都已改由地表着色器覆盖。
        for key, half, depth, top in ((83, 12., .34, .02), (93, .175, .09, .089)):
            road = parts[key]
            idx, = np.flatnonzero(np.linalg.norm(road.mid[:, :2]-center, axis=1) < .001)
            bottom = road.cells[idx, :4, :2]
            distances = np.linalg.norm(bottom[:, None, :]-ends[None, :, :], axis=2)
            assert not road.removed[idx] and np.all(abs(distances.min(axis=1)-half) < .001)
            for end, midpoint in enumerate(ends):
                edge = bottom[distances[:, end] < half+.01]
                assert len(edge) == 2 and np.linalg.norm(edge.mean(0)-midpoint) < .001
            assert abs(road.size[idx, 2]-depth) < .001 and abs(road.cells[idx, :, 2].max()-top) < .001
            road.removed[idx] = True

    lamps = np.asarray(np.asarray(lights)*100., dtype='<f4')
    output = bytearray(struct.pack('<i', len(lamps)))
    output.extend(lamps.tobytes())
    output.extend(struct.pack('<i', len(parts)))
    retained = 0
    for key in sorted(parts):
        part = parts[key]
        tag = part.tag.encode('ascii')
        assert len(tag) < 32 and part.removed.any()
        keep = part.tris[~part.removed[part.owner]] * 100.
        assert (len(keep) == 0) == (key == 73) and np.isfinite(keep).all()
        xyz = keep.astype('<f4')
        assert not len(keep) or np.max(abs(xyz-keep)) < .02
        output.extend(struct.pack('<32si', tag, len(xyz)))
        output.extend(xyz.tobytes())
        retained += len(xyz)
        print(part.tag, 'kept triangles', len(xyz), 'removed parts', part.removed.sum())
    print('Lamp pairs', len(lamps), 'actors', len(parts), 'kept', retained, 'bytes', len(output))
    return output


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verify', action='store_true')
    args = parser.parse_args()
    payload = bake()
    if not args.verify:
        TARGET.write_bytes(payload)
    assert TARGET.read_bytes() == payload, 'AvenueKeep.bin 与源 FBX 不一致'
