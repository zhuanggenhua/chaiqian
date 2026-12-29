"""Rebuild the South Street FX data with 'python tools/export_fx.py'."""
import json
from pathlib import Path
from random import Random
from struct import pack
from zlib import compress, crc32


ROOT = Path(__file__).resolve().parents[1]
SOUNDS = ROOT / 'three/src/resonance'
OUT = ROOT / 'godot/fx'


def turbulence():
    """Port of turbulence() in three/src/impact.js, with repeatable grid seeds.

    R is the weighted density. G, B and A keep individual frequencies for
    advection and granular lighting. This texture stores linear data.
    """
    rng = Random(4400)
    size = 256
    pixels = bytearray(size * size * 4)
    for octave, weight in enumerate([89, 62, 42, 30, 20, 12]):
        n = 4 << octave
        grid = [[rng.random() for x in range(n)] for y in range(n)]
        channel = {0: 1, 1: 2, 4: 3}.get(octave)
        coords = []
        for i in range(size):
            base, frac = divmod(i * n, size)
            t = frac / size
            coords.append((base, (base + 1) % n, t * t * (3 - 2 * t)))
        p = 0
        for y, y1, fy in coords:
            a, b = grid[y], grid[y1]
            for x, x1, fx in coords:
                v = ((1 - fx) * a[x] + fx * a[x1]) * (1 - fy) + ((1 - fx) * b[x] + fx * b[x1]) * fy
                pixels[p] += int(weight * v)
                if channel:
                    pixels[p + channel] = int(255 * v)
                p += 4

    def chunk(tag, data):
        return pack('>I', len(data)) + tag + data + pack('>I', crc32(tag + data))

    rows = b''.join(b'\0' + pixels[i:i + 4 * size] for i in range(0, len(pixels), 4 * size))
    header = pack('>IIBBBBB', size, size, 8, 6, 0, 0, 0)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header)
            + chunk(b'IDAT', compress(rows, 9)) + chunk(b'IEND', b''))


def export():
    OUT.mkdir(parents=True, exist_ok=True)
    # docs/Inputs.md documents the project sound library. Preserve the
    # original single-shot Ogg streams byte-for-byte, including their IDs.
    manifest = json.loads((SOUNDS / 'manifest.json').read_text(encoding='utf8'))
    cues = {entry['id']: entry for entry in manifest['sounds']}
    assets = {'turbulence.png': turbulence()}
    for name in ('explode', 'collapse', 'collapseB', 'rattle'):
        source = SOUNDS / (name + '.ogg')
        data = source.read_bytes()
        if cues[name]['loop'] or not data.startswith(b'OggS'):
            raise ValueError(f'Expected an Ogg one-shot for {name}')
        assets[source.name] = data
    for name, data in assets.items():
        target = OUT / name
        if not target.exists() or target.read_bytes() != data:
            target.write_bytes(data)
        print(name, len(data))


if __name__ == '__main__':
    export()
