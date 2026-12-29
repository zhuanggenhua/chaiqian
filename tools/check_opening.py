"""Validate logs from the South Street opening replay, including engine errors."""
import argparse
import csv
import math
import re
import statistics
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


def audit_rest(lines):
    """Diagnostics only. Never change a body's velocity or the physics step."""
    rows = [s for s in lines if s.startswith("BED_REST ")]
    if len(rows) != 1:
        raise ValueError("require one completed --audit-rest survey")
    values = dict(re.findall(r"(\w+)=([^ ]+)", rows[0]))
    fields = [float(values[k]) for k in ("survey_peak", "survey_up", "raw_peak")]
    if int(values["quiet_samples"]) <= 0 or not all(math.isfinite(x) and x >= 0 for x in fields):
        raise ValueError("missing quiet-body coverage or invalid velocity")
    late, upward, peak = fields
    if upward > late or late > peak:
        raise ValueError("inconsistent bed velocity observations")
    # Only associate a jump with a logged action on the very same clock
    # sample, inside the selected radius. Keep the raw count as evidence.
    inputs = {}
    jumps = matched = 0
    for line in lines:
        if line.startswith(("OPEN_INPUT ", "REST_JUMP ")):
            sample = re.search(r"\bt=(\S+)", line)
            at = re.search(r"\bat=\(([^)]+)\)", line)
            radius = re.search(r"\bradius=(\S+)", line)
            if line.startswith("REST_JUMP "):
                jumps += 1
            if not sample or not at:
                continue
            point = tuple(map(float, at[1].split(",")))
            if len(point) != 3 or not all(map(math.isfinite, point)):
                raise ValueError("invalid debris position")
            if line.startswith("OPEN_INPUT ") and radius:
                inputs[sample[1]] = (point, float(radius[1]))
            elif line.startswith("REST_JUMP ") and sample[1] in inputs:
                origin, size = inputs[sample[1]]
                matched += int(math.dist(point, origin) <= size)
    if jumps != int(values["jumps"]) or jumps != matched:
        raise ValueError(f"rest jumps={values['jumps']}, observed={jumps}, same-time in-radius inputs={matched}")
    # A deliberate hit on an old support is logged too. Check the separate
    # ten-second observation window after the last action and all handoffs.
    if late > 12 or peak > 40 or int(values["over40"]) or any(s.startswith("BED_FAST ") for s in lines):
        raise ValueError(f"excessive debris speed in replay: {rows[0]}")
    return (f", rubble peak={peak:.2f}, after settlement={late:.2f}, upward={upward:.2f} m/s"
            f", rest jumps with coincident input={matched}/{jumps}")


def check(path, survey=False, persistence=False, rest=False):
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
    if rest:
        detail += audit_rest(lines)
    if survey:
        last = samples["survey"][-1]
        if any(int(last[k]) for k in ("wait", "bulk", "tail")):
            raise ValueError("survey still has debris awaiting publication or Jolt")
        if last["score"] != end["score"]:
            raise ValueError("survey changed credited work")
        return "survey, parked=" + last["heap"] + ", stacked=" + last["stacks"] + flight_summary(lines) + detail
    return "receipt, parked=" + end["heap"] + ", pending=" + end["wait"] + ", tail=" + end["tail"] + detail


def describe_load(rows, by_frame):
    """Group adjacent samples by observed activity. Never filter the pass/fail gate."""
    fields = ("simulation_us", "ties_us", "contacts_us", "interstep_sync_us")
    if not rows or any(k not in rows[0] for k in (*fields, "active_pile")):
        return
    adjacent = [r for prev, r in zip(rows, rows[1:])
                if int(r["frame"]) == int(prev["frame"]) + 1 and int(r["physics_steps"]) > 0]
    for low, high in ((0, 100), (100, 200), (200, 400), (400, math.inf)):
        group = [r for r in adjacent if low <= int(r["active_pile"]) < high]
        if not group:
            continue
        wall = [float(r["wall_ms"]) for r in group]
        post = sorted(by_frame[int(r["frame"])] for r in group)
        # Inter-step gaps only occur between ticks. Begin/end sync include
        # scheduling and frame pacing, so do not charge them to Jolt here.
        components = []
        for key in fields:
            offset = int(key == "interstep_sync_us")
            values = [float(r[key]) / (int(r["physics_steps"]) - offset) / 1000
                      for r in group if int(r["physics_steps"]) > offset]
            if values:
                components.append(f"{key[:-3]}={statistics.median(values):.3f}")
        print(f"pile [{low},{high}) n={len(group)} process>=100ms={sum(v>=100 for v in wall)} "
              f"draw>=100ms={sum(v>=100 for v in post)} draw-p95={post[math.ceil(.95*len(post))-1]:.3f} "
              "median ms per tick or gap", *components)


def check_timing(log, trace):
    """Measure the entire collapse window, including draws during hit stop."""
    text = log.read_text(encoding="utf-8")
    if "Movie Maker mode" in text or "Done recording movie" in text or "INPUT failed=false" not in text:
        raise ValueError("need a completed unrecorded run")
    with trace.open(encoding="utf-8-sig", newline="") as file:
        rows = [row for row in csv.DictReader(file) if row["phase"] == "collapse"]
    post = trace.with_name(trace.stem + "_post.csv")
    with post.open(encoding="utf-8-sig", newline="") as file:
        draws = [(int(r["frame"]), int(r["frame_post_draw_us"])/1000) for r in csv.DictReader(file)]
    ids = [int(row["frame"]) for row in rows]
    expected = re.search(r"^FILM collapse frames=(\d+)", text, re.M)
    if not ids or not expected or len(ids) != int(expected[1]) or ids != sorted(set(ids)):
        raise ValueError("missing samples, duplicate frames or wrong log")
    if [f for f, _ in draws] != list(range(ids[0], ids[-1]+1)):
        raise ValueError("missing draw timestamps or mismatched capture")
    by_frame = dict(draws)
    # A paused script can span several real draw intervals. Don't count
    # two accumulated physics ticks across such a gap as a double step.
    double = [r for i, r in enumerate(rows) if i and ids[i] == ids[i-1]+1 and int(r["physics_steps"]) == 2]
    multi = [r for i, r in enumerate(rows) if i and ids[i] == ids[i-1]+1 and int(r["physics_steps"]) >= 3]
    if not double:
        raise ValueError("no contiguous double-step frames")
    def report(label, samples):
        values = sorted(samples)
        if any(not math.isfinite(v) or v <= 0 for v in values):
            raise ValueError("invalid timing sample")
        missed = sum(v > 1000/60 for v in values)
        p95 = values[math.ceil(len(values)*.95)-1]
        print(f"{label} n={len(values)} missed={missed} p95={p95:.3f} max={values[-1]:.3f} ms")
        return missed == 0
    print(f"post-draw mean={1000*len(draws)/sum(by_frame.values()):.2f} fps")
    describe_load(rows, by_frame)
    # These are independent comparisons to one frame's budget. Components
    # can be nested and the process and presentation clocks are distinct.
    for label, group in (("double", double), ("3+", multi)):
        if not group:
            continue
        costs = [key for key in ("simulation_us", "ties_us", "sync_us", "interstep_sync_us")
                 if key in group[0]]
        if costs:
            counts = [f"{key}={sum(float(r[key])*60 > 1e6 for r in group)}" for key in costs]
            print(f"{label} component over budget n={len(group)}", *counts)
    if multi:
        report("3+-draw", (by_frame[int(r["frame"])] for r in multi))
        report("3+-process", (float(r["wall_ms"]) for r in multi))
    return all([report("draw", by_frame.values()),
                report("process", (float(r["wall_ms"]) for r in rows)),
                report("double-draw", (by_frame[int(r["frame"])] for r in double)),
                report("double-process", (float(r["wall_ms"]) for r in double))])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--survey", action="store_true", help="require complete handoff after inspection")
    parser.add_argument("--persistence", action="store_true", help="check observed upper slabs and immediate handoff")
    parser.add_argument("--rest", action="store_true", help="require --watch-heap --audit-rest and check raw motion")
    parser.add_argument("--timing", type=Path, help="trace from --frame-trace --film-csv=FILE, with FILE_post.csv")
    parser.add_argument("--require-60", action="store_true", help="fail if any frame exceeds 1/60 s")
    parser.add_argument("logs", type=Path, nargs="+")
    args = parser.parse_args()
    if args.require_60 and not args.timing:
        parser.error("--require-60 needs --timing")
    if args.timing and len(args.logs) != 1:
        parser.error("supply exactly one log for a timing trace")
    failed = False
    for log in args.logs:
        try:
            print(log, check(log, args.survey or args.rest, args.persistence, args.rest))
            if args.timing and not check_timing(log, args.timing) and args.require_60:
                failed = True
        except (ValueError, KeyError, OSError) as error:
            print(log, error, file=sys.stderr)
            failed = True
    sys.exit(int(failed))
