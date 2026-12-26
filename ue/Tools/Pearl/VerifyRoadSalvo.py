"""Check repeated normal weapon shots using the packaged runtime event stream."""
from pathlib import Path
import argparse
import json
import math
from VerifyAvenue import ammo, check, number, point, read, rows, value


def count(row, key):
    n=number(row,key)
    check(n>=0 and n.is_integer(),f"第 {row[0]+1} 行 {key} 必须是非负整数")
    return int(n)


def shapes(row, expected, children=False):
    """Check emitted contours, excluding dust, caps and draw triangles."""
    stage="再劈裂" if children else "首裂"
    where=f"第 {row[0]+1} 行{stage}"
    def field(key):
        return count(row,"child"+key[0].upper()+key[1:] if children else key)
    bins={key:field(key) for key in ("tri","quad","pent","hex","sevenPlus")}
    total=sum(bins.values())
    check(total==expected,f"{where}边数分布合计 {total}，应有 {expected} 片")
    largest=field("maxSides")
    known=max((n for n,k in enumerate(("tri","quad","pent","hex"),3) if bins[k]),default=0)
    check(largest>=7 if bins["sevenPlus"] else largest==known,
          f"{where}最大边数 {largest} 与分布不符")
    check(not total or bins["tri"]<total,f"{where}的 {total} 块铺装全部是三角形")
    return dict(line=row[0]+1,pieces=total,sides=bins,max_sides=largest,
                non_triangles=total-bins["tri"])


def paving_report(row):
    total,solid,fines=(number(row,key) for key in ("newAreaM2","solidM2","finesM2"))
    check(total>0 and solid>0 and fines>=0,f"第 {row[0]+1} 行无效破面")
    # Each of the three areas is logged to the nearest 0.001 square metre.
    check(math.isclose(total,solid+fines,rel_tol=0.,abs_tol=.002),
          f"第 {row[0]+1} 行铺装面积不守恒")
    pieces=count(row,"pieces")
    check(pieces>0,f"第 {row[0]+1} 行首裂未抛出实体铺装")
    return dict(**shapes(row,pieces),new_m2=total,solid_m2=solid,fines_m2=fines)


def recut_report(row):
    splits=count(row,"recut")
    check(splits<=count(row,"airborne")+count(row,"resting"),
          f"第 {row[0]+1} 行再劈裂多于命中碎片")
    # Each binary split inherits the parent thickness. The runtime sums
    # absolute area errors, so opposite signed errors cannot cancel out.
    error=number(row,"recutErrorCm2")
    check(0<=error<=splits*.01,f"第 {row[0]+1} 行再劈裂面积不守恒")
    return dict(**shapes(row,2*splits,children=True),parents=splits,area_error_cm2=error)


def verify(log):
    lines=read(log)
    names=["Pavement","Shoulder","Excavation"]
    sights=rows(lines,"Avenue sight ",3)
    contacts=rows(lines,"Direct contact ",3)
    results=rows(lines,"Avenue result ",3)
    launches=rows(lines,"Direct launch ",3)
    inputs=rows(lines,"Avenue input ",3)
    cuts=rows(lines,"Canton paving ")
    pulses=rows(lines,"Canton rubble pulse ")
    summary,=rows(lines,"Canton pile ",1)
    rubble,=rows(lines,"Canton rubble submitted=",1)
    masks,=rows(lines,"Canton support checks=",1)
    check(number(masks,"pass")==number(rubble,"pass")==1,"掩体或碎片发布数量不符")
    check(number(rubble,"published")==number(rubble,"sleeping")+number(rubble,"moving"),"丢失碎块")
    check(len(cuts)==2,"需要两次不同路面的实际破口，第三发不应重复抛出旧路面")
    check(number(cuts[0],"prior")==0 and number(cuts[1],"prior")>0,
          "第二发缺少前次开挖记录")
    check(number(summary,"airRehit")==sum(number(x,"airborne") for x in pulses)
          and number(summary,"recuts")==sum(number(x,"recut") for x in pulses)
          and number(rubble,"revived")==sum(number(x,"resting") for x in pulses),
          "再命中事件与汇总不一致")
    paving_by_line={row[0]:paving_report(row) for row in cuts}
    recuts_by_line={row[0]:recut_report(row) for row in pulses}
    data=[]
    for i,name in enumerate(names):
        a,b,c,d=sights[i],launches[i],contacts[i],results[i]
        check(value(inputs[i],"id")==value(a,"id")==value(d,"id")==name,"控制器输入顺序不符")
        check(number(inputs[i],"isolated")==number(a,"pass")==number(d,"pass")==1,"瞄准或开火未通过")
        check(a[0]<b[0]<c[0]<d[0] and number(c,"hit")==1,"未命中实物")
        ammo(a,(3-i,4-i)); ammo(b,(2-i,3-i),"AP"); ammo(d,(2-i,3-i))
        pos=point(c,"location")
        check(math.dist(pos,point(d,"contact"))<1.,"接触坐标不一致")
        events=[x for x in pulses if c[0]<x[0]<d[0]]
        paving=[x for x in cuts if c[0]<x[0]<d[0]]
        check(len(paving)==int(i<2),"路面一次移除与对应的射击次序不符")
        if i==0:check(not events,"首发未产生碎块前已记录再命中")
        if i==1:
            check(events and events[-1][0]<paving[0][0],"第二发冲量应先于该发新碎块释放")
        data.append(dict(target=name,hit_cm=pos,floor_cm=number(d,"floor"),
            paving=paving_by_line[paving[0][0]] if paving else None,
            recuts=[recuts_by_line[x[0]] for x in events],
            mobile=sum(int(number(x,"airborne")) for x in events),
            dislodged=sum(int(number(x,"resting")) for x in events),
            split=sum(int(number(x,"recut")) for x in events)))
    check(data[1]["mobile"]>0 and data[2]["dislodged"]>0,"未实际再次命中空中碎块和沉积碎块")
    check(sum(r["split"] for r in data[1:])>0,"未发现脱落铺装二次断裂")
    check(data[2]["hit_cm"][2]<-450 and data[2]["floor_cm"]<data[2]["hit_cm"][2]-450,"末发没有在原坑下继续开挖")
    check(number(summary,"stacked")>0 and number(summary,"asphaltHits")>0,"未观察到堆叠与路面落地")
    check(number(rows(lines,"Avenue finish ",1)[0],"towerStress")==0,"街战波及广州塔")
    return dict(shots=data,areas_m2=[number(x,"newAreaM2") for x in cuts],
        stacked=int(number(summary,"stacked")),support_lost=int(number(summary,"supportLost")),
        blocks=int(number(masks,"blocked")),asphalt_impacts=int(number(summary,"asphaltHits")),
        submerged=int(number(summary,"submerged")),soil_contacts=int(number(summary,"soilContacts")))

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log",type=Path)
    parser.add_argument("--json",type=Path)
    args=parser.parse_args()
    report=json.dumps(verify(args.log),indent=2)
    print(report)
    if args.json:args.json.write_text(report,encoding="utf8")
