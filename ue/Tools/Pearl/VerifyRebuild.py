"""复核 Avenue 楼体重建，配合 VerifyDaylight.py 使用。支持三发或单发观察日志。

python -B Tools/Pearl/VerifyRebuild.py RefitAvenue.log --json Rebuild.json
"""
from pathlib import Path
import argparse
import json
import re

from VerifyAvenue import check, number, read, value


def rebuild(row):
    line = row[0]+1
    pages = re.fullmatch(r'(\d+)/(\d+)', value(row, 'rebuilt'))
    check(pages and 0 < int(pages[1]) <= int(pages[2]), f'第 {line} 行重建分区数异常')
    actual, band, spared = (int(value(row, k)) for k in ('triangles', 'sameBandTriangles', 'spared'))
    ms = number(row, 'ms')
    check(ms >= 0 and all(n >= 0 and n % 12 == 0 for n in (actual, band, spared)),
          f'第 {line} 行耗时或构件三角面数异常')
    check(actual+spared == band, f'第 {line} 行重建面数与同次整带面数不守恒')
    prepared = int(value(row, 'preparedTriangles')) if 'preparedTriangles=' in row[1] else None
    if prepared is not None:
        check(0 <= prepared <= actual and prepared % 12 == 0, f'第 {line} 行提前烘焙面数与重建面数不符')
    return dict(line=line, site=int(value(row, 'site')), pages=pages[0], ms=ms, prepared=prepared,
                triangles=actual, same_band_triangles=band, spared=spared)


def total(events):
    result = {k: sum(e[k] for e in events) for k in ('triangles', 'same_band_triangles', 'spared')}
    result['prepared'] = (sum(e['prepared'] for e in events)
                          if events and all(e['prepared'] is not None for e in events) else None)
    band = result['same_band_triangles']
    return dict(calls=len(events), rebuild_ms=round(sum(e['ms'] for e in events), 2),
                spared_pct=round(100*result['spared']/band, 2) if band else None, **result)


def measure(lines):
    # UE 帧号会回绕。只并入本次帧段，保留同一地块的多次重建和未重建的命中。
    frames, contacts, events = [], 0, []
    current = None
    for i, text in enumerate(lines):
        if not any(s in text for s in ('Avenue frame ', 'Direct contact ', 'Canton service standing ')):
            continue
        prefix = re.match(r'^\[[^\]]+\]\[\s*(\d+)\]', text)
        check(prefix, f'第 {i+1} 行缺少 UE 帧号')
        frame = int(prefix[1])
        row = (i, text)
        if current and current['frame'] != frame:
            # CantonTrial 在本次更新开始时记录距上次采样的墙钟间隔。
            # 单列下一次采样，不把这个间隔当作重建耗时或 GPU 耗时。
            if 'Avenue frame ' in text and frame == (current['frame']+1) % 1000:
                current['next_sample_ms'] = number(row, 'ms')
            current = None
        if 'Avenue frame ' in text:
            continue
        if current is None:
            current = dict(frame=frame, line=i+1, contacts=[], sites=[], next_sample_ms=None)
            frames.append(current)
        if 'Direct contact ' in text:
            check(number(row, 'hit') == 1, f'第 {i+1} 行未发生直接碰撞')
            contacts += 1
            current['contacts'].append(contacts)
        else:
            event = rebuild(row)
            current['sites'].append(event)
            events.append(event)
    check(contacts and events, '没有实弹接触或固定楼段重建记录')
    for frame in frames:
        frame.update(total(frame['sites']))
    return dict(contacts=contacts, **total(events),
                peak_rebuild_ms=max(f['rebuild_ms'] for f in frames), frames=frames)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('log', type=Path)
    cli.add_argument('--json', type=Path)
    args = cli.parse_args()
    report = json.dumps(measure(read(args.log)), ensure_ascii=False, indent=2)
    print(report)
    if args.json:
        args.json.write_text(report+'\n', encoding='utf-8')
