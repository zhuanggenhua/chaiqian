"""Validate logs from the South Street opening replay, including engine errors."""
import argparse
import re
import sys
from pathlib import Path


def flight_summary(lines):
    # Re-crossing the threshold is a new observation, not a new fragment.
    events = []
    for line in lines:
        if not line.startswith("FLIGHT t="):
            continue
        match = re.search(r" mass=([0-9.e+-]+) .* v=\([^,]+, ([0-9.e+-]+),", line)
        if not match:
            raise ValueError("incomplete flight event")
        events.append(tuple(map(float, match.groups())))
    if not events:
        return ""
    heavy = [v for m, v in events if m >= 1]
    return (f", upward crossings={len(events)}, mass>=1 crossings={len(heavy)}, "
            f"mass>=1 peak={max(heavy, default=0):.2f} m/s")


def retained_structure(lines, end):
    """Check the first-office regression without prescribing a number of player actions."""
    rows = [dict(re.findall(r"(\w+)=([\d.-]+)", s)) for s in lines if s.startswith("REM t=")]
    if not rows or not max(int(row["top"]) for row in rows):
        raise ValueError("need --watch-remains and a moving upper structure")
    if any(int(end[k]) for k in ("bulk", "wait", "tail", "escaped")):
        raise ValueError("material still in transit at receipt or escaped below site")
    if any(line.startswith("ESCAPE ") for line in lines):
        raise ValueError("escaped structural unit")
    peak = max(float(r["area"]) for r in rows)
    last = rows[-1]
    # This is a regression threshold for this replay only. Detached
    # compound pieces do not count towards surviving section area.
    if float(last["area"]) < peak * .25 or not int(last["post"]):
        raise ValueError("upper-storey material vanished on impact")
    if int(last["groups"]) >= int(last["runs"]) or not int(last["split"]):
        raise ValueError("expected compound slabs and subsequent fracture")
    return (f", upper retained={last['top']} area={last['area']}/{peak}, "
            f"compound={last['groups']} boxes={last['runs']} split={last['split']}")


def check(path, survey=False, persistence=False):
    lines = path.read_text(encoding="utf-8-sig", errors="replace").splitlines()
    errors = [line for line in lines if re.search(
        r"^(?:ERROR|SCRIPT ERROR|FATAL|WARNING):|^INPUT failed=true|^CrashHandler", line)]
    if errors:
        raise ValueError(errors[0])
    if not any(line.startswith("INPUT failed=false ") for line in lines):
        raise ValueError("no completed input run")
    model = next((s for s in lines if s.startswith("OPEN_MODEL ")), "")
    cells = int(dict(re.findall(r"(\w+)=(\d+)", model)).get("cells", 92))
    samples = {}
    for line in lines:
        if line.startswith("SITE "):
            fields = dict(re.findall(r"(\w+)=([\d.-]+)", line))
            if int(fields["escaped"]):
                raise ValueError("escaped building unit")
            samples.setdefault(line.split()[1], []).append(fields)
    if any(line.startswith("CORNER ") for line in lines):
        rows = [s for group in samples.values() for s in group]
        if len(rows) != 4 or any(int(r["fixed"])*10 < cells*9 or int(r["retired"]) > 16 for r in rows):
            raise ValueError("missing observation or non-local corner loss")
        if survey:
            raise ValueError("corner observation has no survey")
        count = 1 + sum(line.startswith("CORNER_MORE ") for line in lines)
        if count == 3 and cells == 244:
            if not 0 < int(rows[-1]["retired"]) or int(rows[-1]["stacks"]) < 1:
                raise ValueError("multiple hits did not detach local bays or form a pile")
            if any(r["fixed"] != rows[-1]["fixed"] for r in rows[-2:]):
                raise ValueError("late propagation after local failure")
        return f"corner actions={count}, fixed=" + rows[-1]["fixed"]
    if not any(line.startswith("OPEN_END state=won ") for line in lines):
        raise ValueError("missing successful receipt")
    if not any(line.startswith("OPEN_INPUT ") and "loose=true" in line for line in lines):
        raise ValueError("no interactive fragment split")
    if not any(float(s[0]["max"]) > 0.2 and int(s[0]["fixed"])*2 > cells
               and int(s[0]["seated"]) > 0 and int(s[0]["stacks"]) > 0
               for s in samples.values()):
        raise ValueError("no measured partial settlement and rubble bearing")
    end = samples["end"][-1]
    if cells == 244:
        if "cap_bends" in end and (int(end["mid_layers"]) < 2 or int(end["mid_panels"]) < 2):
            raise ValueError("no simultaneous flexure on multiple intermediate floors")
        if not all(int(end[k]) > 0 for k in ("steel_peak", "steel_ticks", "ruptures", "anchor_loss")):
            raise ValueError("missing anchored steel, pull-out or tensile fracture")
        if "rim_peak" in end and (int(end["recessed"]) <= 0 or
                (int(end["sockets"]) > 0 and int(end["rim_peak"]) <= 0)):
            raise ValueError("missing early exposed bars or surviving inner anchors")
        # A directly carved opening can earn partial credit on a bay
        # that is still supported. Check actual dismantling separately.
        if "retired_m2" in end and float(end["retired_m2"]) <= 0:
            raise ValueError("no actual slab retirement in the complete opening replay")
        if not any(int(s["fixed"])*2 > cells and float(s["mid_bow"]) > .001
                   for group in samples.values() for s in group):
            raise ValueError("no measured mid-storey flexure before global release")
    if float(end["cleared"]) <= 0:
        raise ValueError("paid without structural clearance")
    detail = retained_structure(lines, end) if persistence else ""
    if survey:
        last = samples["survey"][-1]
        if any(int(last[k]) for k in ("wait", "bulk", "tail")):
            raise ValueError("survey still has debris awaiting publication or Jolt")
        if last["score"] != end["score"]:
            raise ValueError("survey changed credited work")
        return "survey, parked=" + last["heap"] + ", stacked=" + last["stacks"] + flight_summary(lines) + detail
    return "receipt, parked=" + end["heap"] + ", pending=" + end["wait"] + ", tail=" + end["tail"] + detail


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--survey", action="store_true", help="require complete handoff after inspection")
    parser.add_argument("--persistence", action="store_true", help="check observed upper slabs and immediate handoff")
    parser.add_argument("logs", type=Path, nargs="+")
    args = parser.parse_args()
    failed = False
    for log in args.logs:
        try:
            print(log, check(log, args.survey, args.persistence))
        except (ValueError, KeyError, OSError) as error:
            print(log, error, file=sys.stderr)
            failed = True
    sys.exit(int(failed))
