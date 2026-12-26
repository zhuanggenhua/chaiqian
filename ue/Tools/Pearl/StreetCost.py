"""对齐实战的三次接触、帧号回绕和可选的 Unreal Insights 游戏线程事件。"""
import argparse
import csv
import json
from math import ceil
from pathlib import Path
import re
from statistics import mean

from VerifyAvenue import check, number, read, rows
from VerifyDaylight import timing


def frame(lines,row):
    return int(re.search(r"\]\[\s*(\d+)\]", lines[row[0]])[1])


def samples(lines):
    cuts=rows(lines,"Direct contact ",3)
    check(all(number(row,"hit")==1 for row in cuts),"未发生三次真实碰撞")
    ticks=rows(lines,"Avenue frame ")
    check(all((frame(lines,b)-frame(lines,a))%1000==1 for a,b in zip(ticks,ticks[1:])), "日志帧不连续")
    # The sample recorded at tick n+1 includes work issued in tick n.
    pending=[next(i for i,row in enumerate(ticks) if row[0]>contact[0] and frame(lines,row)!=(frame(lines,contact))) for contact in cuts]
    check(all(frame(lines,ticks[k])==(frame(lines,c)+1)%1000 for k,c in zip(pending,cuts)),"接触帧无后续帧时")
    return ticks,pending


def cost(log,events):
    lines=read(log)
    ticks,pending=samples(lines)
    summary=dict(source=str(log),windows=timing(lines),contact=[])
    for k,end in zip(pending,pending[1:]+[len(ticks)]):
        span=ticks[k:end]
        ms=sorted(number(row,"ms") for row in span)
        summary["contact"].append(dict(frames=len(ms),fps=round(1000/mean(ms),1),
            impact_ms=number(span[0],"ms"),p95_ms=ms[ceil(len(ms)*.95)-1],
            peak_ms=max(ms),over_33ms=sum(t>1000/30 for t in ms),over_50ms=sum(t>50 for t in ms)))
    index=rows(lines,"Canton rubble submitted=",1)[0][0]
    r=(index,lines[index])
    summary["rubble"]={key:number(r,key) for key in ("submitted","published","moving","sleeping","peakMoving","peakMs")}
    check(number(r,"pass")==1,"碎片发布或掩体探测失败")
    if not events:return summary
    with events.open(encoding="utf-8-sig",newline="") as f:
        gt=[x for x in csv.DictReader(f) if x["ThreadName"]=="GameThread"]
    frames=[x for x in gt if x["TimerName"]=="Frame"]
    check((len(frames)-1)%1000==frame(lines,ticks[-1]),"尾帧与追踪不同步")
    start=len(frames)-len(ticks)-1
    check(start>=0,"追踪缺少游戏开始")
    delta=sorted(abs(float(frames[i+start]['Duration'])*1000-number(t,"ms")) for i,t in enumerate(ticks))
    check(delta[len(delta)//2]<1.,"逐帧时间与追踪不匹配")
    for out,k,end in zip(summary["contact"],pending,pending[1:]+[len(ticks)]):
        lo,hi=float(frames[k+start]["StartTime"]),float(frames[end+start]["StartTime"])
        accum={}
        for e in gt:
            name=e["TimerName"]
            if name=="Frame" or not lo<=float(e["StartTime"])<hi:continue
            a=accum.setdefault(name,[0,0.])
            a[0]+=1
            a[1]+=float(e["Duration"])*1000
        out["inclusive_do_not_sum"]={k:dict(calls=n,ms_per_frame=round(ms/out["frames"],3))
                                        for k,(n,ms) in sorted(accum.items())}
    return summary


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log",type=Path)
    parser.add_argument("--events",type=Path)
    parser.add_argument("--json",type=Path)
    args=parser.parse_args()
    report=json.dumps(cost(args.log,args.events),indent=2,ensure_ascii=False)
    if args.json:args.json.write_text(report,encoding="utf8")
    print(report)
