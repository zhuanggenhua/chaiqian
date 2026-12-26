"""Cross-check all flight queries and all collision triangle corners in a live three-shot test."""
import argparse
import json
from pathlib import Path

from VerifyAvenue import check, number, read, rows
from VerifyRebuild import measure


def verify(log):
    lines=read(log)
    summary=measure(lines)
    check(summary['contacts']==3,'未完整记录三次实弹命中')
    check((summary['prepared'] or 0)>0,'本次实战未使用预先烘焙的楼体碰撞')
    chassis=rows(lines,'Canton chassis depth ')
    check(len(chassis)>0,'缺少本次机甲投影实测')
    for part in chassis:
        check(number(part,'sections')>=1 and number(part,'shadows')==1,'机甲未合并投影')
        check(number(part,'faces')==number(part,'depthFaces')>0 and number(part,'bones')==40,
              '机甲投影面数或骨骼数据异常')
    trajectory,=rows(lines,'Canton trajectory ',1)
    counts={key:int(number(trajectory,key)) for key in (
        'traces','serialChecks','disagreements','cornerChecks','badCorners')}
    check(counts['traces']==counts['serialChecks']>0,'存在未与串行对照的飞行检测')
    check(counts['disagreements']==0,'并行碰撞未与串行结果吻合')
    check(counts['cornerChecks']>0 and not counts['cornerChecks']%3 and counts['badCorners']==0,
          '存在未核对或不一致的碰撞三角形')
    cover,=rows(lines,'Canton support ',1)
    index,=rows(lines,'Canton rubble submitted=',1)
    pieces=(index[0],lines[index[0]])
    check(number(cover,'pass')==number(pieces,'pass')==1,'掩体或碎片检查未通过')
    check(number(cover,'probes')==number(cover,'blocked')>0,'掩体拦截未通过')
    check(number(pieces,'published')==number(pieces,'submitted')>0,'发布碎片与提交数量不一致')
    return dict(**counts,chassis=[{k:int(number(row,k)) for k in ('sections','shadows','faces','depthFaces','bones')} for row in chassis],
                prepared=summary['prepared'],rebuilt=summary['triangles'],
                cover_probes=number(cover,'probes'),published=number(pieces,'published'))


if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('log',type=Path)
    cli.add_argument('--json',type=Path)
    args=cli.parse_args()
    output=json.dumps(verify(args.log),ensure_ascii=False,indent=2)
    if args.json:args.json.write_text(output+'\n',encoding='utf8')
    print(output)
