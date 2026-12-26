"""街战路面单球开挖的离线数学对照，单位 cm。不能代替 UE 实机、碰撞及画面验收。

在 UE 工程根目录执行 python Tools/Pearl/CheckRim.py。复现旧版合并场和新版
双域裁剪，直接从三角形提取材质边界。另测凸包，防止只验凸包漏掉向内的缺口。
"""
from collections import Counter, defaultdict
from itertools import product
from math import ceil, dist, floor, hypot, sqrt
from pathlib import Path
import json
import re


ROOT = Path(__file__).resolve().parents[2]
# CantonTrial.cpp StreetTrial Road 标称落点。该段西侧街面高程恒为 -510。
X, Y, GRADE = -13900, 8600, -510
R = 2200
Z = GRADE + R * .12  # Weapons.cpp Blast -> StrikeSurface
RIM = sqrt(R * R - (Z - GRADE) ** 2)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def lattice(refine):
    cpp = (ROOT / 'Source/MechaMayhem/Plaza.cpp').read_text('utf8')
    step = int(re.search(r'\bStep\s*=\s*(\d+)\s*,\s*PlazaCells', cpp)[1])
    if refine:
        divide = int(re.search(r'\bSpacing\s*=\s*Step\s*/\s*(\d+)\s*;', cpp)[1])
        require(step % divide == 0, '细分步长不能整除边界')
        step //= divide
    table = re.search(r'\bTet\[\]\[4\]\s*=\s*([^;]+)', cpp)[1]
    tets = json.loads(table.replace('{', '[').replace('}', ']'))
    require(len(tets) == 6 and all(len(t) == 4 for t in tets), '四面体表改变，请重新核对采样')
    bounds = json.loads((ROOT / 'SourceArt/Pearl/canton-arena.json').read_text('utf8'))

    def axis(origin, center):
        lo = floor((center - R - origin) / step) - 2
        hi = ceil((center + R - origin) / step) + 2
        return range(origin + lo * step, origin + hi * step, step)

    return step, tets, axis(100 * bounds['west'], X), axis(100 * bounds['north'], Y)


# 每个采样点携带 (x,y,z,F,G,D)，F 为地表，G 为开挖，D 为旧版 max(F,G)。
def crossing(a, b, field):
    u = a[field] / (a[field] - b[field])
    return tuple(p + u * (q - p) for p, q in zip(a, b))


def section(tet, field):
    inside = [p for p in tet if p[field] < 0]
    outside = [p for p in tet if p[field] >= 0]
    points = [crossing(a, b, field) for a in inside for b in outside]
    if len(points) == 4:
        points[2], points[3] = points[3], points[2]
    return points


def clip(poly, other):
    result = []
    for a, b in zip(poly[-1:] + poly[:-1], poly):
        if a[other] * b[other] < 0:
            result.append(crossing(a, b, other))
        if b[other] <= 0:
            result.append(b)
    return result


def record(edges, polygon, legacy=False):
    for i in range(1, len(polygon) - 1):
        tri = (polygon[0], polygon[i], polygon[i + 1])
        if legacy and min(p[2] for p in tri) < GRADE - .1:
            continue
        v = [tuple(round(n, 5) for n in p[:3]) for p in tri]
        if len(set(v)) == 3:
            edges.update(tuple(sorted(pair)) for pair in zip(v[-1:] + v[:-1], v))


def contours(refine):
    step, tets, xs, ys = lattice(refine)
    legacy, road, wall = Counter(), Counter(), Counter()
    # 只需重建贯穿街面的这一层。向外多取两格，隔离采样区外框和真实坑口。
    base = floor(GRADE / step) * step
    require(base < GRADE < base + step, '本用例要求地表穿过单元内部')
    wedges = 0
    for x, y in product(xs, ys):
        cube = []
        for k in range(8):
            p = x + (k & 1) * step, y + ((k >> 1) & 1) * step, base + (k >> 2) * step
            f = p[2] - GRADE
            g = max(-1.74 * step, R - dist(p, (X, Y, Z)))
            cube.append((*p, f, g, max(f, g)))
        for indices in tets:
            tet = [cube[k] for k in indices]
            record(legacy, section(tet, 5), legacy=True)
            top, stone = clip(section(tet, 3), 4), clip(section(tet, 4), 3)
            require(all(abs(p[3]) < 1e-6 and p[4] <= 1e-6 for p in top), '街面进入坑内')
            require(all(abs(p[4]) < 1e-6 and p[3] <= 1e-6 for p in stone), '岩壁高于街面')
            if min(p[5] for p in tet) >= 0 and len(top) >= 3 and len(stone) >= 3:
                wedges += 1
            record(road, top)
            record(wall, stone)

    def boundary(edges):
        require(max(edges.values()) <= 2, '出现重叠或非流形三角形')
        return {(a, b) for (a, b), count in edges.items()
                if count == 1 and a[2] == b[2] == GRADE
                and not (a[0] == b[0] and a[0] in (xs.start, xs.stop))
                and not (a[1] == b[1] and a[1] in (ys.start, ys.stop))}

    old, new, cut = map(boundary, (legacy, road, wall))
    require(new == cut, f'街面与坑壁有 {len(new ^ cut)} 条边未对齐')
    require(wedges > 0, '未覆盖旧算法全正早退漏掉的薄片')
    return old, new, wedges


def convex_hull(points):
    def chain(seq):
        hull = []
        for p in seq:
            while len(hull) >= 2:
                a, b = hull[-2:]
                if (b[0]-a[0]) * (p[1]-a[1]) > (b[1]-a[1]) * (p[0]-a[0]):
                    break
                hull.pop()
            hull.append(p)
        return hull[:-1]
    ordered = sorted(points)
    return chain(ordered) + chain(reversed(ordered))


def measure(label, edges):
    links = defaultdict(set)
    for a, b in edges:
        links[a].add(b)
        links[b].add(a)
    require(links and all(len(v) == 2 for v in links.values()), f'{label} 外沿断开或分叉')
    todo, seen = [next(iter(links))], set()
    while todo:
        p = todo.pop()
        if p not in seen:
            seen.add(p)
            todo.extend(links[p] - seen)
    require(len(seen) == len(links), f'{label} 外沿包含多个环')
    hull = convex_hull(seen)
    errors = [abs(hypot(x - X, y - Y) - RIM) for x, y, _ in seen]
    avg, peak = sum(errors) / len(errors), max(errors)
    hull_peak = max(abs(hypot(x - X, y - Y) - RIM) for x, y, _ in hull)
    print(f'{label} 轮廓 {len(seen)} 点，凸包 {len(hull)} 点，凸包最大偏差 {hull_peak:.2f} cm，'
          f'轮廓平均绝对偏差 {avg:.2f} cm，最大 {peak:.2f} cm')
    return avg, peak


def main():
    old, coarse, _ = contours(False)
    _, new, wedges = contours(True)
    before = measure('旧版合并场', old)
    middle = measure('原始步长双域裁剪', coarse)
    after = measure('细分后双域裁剪', new)
    require(after[1] < middle[1] and after[0] < middle[0], '细分没有改善坑口轮廓')
    require(before[0] > 100 and before[1] > 200, '未复现原先米级的地表错分')
    require(after[0] < 4.5 and after[1] < 8, '新坑口偏差超过阈值')
    print(f'数学对照通过。街面与坑壁共用 {len(new)} 条边，保留 {wedges} 个旧版漏掉的薄片。'
          '未运行 UE，不代表实机画面或碰撞已验收。')


if __name__ == '__main__':
    main()
