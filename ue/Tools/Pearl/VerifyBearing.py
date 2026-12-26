'''Validate structural causality in an ordinary south street recording.'''
from pathlib import Path
import argparse
import json

from VerifyAvenue import check, read, rows, value, number


def measure(log):
    lines = read(log)
    actual = rows(lines, 'Direct contact ')
    launches = rows(lines, 'Direct launch ')
    check(len(actual) == len(launches) and len(actual) in (1, 3), '需要单发或三发实战')
    check(all(number(r, 'hit') == 1 for r in actual), '存在空发')
    check(not rows(lines, 'Undercut t='), '实弹检查不能混入掏空测试')
    start, end = actual[0][0], launches[1][0] if len(launches) > 1 else len(lines)
    def apartment(event):
        return [r for r in rows(lines, event) if start < r[0] < end and value(r, 'site') == '-700']

    pads = apartment('Canton pad ')
    check(pads and all(0 < number(r, 'bearing') <= number(r, 'cover') < 1 for r in pads),
          '首发未观察到部分承压或承载率异常')
    pending = apartment('Canton load pending ')
    check(pending and all(number(r, 'delay') > 0 for r in pending), '没有承重重算延迟')
    binds = apartment('Canton seam bind ')
    released = {value(r, 'body'): r for r in apartment('Canton seam release ')}
    large = [r for r in binds if number(r, 'bays') >= 24 and value(r, 'body') in released]
    check(large, '住宅大块未观察到支点建立和解除的完整过程')
    anchor = max(large, key=lambda r: number(r, 'bays'))
    detach = released[value(anchor, 'body')]
    check(pending[0][0] < anchor[0] < detach[0] and number(detach, 'age') > 0, '约束时序异常')
    samples = apartment('Canton stack ')
    impacts = apartment('Canton bearing impact ')
    check(len(impacts) >= 2 and any(r[0] > detach[0] for r in impacts), '第二发前连续撞击证据不足')
    check(all(number(r, 'remaining')+number(r, 'empty') == number(r, 'bays') for r in impacts),
          '楼体组撞后开间不守恒')
    receivers = apartment('Canton receiver ')
    structural = sum(int(number(r, 'structural')) for r in receivers)
    check(structural > 0, '未确认首发后住宅承接构件破坏')
    shear = apartment('Canton floor shear ')
    for row in rows(lines, 'Canton floor shear '):
        check(number(row, 'demand') > 1 and number(row, 'piers') > 0
              and number(row, 'level') > 0 and number(row, 'lateral') >= 25,
              '缺少横向冲量、超载或具体断柱记录')
        check(any(j > row[0] and value((j, text), 'site') == value(row, 'site')
                  for j, text in rows(lines, 'Canton bearing impact ')), '剪切后没有相同楼体的撞击结算')
    ready = rows(lines, 'Canton forecast ')
    check(any(number(r, 'used') == 1 and number(r, 'candidates') > 0 for r in ready), '未观测到有效预计算')
    for row in ready:
        if number(row, 'used'):
            check(number(row, 'delta') <= 1, '预计算落点超差')
    rebuilds = rows(lines, 'Canton service standing ')
    check(rebuilds and all(number(r, 'triangles') == 12*number(r, 'reusedMembers') for r in rebuilds),
          '残件几何未全部复用，或重建三角面总数不符')
    fx, = rows(lines, 'Canton masonry Niagara ')
    check(number(fx, 'mineralCuts') > 0 and number(fx, 'windowCuts') > 0, '缺少实际材质断口反馈')
    return dict(first_apartment=dict(pad_cover={value(r, 'pier'): number(r, 'cover') for r in pads},
                wait=number(pending[0], 'delay'), group=int(number(anchor, 'bays')),
                release_reason=value(detach, 'reason'), age=number(detach, 'age'),
                release_tilt_deg=number(detach, 'tilt'), peak_large_tilt_deg=max(number(r, 'tilt') for r in samples),
                impacts=len(impacts), deepest_split=int(max(number(r, 'phase') for r in impacts)),
                receiving_members=structural,
                sheared_piers=sum(int(number(r, 'piers')) for r in shear),
                shear_levels=[int(number(r, 'level')) for r in shear]),
                forecast_reused=sum(int(number(r, 'used')) for r in ready),
                rebuilt_members=sum(int(number(r, 'reusedMembers')) for r in rebuilds))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('log', type=Path)
    parser.add_argument('--json', type=Path)
    options = parser.parse_args()
    report = json.dumps(measure(options.log), ensure_ascii=False, indent=2)
    if options.json:
        options.json.write_text(report, 'utf8')
    print(report)
