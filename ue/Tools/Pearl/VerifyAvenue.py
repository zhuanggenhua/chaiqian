"""核对街战和独立掏空的 UE 日志，不从光效或预设瞄点推断命中。

python Tools/Pearl/VerifyAvenue.py RefitAvenue.log RefitUndercut.log
"""
from pathlib import Path
import argparse
import math
import re
import runpy


def check(ok, text):
    if not ok:
        raise ValueError(text)


def read(path):
    raw = path.read_bytes()
    codec = 'utf-16' if raw.startswith((b'\xff\xfe', b'\xfe\xff')) else 'utf-8-sig'
    lines = raw.decode(codec, errors='replace').splitlines()
    for line in lines:
        check(not re.search(r'Fatal error:|Assertion failed:|Unhandled Exception:|Log\w+: Error:|Ensure condition failed|Default Material will be used|Non-Nanite Marking Job Queue overflow|Failed to compile Material', line),
              f'{path.name} 出现运行时错误 {line.strip()}')
    text = '\n'.join(lines)
    check('LogExit: Exiting.' in text, f'{path.name} 未正常结束')
    check('Street planted trees=340 lamps=160 survey=144 restored=14' in text, '街区点位与旧景替换数量不符')
    check('Canton south avenue live buildings=12' in text, '南街楼群未完整加载')
    for asset in ('GC_Pier', 'GC_DeckSmall', 'GC_DeckLarge'):
        key = f'Canton concrete asset=/Game/Canton/Fracture/{asset}.{asset} '
        check(key+'NaniteData=1 MeshData=1 NaniteEnabled=1 Fallback=1' in text,
              f'{asset} 没有加载完整的 Nanite 和回退数据')
    return lines


def rows(lines, message, count=None):
    found = [(i, text.split(message, 1)[1]) for i, text in enumerate(lines) if message in text]
    if count is not None:
        check(len(found) == count, f'{message} 应有 {count} 条记录，实有 {len(found)} 条')
    return found


def value(row, key):
    found = re.search(r'(?:^|\s)' + re.escape(key) + r'=(\S+)', row[1])
    check(found, f'第 {row[0]+1} 行缺少 {key}')
    return found[1]


def number(row, key):
    n = float(value(row, key))
    check(math.isfinite(n), f'第 {row[0]+1} 行的 {key} 非有限数')
    return n


def point(row, key):
    # FVector::ToString() 始终带齐 XYZ，允许地面命中记录的 component=None。
    hit = re.search(r'\b' + key + r'=X=(\S+)\s+Y=(\S+)\s+Z=(\S+)', row[1])
    check(hit, f'第 {row[0]+1} 行缺少 {key} 的实际三维坐标')
    p = tuple(map(float, hit.groups()))
    check(all(map(math.isfinite, p)), f'{key} 坐标异常')
    return p


def ammo(row, expected, field='ap'):
    actual = number(row, field), number(row, 'missiles')
    check(actual == expected, f'第 {row[0]+1} 行行动点和弹药异常 {actual} 应为 {expected}')


def street(lines):
    reports = rows(lines, 'Street physics ')
    check(reports, '缺少街道物理报告')
    keys = ('blast', 'support', 'treeBodies', 'lampBodies', 'treeCm', 'lampCm', 'dropCm', 'contacts')
    data = [{k: number(rec, k) for k in keys} for rec in reports]
    for before, after in zip(data, data[1:]):
        check(all(after[k] >= before[k] for k in keys), '累计运动数据倒退，请检查是否拼接了多局日志')
    return data


def verify_battle(lines):
    check(not rows(lines, 'Undercut t='), '街战日志中混入了掏空回合')
    sights = rows(lines, 'Avenue sight ', 3)
    launches = rows(lines, 'Direct launch ', 3)
    contacts = rows(lines, 'Direct contact ', 3)
    results = rows(lines, 'Avenue result ', 3)
    finish, = rows(lines, 'Avenue finish ', 1)
    crater, = rows(lines, 'Avenue crater ', 1)
    events = [entry[0] for shot in zip(sights, launches, contacts, results) for entry in shot]
    check(events == sorted(events) and finish[0] > events[-1], '瞄准、发射、碰撞、结算记录顺序异常')
    check(contacts[-1][0] < crater[0] < finish[0], '弹坑采样不属于最后一次命中')
    # 与 CantonTrial.cpp 中的 Street/Avenue 命中距离和消耗一致。
    for i, (label, radius) in enumerate((('Arcade', 1200), ('East', 1100), ('Median', 850))):
        sight, launch, raw, result = sights[i], launches[i], contacts[i], results[i]
        check(value(sight, 'id') == value(result, 'id') == label, f'第 {i+1} 发目标不符')
        check(number(sight, 'pass') == 1, f'{label} 瞄准判定未通过')
        check(number(raw, 'hit') == 1, f'{label} 弹体无实际碰撞')
        aim, impact = point(sight, 'aim'), point(raw, 'location')
        check(math.dist(impact, point(result, 'contact')) < .1, f'{label} 实际碰撞与结算落点不一致')
        check(math.dist(aim[:2], impact[:2]) < radius, f'{label} 命中点超出目标范围')
        ammo(sight, (3-i, 4-i))
        ammo(launch, (2-i, 3-i), 'AP')
        ammo(result, (2-i, 3-i))
        if i < 2:
            check(value(raw, 'component') != 'None', f'{label} 未碰到建筑构件')
            check(number(result, 'lost') > 0, f'{label} 未损失结构开间')
            metric = f"损毁 {int(number(result, 'lost'))} 格"
        else:
            # 使用开火前 sight 记录。不能拿已经变化的坑底高度当作瞄准时的街面。
            depth = aim[2] - number(result, 'floor')
            check(depth > 650, f'街面实际下凹仅 {depth:.1f} cm')
            metric = f'开火前后高差 {depth:.1f} cm'
        check(number(result, 'pass') == 1, f'{label} 实碰及消耗有效，{metric}，但游戏结算判定未通过')
    ammo(finish, (0, 1))
    check(number(finish, 'towerStress') == 0, '街战波及塔体')
    inner, outer = number(crater, 'min'), number(crater, 'max')
    check(number(crater, 'rays') == 36, '坑口采样不足 36 条有效射线')
    check(0 < inner < outer <= 6000 and outer-inner >= 200,
          f'坑口半径 {inner:.1f}–{outer:.1f} cm，要求有效极差至少 200 cm')

    reports = street(lines)
    final = reports[-1]
    check(final['blast'] > 0, '未记录爆炸破坏街道设施')
    breaks = rows(lines, 'Street break ')
    for kind in ('tree', 'lamp'):
        check(any(value(r, 'kind') == kind and value(r, 'cause') == 'impact' and
                  number(r, 'split') == 1 and contacts[0][0] < r[0] < results[0][0]
                  for r in breaks), f'首次命中后没有 {kind} 的分段断裂记录')
        check(final[kind+'Bodies'] > 0 and final[kind+'Cm'] > 0, f'{kind} 没有独立刚体位移')
    check(final['dropCm'] > 0 and final['contacts'] > 0, '街道刚体没有下落或有效碰撞')
    losses = [int(number(r, 'lost')) for r in results[:2]]
    print(f'街战三发实碰，楼体损毁 {losses} 格，塔应力 0，坑深 {depth:.1f} cm，'
          f'36 方位半径极差 {outer-inner:.1f} cm')
    print(f"树最大位移 {final['treeCm']:.1f} cm，灯最大位移 {final['lampCm']:.1f} cm，"
          f"累计有效碰撞 {int(final['contacts'])} 次。碰撞按两类合计，未区分各自落地次数。")


def verify_undercut(lines):
    prohibited = ('Avenue sight ', 'Direct launch ', 'Direct contact ', 'Canton blast ',
                  'Cannon flight ', 'Salvo impact ', 'Canton hammer ')
    for event in prohibited:
        check(not rows(lines, event), f'独立掏空混入外部攻击 {event}')
    reports = street(lines)
    check(len(reports) >= 2, '掏空前后缺少物理基准')
    first, last = reports[0], reports[-1]
    check(all(p['blast'] == 0 for p in reports), '掏空期间出现街道爆炸破坏')
    check(last['support'] > first['support'] and last['dropCm'] > first['dropCm'],
          '无爆炸掏空未产生新的失支下落')
    released = rows(lines, 'CaveIn release ')
    check(any(number(r, 'pieces') > 0 and number(r, 'demand') > 1 for r in released),
          '未记录洞顶超过承载力并释放落石')
    events = rows(lines, 'Street break ')
    for kind in ('tree', 'lamp'):
        check(any(value(r, 'kind') == kind and value(r, 'cause') == 'support' and
                  number(r, 'root') == 1 for r in events), f'没有记录 {kind} 的基座失去支撑')
        check(last[kind+'Cm'] > first[kind+'Cm'] + 100, f'{kind} 未发生足够的位移')
    samples = [r for r in rows(lines, 'Undercut ') if r[1].startswith('t=')]
    check(len(samples) == 3, '独立掏空的三次观测不完整')
    times = [number(r, 't') for r in samples]
    check(times == sorted(times) and times[-1] >= 11, '掏空观察未覆盖最后时刻')
    floor = min(number(r, 'floor') for r in samples)
    check(floor < 0, '掏空后街面未塌陷')
    buildings = max(int(number(r, 'buildings')) for r in samples)
    rocks = max(int(number(r, 'rocks')) for r in samples)
    check(buildings > 0 and rocks > 0, '掏空柱基后未观察到建筑和岩块失稳')
    print(f"独立掏空无外部爆炸，失支 {int(last['support']-first['support'])} 处，"
          f"新增最大下落 {last['dropCm']-first['dropCm']:.1f} cm，最低街面 {floor:.1f} cm，"
          f"采样时活动建筑组峰值 {buildings}，落石峰值 {rocks}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('avenue', type=Path)
    parser.add_argument('undercut', type=Path)
    args = parser.parse_args()
    errors = []
    for path, verify in ((args.avenue, verify_battle), (args.undercut, verify_undercut)):
        try:
            verify(read(path))
            # Also scan every recorded frame when a take accompanies the log.
            # Even partial magenta tiles can cover the windshield for one frame.
            movie = path.with_name('Avenue.mkv' if verify is verify_battle else 'Undercut.mkv')
            if movie.exists():
                scan = runpy.run_path(str(Path(__file__).resolve().parents[1]/'Compare/inspect_frames.py'))['scan']
                check(scan(movie, threshold=.01), f'{movie.name} 出现疑似异常色块，需复核原帧')
        except (ValueError, OSError, AssertionError) as err:
            errors.append(f'{path.name} 未通过，{err}')
    if errors:
        parser.exit(1, '\n'.join(errors)+'\n')


if __name__ == '__main__':
    main()
