"""Check the topology used by CantonTower.h against the actual Plaza.bin export.

Run with Python 3 + NumPy. The probe is geometric only. No UE session, game
state, damage or cooked asset is created or modified.
"""
from argparse import ArgumentParser
from datetime import datetime
from pathlib import Path
import re
import struct

import numpy as np


def read_export():
    result = {}
    path = Path(__file__).resolve().parents[1] / "Content/Fabrication/Plaza.bin"
    with path.open("rb") as source:
        while header := source.read(12):
            kind, vertices, faces = struct.unpack("<iii", header)
            if kind >= 19:
                source.seek(12 * (vertices + faces), 1)
                continue
            points = np.fromfile(source, "<f4", vertices * 3).reshape(vertices, 3)
            indices = np.fromfile(source, "<i4", faces * 3).reshape(faces, 3)
            result[kind] = points.astype(float), indices
    assert set(result) == set(range(19))
    return result


def check_members(data):
    for kind, (points, triangles) in data.items():
        if kind in (3, 7, 12):
            rings = points.reshape(1 if kind == 3 else 45, 2, 48, 3)
            assert np.allclose(rings[:, 0, :, :2], rings[:, 1, :, :2])
            assert np.all(rings[:, 1, :, 2] > rings[:, 0, :, 2])
            continue
        size = {9: 12, 10: 12, 18: 20}.get(kind, 24 if 13 <= kind <= 17 else 16)
        head = [40] * 4 if kind == 1 else []
        sizes = head + [size] * ((len(points) - sum(head)) // size)
        owner = np.repeat(np.arange(len(sizes)), sizes)
        assert len(owner) == len(points), kind
        assert np.all(owner[triangles] == owner[triangles[:, :1]]), kind
        assert np.all(np.diff(owner[triangles[:, 0]]) >= 0), kind

    points, triangles = data[17]
    rims = points.reshape(24, 2, 12, 3)
    ids = triangles.reshape(24, 44, 3) - 24 * np.arange(24)[:, None, None]
    # Each edge, including those on the cut cap, belongs to two faces.
    for faces in ids:
        edges = np.stack((faces, np.roll(faces, 1, axis=1)), -1).reshape(-1, 2)
        _, degree = np.unique(np.sort(edges, axis=1), axis=0, return_counts=True)
        assert np.all(degree == 2)
    fraction = np.arange(46)[:, None, None, None] / 45
    rings = rims[:, 0] + fraction * (rims[:, 1] - rims[:, 0])
    nodes = rings.mean(axis=2)
    for kind in (6, 8):
        rods = data[kind][0].reshape(-1, 24, 2, 8, 3).mean(axis=3)
        for end in (0, 1):
            offset = end if kind == 6 else 0
            target = np.roll(nodes[offset:offset + len(rods)], -end, axis=1)
            error = np.linalg.norm(target - rods[:, :, end], axis=-1)
            # Diagonals land on the joint shell, hoops on the shaft axis.
            assert error.max() < (81 if kind == 6 else 0.1), (kind, end, error.max())
    blocks = np.concatenate((rings[:-1], rings[1:]), axis=2)
    return blocks[:, np.arange(24)[:, None, None], ids]


def dot(a, b):
    return np.sum(a * b, axis=-1)


def hit_mask(triangles, center, radius):
    a, b, c = (triangles[..., i, :] - center for i in range(3))
    normal = np.cross(b - a, c - a)
    inside = np.ones(a.shape[:-1], dtype=bool)
    edge_hit = np.zeros_like(inside)
    for p, q in ((a, b), (b, c), (c, a)):
        e = q - p
        inside &= dot(np.cross(e, -p), normal) >= 0
        t = np.clip(-dot(p, e) / dot(e, e), 0, 1)
        closest = p + e * t[..., None]
        edge_hit |= dot(closest, closest) <= radius ** 2
    face_hit = inside & (dot(a, normal) ** 2 <= radius ** 2 * dot(normal, normal))
    return np.any(edge_hit | face_hit, axis=2)


def check_contacts(triangles):
    # Local laser damage must not remove both ends of a 450 m shaft.
    shot = [-717, 2607, 6000]
    local = hit_mask(triangles, shot, 560)
    assert set(zip(*np.where(local))) == {(5, 20), (6, 20)}
    blast = hit_mask(triangles, shot, 2800)
    assert not blast[:3].any() and not blast[9:].any()
    print("Laser shaft segments:", int(local.sum()), "Blast shaft segments:", int(blast.sum()))
    for layer in range(23):
        columns = np.flatnonzero(blast[2*layer:2*layer+2].any(axis=0))
        if len(columns):
            print(f"Load band {layer*20}-{layer*20+20}m:", columns.tolist())
    assert set(np.flatnonzero(blast[4:6].any(axis=0))) == {0, *range(17, 24)}
    # Two normal direct missiles at separate points in the same load band.
    first = hit_mask(triangles, shot, 2200)
    second = hit_mask(triangles, [-2585, -13, 6000], 2200)
    for begin in (4, 6):
        columns = first[begin:begin+2].any(axis=0)
        combined = (first | second)[begin:begin+2].any(axis=0)
        assert set(np.flatnonzero(columns)) == set(range(18, 24))
        assert set(np.flatnonzero(combined)) == set(range(13, 24))
    print("Missile central bands: 6 then 11 distinct shafts.")


def check_recording(path, triangles, verify_debris, require_nanite):
    """Check the three normal input shots, independently of the structural test."""
    raw = path.read_text(encoding="utf-8-sig", errors="replace")
    assert "-PearlTrial" in raw and "LogExit: Exiting." in raw
    assert not re.search(r"Fatal error|Ensure condition failed|pass=0", raw)
    records = []
    for line in raw.splitlines():
        m = re.match(r"\[([\d.:-]+)\]\[\s*(\d+)\]LogTemp: Display: (.*)", line)
        if m:
            stamp = datetime.strptime(m[1], "%Y.%m.%d-%H.%M.%S:%f")
            records.append((stamp, int(m[2]), m[3]))
    inputs = [i for i, (_, _, s) in enumerate(records)
              if "Compare input=" in s and "key=LeftMouseButton" in s]
    assert len(inputs) == 3, inputs
    release = next(i for i, (_, _, s) in enumerate(records) if s.startswith("Canton structural release"))
    count = re.search(r"Chaos=(\d+) groups=(\d+)", records[release][2])
    assert count and int(count[1]) > 0 and count[1] == count[2]
    lost = np.zeros((45, 24), dtype=bool)
    for n, (start, end) in enumerate(zip(inputs, inputs[1:] + [release])):
        launch = next(i for i in range(start, end) if "Direct launch" in records[i][2])
        assert f"AP={2-n} missiles={3-n}" in records[launch][2]
        # FX starts before fracture. Only the post-fracture gameplay receipt
        # includes radius, excavation count and the resulting floor height.
        blast = next(i for i in range(launch, end)
                     if re.match(r"Canton blast .+ r=[\d.]+ cuts=\d+ floor=-?[\d.]+", records[i][2]))
        if verify_debris:
            families = {}
            for _, _, text in records[blast:end]:
                match = re.search(r"Canton Chaos break asset=GC_(\w+) events=[1-9]\d* "
                                  r"rootBroken=1 children=6 separationCM=([\d.]+)", text)
                if match and float(match[2]) >= 1.0:
                    families[match[1]] = families.get(match[1], 0) + 1
            required = {"Pier", "DeckLarge"} if n == 0 else {"Diagrid", "Hoop"}
            assert required.issubset(families), f"Shot {n+1} missing {required - set(families)}"
            print(f"Shot {n+1} verified moving collections: {families}")
        if n == 0:
            assert any(re.search(r"service members=[1-9]", s) for _, _, s in records[launch:blast])
            continue
        shot = next(s for _, _, s in records[launch:blast] if "Canton lattice hit" in s)
        center = [float(v) for v in re.findall(r"[XYZ]=([-\d.]+)", shot)]
        radius = float(re.search(r"radius=([\d.]+)", shot)[1])
        touched = hit_mask(triangles, center, radius)
        newly_cut = int((touched & ~lost).sum())
        lost |= touched
        # A strike can also detach a member via connectivity. For this
        # route all shaft losses should be direct sphere contacts.
        actual = int(re.search(r"shafts=(\d+)", shot)[1])
        assert actual == newly_cut > 0, (center, actual, newly_cut)
        print(f"Shot {n+1}: {actual} shaft sections at {center}")
    when, frame, info = records[release]
    print(info, "after %.3fs" % (when - records[blast][0]).total_seconds())
    events = [(t, f, s) for t, f, s in records[release:] if "Secondary fracture group" in s]
    assert events and all("pass=1" in s for _, _, s in events)
    first = (events[0][0] - when).total_seconds()
    print(f"Secondary fractures: {len(events)}. First after {first:.3f}s.")
    samples = [(t, f) for t, f, s in records[release:] if s.startswith("Compare t=")]
    if len(samples) > 1:
        elapsed = (samples[-1][0] - samples[0][0]).total_seconds()
        frames = sum((b[1] - a[1]) % 1000 for a, b in zip(samples, samples[1:]))
        print(f"Post-release log interval: {frames} frames / {elapsed:.3f}s = {frames/elapsed:.1f} fps")
    if require_nanite:
        for collection in ("GC_Diagrid", "GC_Hoop"):
            tag = f"Canton steel asset=/Game/Canton/Fracture/{collection}.{collection}"
            assert tag + " NaniteData=1 MeshData=1 NaniteEnabled=1 Fallback=1" in raw, tag
        print("Both steel collections have Nanite and fallback render data.")
    issues = re.findall(r"^.*(?:Marking Job Queue overflow|Failed to compile Material|"
                        r"missing usage flag|Default Material will be used in game).*$", raw, re.M)
    assert not issues, "\n".join(issues)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--recording", type=Path, help="Independent PearlTrial -CompareTake log")
    parser.add_argument("--verify-debris", action="store_true", help="Check both fragment families at every hit")
    parser.add_argument("--require-nanite", action="store_true", help="Check the cooked Nanite and fallback data")
    args = parser.parse_args()
    if (args.verify_debris or args.require_nanite) and not args.recording:
        parser.error("Runtime checks require --recording")
    triangles = check_members(read_export())
    check_contacts(triangles)
    print("Tower export topology and static contacts passed.")
    if args.recording:
        check_recording(args.recording, triangles, args.verify_debris, args.require_nanite)
