"""Read a continuous --commissions-test movie log and emit UTF-8 FFmetadata.

Use --frames=DIR and --write-movie at 30 fps. Pass a completed game.log
from a direct handover tour or either earlier tour (two or eight builds).
This tool does not open or write any player save or recording.
"""
import argparse
import re
import sys
from pathlib import Path


def require(ok, message):
    if not ok:
        raise ValueError(message)


def audit(log):
    require("COMMISSIONS passed=true short=false" in log and "INPUT failed=false" in log,
            "Incomplete tour")
    require("ERROR:" not in log and "COMMISSION_RESUME" not in log, "Expected a single uninterrupted run")
    balance, jobs, purchases, claims = 1800, 0, [], []
    upgraded = False
    for line in log.splitlines():
        tag = line.partition(" ")[0]
        if tag not in ("PURCHASE", "PEDESTRIAN", "COMMISSION", "COMMISSION_UPGRADE"):
            continue
        data = {k: int(v) for k, v in re.findall(r"(\w+)=(-?\d+)", line)}
        if tag == "COMMISSION_UPGRADE":
            require(jobs == 8 and not upgraded and data["level"] == 2, line)
            upgraded = True
            balance -= data["price"]
            continue
        if tag == "COMMISSION":
            jobs += 1
            require(jobs == data["stage"], line)
            require(data["extra"] == (data["gross"] // 10 if 4 in purchases else 0), line)
            require(data["credit"] == data["gross"] + data["extra"] - (240 if jobs == 1 else 0), line)
            balance += data["credit"]
        else:
            if tag == "PURCHASE":
                purchases.append(data["item"])
            else:
                require(jobs + 1 == data["stage"] and data["paid"] == min(350, balance), line)
                claims.append(data["frame"])
            balance -= data["paid"]
        require(balance == data["balance"] and balance >= 0, line)
    expected = [1, 3, 2, 4] if "play-yard-final " in log else [1, 2]
    require(jobs == 8 and purchases == expected and claims, "Missing a purchase, job or injury")
    require(upgraded, "Missing the final cannon upgrade")
    end = re.search(r"^COMMISSIONS passed=true .* company=(\d+)", log, re.M)
    require(end and int(end[1]) == balance, "Closing balance mismatch")


def original_opening(log):
    # Start shortly before the first large release. Elapsed simulation
    # time may differ from movie time during impacts, so use frame anchors
    # for every other chapter.
    falls = re.findall(r"^OPEN_RESULT t=([0-9.]+) .*? releases=(\d+) ", log, re.M)
    collapse = next((int(float(t)*30)-95 for t, n in falls if int(n) >= 60), None)
    require(collapse is not None, "No large release in the opening")
    return collapse


def timeline(log):
    audit(log)
    movies = re.findall(r"^(\d+) frames at 30 FPS", log, re.M)
    require(len(movies) == 1, "Expected one 30 fps recording footer")
    frames = int(movies[0])
    marks = {}
    for name, frame in re.findall(r"^CAPTURE play-([a-z0-9-]+) frame=(\d+)", log, re.M):
        require(int(frame) < frames, f"Capture outside movie: play-{name}")
        marks.setdefault(name, int(frame))
    rows = bool(re.search(r"^ROW_END\b", log, re.M))
    direct = bool(re.search(r"^COHESION\b", log, re.M))
    if rows:
        require(re.search(r"^ROW_END\b.*\bstate=won\b", log, re.M), "Opening row did not pass")
    if direct:
        # These are simulation events. Validate them inside the relevant
        # commission, but take movie times only from camera captures.
        opening = log.partition("CAPTURE play-sidewalk ")[2].partition("CAPTURE play-receipt-01 ")[0]
        cannon = log.partition("CAPTURE play-brief-03 ")[2].partition("CAPTURE play-receipt-03 ")[0]
        require(re.search(r"^COHESION\b[\s\S]*?^ROW_END\b.*\bstate=won\b", opening, re.M),
                "Missing opening collapse or successful handover")
        require(re.search(r"^ROW_BALL\b.*\bshot=[1-9]\d*\b", cannon, re.M), "Missing cannon shot in 03")
        require(not re.search(r"^(?:SORTED_PILE\b|ROW_RECOVERY\b|CAPTURE play-(?:salvage|works|new)-)", log, re.M),
                "Unexpected salvage or construction in direct handover tour")
        builds = set()
    else:
        builds = {1, 6} if rows else set(range(1, 9))
    salvage = rows and not direct
    visits = [name for name in marks if name.startswith("visit-")]
    order = []
    for i in range(1, 9):
        order.append(f"brief-{i:02}")
        if direct and i == 1:
            order.append("sidewalk")
            order.extend(name for name in ("load-target", "load-upper", "load-foot", "load-fall", "load-rest") if name in marks)
        if direct and i == 3 and "cannon" in marks:
            order.append("cannon")
        if rows and i in (4, 6):
            order.append(f"residents-{i:02}")
        if salvage and i in (1, 3):
            order.append(f"salvage-{i:02}")
        order.append(f"receipt-{i:02}")
        if i in builds:
            order.extend((f"works-{i:02}", f"new-{i:02}"))
    last = "yard-final" if "yard-final" in marks else "return-final"
    order.extend(("company-complete", "upgrade-quote", "upgrade-owned", *visits, last))
    previous = -1
    for name in order:
        require(name in marks and previous < marks[name], f"Missing or misordered play-{name}")
        previous = marks[name]

    # A quick handover can bring the receipt close to the previous capture.
    # Trim the lead-in so the chapter starts after that event.
    chapters = [[0, "01　拆旧办公楼" if direct else "01　地铁口腾地"]]
    previous = 0

    def chapter(name, title, lead=9):
        nonlocal previous
        require(name in marks and marks[name] > previous, f"Missing or misordered play-{name}")
        frame = marks[name]
        chapters.append([max(previous + 1, frame - lead), title])
        previous = frame

    def delivery(i, build_title, receipt_title):
        if i in builds:
            chapter(f"works-{i:02}", build_title, 22)
        else:
            chapter(f"receipt-{i:02}", receipt_title)

    chapter("sidewalk", "施工前疏导行人", 10)
    if rows:
        if direct and "load-target" in marks:
            chapter("load-target", "上层单次命中", 14)
        if direct and "load-foot" in marks:
            chapter("load-foot", "重新开工 · 观察楼体失稳" if "load-target" in marks else "布置爆破", 52)
        if direct and "load-fall" in marks:
            chapter("load-fall", "楼体整体下落", 36)
        elif "load-foot" not in marks and marks["receipt-01" if direct else "salvage-01"] - previous > 210:
            previous += 53
            chapters.append([previous, "布置爆破与楼体下落" if direct else "分层破坏与连锁倒塌"])
        if salvage:
            chapter("salvage-01", "落地后补拆混凝土", 30)
    else:
        previous = original_opening(log)
        chapters.append([previous, "楼体倒塌与补拆"])
    chapter("receipt-01", "验收与扣租", 9 if rows else 105)
    if 1 in builds:
        chapter("works-01", "回访 · 轨道建设处建站口" if rows else "新建南街站入口", 22)
    chapter("brief-02", "02　保留底商")
    chapter("quote-1", "购买切割钻", 39)
    chapter("person-claim", "行人受伤与扣款", 50)
    chapter("street-loss", "核对赔偿并返工", 20)
    delivery(2, "骑楼商街交付", "保留底商验收")
    chapter("brief-03", "03　购入钢球炮车")
    if "cannon" in marks or not rows:
        chapter("cannon", "架车与发射", 95)
    if salvage:
        chapter("salvage-03", "公交场地清理与回收", 30)
    delivery(3, "公交首末站落成", "公交场地验收")
    chapter("brief-04", "04　拆中间楼")
    if rows:
        chapter("residents-04", "消防巷开工前的住户安置")
    delivery(4, "打通消防巷", "消防巷验收")
    chapter("brief-05", "05　反弹挑战")
    delivery(5, "高架匝道交付", "反弹作业验收")
    chapter("brief-06", "06　控制邻损")
    if rows:
        chapter("residents-06", "食堂开工前的住户安置")
        rework = re.search(r"^COMMISSION_REWORK .*?frame=(\d+)", log, re.M)
        if rework and previous+30<int(rework[1])<marks["receipt-06"]:
            previous = int(rework[1])-27
            chapters.append([previous, "邻损超标 · 返工"])
    delivery(6, "回访 · 街道筹建社区食堂" if rows else "社区食堂开门", "社区食堂场地验收")
    chapter("brief-07", "07　厂区图纸与试拆")
    delivery(7, "冷库装卸区交付", "冷库装卸区验收")
    chapter("brief-08", "08　高抛入井")
    delivery(8, "新建采光庭院", "采光庭院验收")
    chapter("company-complete", "八单竣工汇总")
    chapter("upgrade-quote", "升级炮车并进场复核", 42)
    sites = ["地铁站口", "骑楼商街", "公交首末站", "消防巷", "高架匝道", "社区食堂", "冷库装卸区", "采光庭院"]
    visit_titles = {f"visit-{i:02}": "回访" + label for i, label in enumerate(sites, 1)}
    for name in visits:
        chapter(name, visit_titles.get(name, "回访已交付地块"), 30)
    chapter(last, "返回委托" if last == "return-final" else "返回公司基地", 60)
    for (start, title), (stop, _) in zip(chapters, chapters[1:] + [[frames, ""]]):
        require(0 <= start < stop <= frames, f"Chapter out of range {title}")
    return frames, chapters


def metadata(log):
    frames, chapters = timeline(log)
    title = "街区拆迁与住户安置" if re.search(r"^ROW_END\b", log, re.M) else "拆迁委托"
    if re.search(r"^COHESION\b", log, re.M):
        title = "楼体失稳与八关交付"
    rows = [";FFMETADATA1", "title=顺拆工程 · " + title]
    for (start, title), (stop, _) in zip(chapters, chapters[1:] + [[frames, ""]]):
        rows.extend(["[CHAPTER]", "TIMEBASE=1/30", f"START={start}", f"END={stop}", f"title={title}"])
    return "\n".join(rows) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    sys.stdout.buffer.write(metadata(args.log.read_text(encoding="utf8", errors="replace")).encode("utf8"))
