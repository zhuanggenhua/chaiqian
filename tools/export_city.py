"""Bake the in-repo South Street meshes for the orbit camera.

python tools/export_city.py --godot <Godot 4.6.1 executable>
Requires NumPy. No UE project, Blender installation or network access.
"""
import argparse
import json
import math
from pathlib import Path
import random
import struct
import subprocess
import tempfile
import zlib

import numpy as np


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'three/gz-lab'
PROJECT = ROOT / 'godot'
RNG = random.Random(4821)


def pearl():
    """Decode the survey just like three/src/pearl-survey.js and pearl.js."""
    raw = zlib.decompress((SOURCE / 'pearl.bin').read_bytes())
    length, = struct.unpack_from('<I', raw)
    meta = json.loads(raw[4:4 + length])
    assert meta['version'] == 1
    data = memoryview(raw)[4 + length:]
    for row in meta['meshes']:
        name = row['name'].removeprefix('SM_PR_')
        if not name.startswith(('Quarter', 'CBD', 'GuangzhouDeck')):
            continue
        n = row['n']
        xyz = np.frombuffer(data, '<i4', n * 3, row['xyz']).reshape(3, n).T * .001
        index = np.frombuffer(data, '<u2' if n <= 65535 else '<u4',
                              row['tri'] * 3, row['faces']).reshape(-1, 3)
        attributes = []
        for key, count in row['groups']:
            mat = meta['materials'][key]
            # The sign selects ribbon glass vs. residential punched windows.
            floor = mat.get('floor', 0)
            if key.startswith('P_Home'):
                floor = -floor
            rgb = mat['rgb']
            if key == 'P_Sandstone':
                rgb = [.40, .36, .30]
            if key == 'P_Light':
                rgb = [.31, .33, .34]
            attributes.extend([[*rgb, 1, floor, 0]] * count)
        yield name, (xyz[index], np.asarray(attributes, dtype=float))


def city_meshes():
    """Keep the original buildings. Re-zone them for a 100 m camera clearance."""
    survey = dict(pearl())
    groups = {'district': [], 'skyline': []}

    def place(name, x, z, height, rotation=0, scale=1.0):
        faces, style = survey[name]
        points = faces.copy()
        pts = points.reshape(-1, 3)
        sy = height / pts[:, 1].max()
        y_angle = math.radians(rotation)
        cos, sin = math.cos(y_angle), math.sin(y_angle)
        pts[:] = pts @ np.array([[scale*cos, 0, -scale*sin], [0, sy, 0],
                                  [scale*sin, 0, scale*cos]]) + [x, 0, z]
        # The elevated road follows the +93 m avenue for its full length.
        if pts[:, 0].min() < 103 and pts[:, 0].max() > 83:
            offset = 83 - pts[:, 0].max() if x < 93 else 103 - pts[:, 0].min()
            x += offset
            pts[:, 0] += offset
        footprint = pts[:, [0, 2]]
        nearest = np.clip(np.zeros(2), footprint.min(axis=0), footprint.max(axis=0))
        assert np.linalg.norm(nearest) > 100
        style = style.copy()
        seed = RNG.random()
        tint = RNG.choice(((.89, .93, .99), (1.14, .89, .83), (.95, 1., .98),
                           (1.06, .98, .83), (.83, .86, .88)))
        style[:, :3] *= tint
        style[:, 5] = seed
        # Store the parcel centre once per vertex for whole-building culling.
        style = np.column_stack((style, np.tile([x, z], (len(style), 1))))
        groups['district' if max(abs(x), abs(z)) < 198 else 'skyline'].append((points, style))

    # Leave the centre of the composition free of tall competing towers.
    # The neighbouring parcels run along the roads, not a radial ring.
    for side in [-1, 1]:
        # Leave all four outer streets at ±32 and ±93 m open. Vary the
        # setback of each bank and place the second row across the alleys.
        for i, x in enumerate([-135, -62, 0, 62, 135]):
            height = RNG.uniform(19, 46)
            if side == 1 and x in (-62, 0):
                height = RNG.uniform(16, 28)
            variant = (5, 0, 7, 3, 1)[i]
            place(f'Quarter{variant:02}', x, side * RNG.uniform(127, 136), height,
                  scale=RNG.uniform(1.02, 1.12))
        for i, z in enumerate([-62, 0, 62]):
            variant = (3, 7, 1)[i] if side < 0 else (6, 2, 0)[i]
            place(f'Quarter{variant:02}', -133 if side < 0 else 145,
                  z, RNG.uniform(21, 48), 90, 1.12)
        for j, x in enumerate(range(-152, 153, 38)):
            variant = (1, 6, 2, 5, 7, 0, 3, 6, 1)[j]
            place(f'Quarter{variant:02}', x, 173 * side, RNG.uniform(26, 48), 0, .94)
            if abs(x) <= 114:
                place(f'Quarter{(j + 2) % 9:02}', 189 * side, x, RNG.uniform(24, 58), 90, .95)
        for x in range(-196, 197, 49):
            for sx, sz, angle in ((x, side * 216, 0), (side * 272, x, 90)):
                variant = RNG.randrange(9)
                place(f'Quarter{variant:02}', sx, sz, RNG.uniform(26, 56), angle, 1.16)
    for j in range(34):
        angle = (j + .18 * RNG.random()) * math.tau / 34
        dist = RNG.uniform(355, 472)
        x, z = dist * math.sin(angle), dist * math.cos(angle)
        height = RNG.uniform(42, 111) if z > 0 else RNG.uniform(55, 148)
        place(f'CBD{j % 15:02}', x, z, height, 90 * (j % 2), .89)
    # South Street's Guangzhou viaduct provides the continuous elevated edge.
    # The full 1.8 km deck keeps its bearings, piers and guard rails.
    deck, style = survey['GuangzhouDeck']
    deck = deck.copy()
    bins = np.arange(-916, 917, 45)
    sections = [deck[:, :, 0][abs(deck[:, :, 2] - z) < 24] for z in bins]
    centre = [.5 * (values.min() + values.max()) for values in sections]
    deck[:, :, 0] -= np.interp(deck[:, :, 2], bins, centre)
    deck = deck * [.31, .40, .52] + [93, -.3, 0]
    assert np.max(abs(deck[:, :, 0] - 93)) < 10
    style = style.copy()
    style[:, 4:] = 0
    style[:, :3] *= [.64, .83, .84]
    style = np.column_stack((style, np.zeros((len(style), 2))))
    groups['district'].append((deck, style))
    for name, meshes in groups.items():
        vertices, attrs = (np.concatenate(items) for items in zip(*meshes))
        normals = np.cross(vertices[:, 1] - vertices[:, 0], vertices[:, 2] - vertices[:, 0])
        lengths = np.linalg.norm(normals, axis=1)
        normals /= np.maximum(lengths[:, None], 1e-9)
        values = np.concatenate((vertices, np.repeat(
            np.column_stack((normals, attrs))[:, None, :], 3, axis=1)), axis=2)
        yield name, values[lengths > 1e-7]


def tree_meshes():
    """Decode the three parts of an avenue-models.js GZT1 prototype."""
    raw = zlib.decompress((SOURCE / 'avenue/street-trees.bin').read_bytes())
    assert raw[:4] == b'GZT1'
    offset = 4
    bark, leaf = [], []
    for prototype in range(6):
        for part in range(3):
            n, b, l = struct.unpack_from('<III', raw, offset)
            offset += 12
            def field(start, count, dtype):
                return np.ndarray((n, count), dtype, raw, offset + start,
                                  strides=(16, np.dtype(dtype).itemsize)).astype(float)
            positions = field(0, 3, '<i2') * .001
            normals = field(6, 3, 'i1') / 127.
            uv = field(9, 2, '<u2') / 65535.
            uv[:, 1] = 1.0 - uv[:, 1]
            colors = field(13, 3, 'u1') / 255.
            offset += 16 * n
            indices = np.frombuffer(raw, '<u2', b + l, offset)
            offset += (b + l) * 2
            if prototype != 4:
                continue
            vertices = np.column_stack((positions, normals, colors, np.ones(n), uv))
            wood = vertices[indices[:b].reshape(-1, 3)]
            # Cull tiny twigs at 65+ m. Keep the original crown cards and UVs.
            area = np.cross(wood[:, 1, :3] - wood[:, 0, :3], wood[:, 2, :3] - wood[:, 0, :3])
            bark.append(wood[np.linalg.norm(area, axis=1) > .030] if part == 2 else wood)
            if l:
                # At this camera range a four-sided fan preserves each
                # sprig's profile, central bend and its exact atlas cell.
                first, last = indices[b:].reshape(2, -1, 4, 3)
                corners = [first[:, 2, 0], last[:, 3, 1], first[:, 1, 1], first[:, 0, 2]]
                middle = first[:, 1, 0]
                for i, point in enumerate(corners):
                    leaf.append(vertices[np.stack((point, corners[(i + 1) % 4], middle), axis=1)])
    assert offset == len(raw)
    yield 'trunk', np.concatenate(bark)
    yield 'crown', np.concatenate(leaf)


def traffic():
    # Static parked model only, outside the exclusion zone. Retain the
    # source paint channel so the instanced metal shells can be tinted.
    raw = (SOURCE / 'avenue/Traffic.bin').read_bytes()
    assert raw[:4] == b'CAB1'
    layout = np.dtype([('rgb', '<f4', 3), ('rm', '<f4', 2), ('paint', 'u1'),
                       ('normal', '<f4', 3), ('xyz', '<f4', (3, 3))])
    offset = 4
    faces = []
    for _ in range(2):
        n, = struct.unpack_from('<I', raw, offset)
        offset += 4
        data = np.frombuffer(raw, layout, n, offset)
        offset += n * layout.itemsize
        points = data['xyz'][:, :, [0, 2, 1]] * .01
        attrs = np.column_stack((data['normal'][:, [0, 2, 1]], data['rgb'],
                                 data['paint'], data['rm']))
        areas = np.cross(points[:, 1] - points[:, 0], points[:, 2] - points[:, 0])
        values = np.concatenate((points, np.repeat(attrs[:, None, :], 3, axis=1)), axis=2)
        faces.append(values[np.linalg.norm(areas, axis=1) > .003])
    yield 'parked', np.concatenate(faces)


def write_mesh(stream, name, faces):
    # Clockwise winding in Godot. Keep hard edges by indexing all channels.
    rows, indices = np.unique(faces[:, ::-1].reshape(-1, faces.shape[-1]).astype('<f4'),
                               return_inverse=True, axis=0)
    stream.write(struct.pack('<II', len(rows), indices.size))
    fields = [(0, 3), (3, 6), (6, 10), (10, 12)]
    if name in ('district', 'skyline'):
        fields.append((12, 14))
    assert rows.shape[1] == fields[-1][1]
    for first, end in fields:
        stream.write(rows[:, first:end].tobytes())
    stream.write(indices.astype('<i4').tobytes())
    print(name, len(rows), 'vertices,', indices.size // 3, 'triangles')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--godot', required=True, type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='SouthStreetCity_') as tmp:
        target = Path(tmp) / 'geometry.bin'
        with target.open('wb') as stream:
            for label, geometry in [*city_meshes(), *tree_meshes(), *traffic()]:
                write_mesh(stream, label, geometry)
        subprocess.run([str(args.godot.resolve()), '--headless', '--path', str(PROJECT),
                        '--log-file', str(Path(tmp) / 'packing.log'), '--script',
                        str(ROOT / 'tools/pack_city.gd'), '--', str(target)], check=True)
