"""在白天单发或三发实战中检查首发楼体的空中层间折断和后继撞击。"""
import argparse
import json
import math
from collections import defaultdict
from pathlib import Path

from VerifyAvenue import check, number, read, rows, value


def verify_section(record):
    """BF04 第 3729 行，0.083345° 会打印成 0.083°。超出舍入界的两侧均须拒绝。

    >>> fields = ('phase=1 level=4 tilt=0.083 supportG=0.98976 omega=0.00232 '
    ...           'piers=1 bays=129 children=2 largest=109 remaining=129 empty=0 '
    ...           'links=0.052071 reducedT=163.4013 span=3335.095 gravity=980.00 demand=')
    >>> verify_section((3728, fields + '1.49419'))
    >>> verify_section((3728, fields + '1.47902'))
    Traceback (most recent call last):
        ...
    ValueError: 第 3729 行截面超载无法从实测姿态、反力、质量和剩余强度复算
    >>> verify_section((3728, fields + '1.49700'))
    Traceback (most recent call last):
        ...
    ValueError: 第 3729 行截面超载无法从实测姿态、反力、质量和剩余强度复算
    """
    def n(key):
        return number(record, key)

    check(n('level') > 0 and n('phase') > 0 and 0 < n('links') <= n('piers'),
          '弯折缺少有效的截面和断柱')
    check(n('reducedT') > 0 and n('span') > 0 and n('gravity') > .005 and
          n('links') > .0000005 and n('omega') >= 0 and
          0 <= n('supportG') <= 2 and 0 <= n('tilt') <= 180, '楼体受力参数异常')

    # ServiceBuildings.cpp 的 Canton flexure 按固定小数位输出。各项只允许
    # 对应末位的一半，分母反向取界。折到 0–90° 后 sin 单调，包含跨 90° 的情形。
    def limit(sign):
        angle = min(n('tilt'), 180 - n('tilt'))
        angle = min(90, max(0, angle + sign * .0005))
        reaction = min(2, max(0, n('supportG') + sign * .000005))
        omega = max(0, n('omega') + sign * .000005)
        mass = max(0, n('reducedT') + sign * .00005)
        span = max(0, n('span') + sign * .0005)
        links = min(n('piers'), n('links') - sign * .0000005)
        gravity = n('gravity') - sign * .005
        moment = reaction * math.sin(math.radians(angle)) / (2 * 15.5 * 326)
        tension = omega**2 / (gravity * 18)
        return mass * span * (moment + tension) / links

    demand = n('demand')
    check(demand >= 1 and max(1, limit(-1), demand - .000005) <= min(limit(1), demand + .000005),
          f'第 {record[0] + 1} 行截面超载无法从实测姿态、反力、质量和剩余强度复算')
    check(n('remaining') + n('empty') == n('bays') and
          0 < n('largest') < n('bays') and
          n('children') <= n('remaining') <= n('children') * n('largest'),
          '弯折后子组规模异常或开间不守恒')


def measure(path):
    lines = read(path)
    launches = rows(lines, 'Direct launch ')
    hits = rows(lines, 'Direct contact ')
    check(len(launches) == len(hits) and len(hits) in (1, 3) and number(hits[0], 'hit') == 1,
          '需要真实单发或三发录像的命中记录')
    check(not rows(lines, 'Undercut t='), '混入无武器地基测试')
    start, end = hits[0][0], launches[1][0] if len(launches) > 1 else len(lines)
    all_bends = rows(lines, 'Canton flexure ')
    for record in all_bends:
        verify_section(record)
    # A near-ground collision can shed a toe before the upper stack bends.
    # Follow actual body names through those contacts. A same-site fragment
    # (even of equal size) is not evidence that the main stack failed.
    bodies, children, events = {}, defaultdict(list), {}
    for r in rows(lines, 'Canton service release '):
        name, source = value(r, 'body'), value(r, 'parent')
        check(name != 'None' and name not in bodies and number(r, 'physics') == 1,
              f'第 {r[0]+1} 行楼组没有独立物理实体')
        if source != 'None':
            check(source in bodies and value(bodies[source], 'site') == value(r, 'site') and
                  number(bodies[source], 'phase') + 1 == number(r, 'phase'), '楼组来源或代数不符')
            children[source].append(r)
        else:
            check(number(r, 'phase') == 0, '子组缺失父实体')
        bodies[name] = r
    impacts = rows(lines, 'Canton bearing impact ')
    for r in all_bends + impacts:
        name = value(r, 'body')
        check(name in bodies and name not in events, '未知或重复破坏的楼组')
        source, parts = bodies[name], children[name]
        check(value(source, 'site') == value(r, 'site') and number(source, 'bays') == number(r, 'bays')
              and number(source, 'phase') + 1 == number(r, 'phase') and source[0] < r[0],
              '分裂楼组与释放记录不符')
        check(len(parts) == number(r, 'children') and
              all(c[0] < r[0] and number(c, 't') == number(r, 't') for c in parts) and
              sum(number(c, 'bays') for c in parts) == number(r, 'remaining') and
              number(r, 'remaining') + number(r, 'empty') == number(r, 'bays'), '分裂时开间或子组不守恒')
        events[name] = r
    for r in all_bends:
        check(number(r, 'largest') == max(number(c, 'bays') for c in children[value(r, 'body')])
              and number(r, 'crushed') >= number(r, 'piers'), '弯折断面或最大子组记录不符')
    losses = rows(lines, 'Breach 0 faces at ')
    recorded = [number(r, 'members') for r in losses if 'cause=flexure' in r[1]]
    check(recorded == [number(r, 'crushed') for r in all_bends], '弯折损毁清单未与实际构件逐次对应')

    releases = [r for r in bodies.values() if start < r[0] < end and number(r, 'phase') == 0]
    check(releases, '首发未释放楼体')
    parent = max(releases, key=lambda r: number(r, 'bays'))
    site = value(parent, 'site')
    bends = [r for r in all_bends if parent[0] < r[0] < end and value(r, 'site') == site]
    name, path_bays = value(parent, 'body'), []
    while name in events and events[name] in impacts and events[name][0] < end and children[name]:
        path_bays.append(int(number(bodies[name], 'bays')))
        name = value(max(children[name], key=lambda c: number(c, 'bays')), 'body')
    first = events.get(name)
    check(first in bends and number(first, 'children') >= 2 and 0 < number(first, 'tilt') < 90
          and number(first, 'z') > 360 and 2 * number(first, 'bays') > number(parent, 'bays'),
          '首发主体未在倾倒时由层间弯折分为至少两组')
    path_bays.append(int(number(first, 'bays')))
    following = [events[n] for c in children[name] if (n := value(c, 'body')) in events
                 and events[n] in impacts and first[0] < events[n][0] < end]
    check(following, '首发弯折后的子组未在下一次发射前实际碰撞')
    return dict(site=site, first_bays=int(number(parent, 'bays')), flexures=len(bends),
                main_path_bays=path_bays, following_child_impacts=len(following),
                first_tilt=number(first, 'tilt'), first_seam_cm=number(first, 'z'),
                first_level=int(number(first, 'level')), first_ratio=number(first, 'demand'),
                first_children=int(number(first, 'children')), following_site_impacts=sum(first[0] < r[0] < end and value(r, 'site') == site for r in impacts),
                glancing_impulses=len(rows(lines, 'Canton rubble strike ')))


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('log', type=Path)
    cli.add_argument('--json', type=Path)
    args = cli.parse_args()
    report = json.dumps(measure(args.log), ensure_ascii=False, indent=2)
    if args.json:
        args.json.write_text(report, encoding='utf8')
    print(report)
