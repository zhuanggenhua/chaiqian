"""Report real frame intervals for the South Street main scene test.

Pass directories containing game.log and times.csv from --office-film.
Use --require-60 to fail if ANY frame misses budget during the collapse or settling.
--require-overlap also requires real double-step overlap and post-draw data.
--require-chain checks that only the first site was struck and its neighbour
failed after a measured incoming contact. Recording runs are never pooled.
--require-repeat compares final physical outcomes across distinct runs.
--require-deck-parity requires a live begin, pressure and end comparison.
--require-equilibrium checks --check-equilibrium on both interacting towers.
--require-sections checks --check-sections and --check-air-boxes on both towers.
--require-tick-sites checks the paired input schedule and its exact tick IDs.
--require-glance checks the one-bank light-contact control separately.
--controls-only checks partial destruction and rest without issuing FPS results.
--require-driven N requires an observed single handoff of at least N bodies
and verifies that every release reused a dynamic RID without a mode switch.
--require-spread requires at least 80 such handoffs on one site over the run,
with fewer than 80 per physics tick on every site and across the entire block.
--require-listeners checks that every driven handoff acquired a sampler
on the same site. It also reports the first incoming hit and following frame.
"""
import argparse
from collections import Counter
import csv
import math
import re
import statistics
from pathlib import Path


def checked_log(folder):
    log = (folder / "game.log").read_text(encoding="utf-8")
    if "Done recording movie" in log or "INPUT failed=false" not in log:
        raise ValueError(f"{folder}: recorded or incomplete run")
    if "ERROR:" in log or "WARNING:" in log or "FILM_MARK end" not in log:
        raise ValueError(f"{folder}: check runtime log")
    return log


def check_deck_parity(folder):
    """Reject empty reset reports and partial or divergent callback traces."""
    log = checked_log(folder)
    fields = ("callbacks", "began", "ended", "points", "mismatches")
    totals = Counter()
    for line in log.splitlines():
        if not line.startswith("DECK_VERIFY "):
            continue
        values = dict(re.findall(r"(\w+)=(\S+)", line))
        if any(not values.get(k, "").isdecimal() for k in fields):
            raise ValueError(f"{folder}: incomplete callback comparison: {line}")
        totals.update({k: int(values[k]) for k in fields})
    if totals["mismatches"] or not all(totals[k] for k in fields[:-1]):
        raise ValueError(f"{folder}: missing or inconsistent deck contacts: {dict(totals)}")
    print(f"{folder.name}: deck contacts verified {dict(totals)}")


def check_equilibrium(folder):
    """A zero-row reset or an untouched third tower cannot validate the two active sites."""
    samples = Counter()
    for line in checked_log(folder).splitlines():
        if not line.startswith("LOAD_VERIFY "):
            continue
        fields = dict(re.findall(r"(\w+)=(\S+)", line))
        if (not fields.get("plot") or not fields.get("rows", "").isdecimal()
                or fields.get("mismatches") != "0"):
            raise ValueError(f"{folder}: failed bearing comparison: {line}")
        samples[fields["plot"]] += int(fields["rows"])
    if not samples["Office"] or not samples["Office2"]:
        raise ValueError(f"{folder}: incomplete bearing comparison: {dict(samples)}")
    print(f"{folder.name}: bearing snapshots verified {dict(samples)}")


def check_sections(folder):
    """Require live comparison of cached storeys and swept bounds, including the neighbour."""
    traces = {"SECTION_VERIFY": ("rows", "reused_levels", "rebuilt_levels"),
              "AIR_VERIFY": ("shapes",)}
    totals = Counter()
    for line in checked_log(folder).splitlines():
        marker = line.partition(" ")[0]
        if marker not in traces:
            continue
        fields = dict(re.findall(r"(\w+)=(\S+)", line))
        if (not fields.get("plot") or (marker == "AIR_VERIFY" and fields.get("mismatches") != "0")
                or not all(fields.get(k, "").isdecimal() for k in traces[marker])):
            raise ValueError(f"{folder}: invalid section or sweep trace: {line}")
        for key in traces[marker]:
            totals[fields["plot"], key] += int(fields[key])
    for plot in ("Office", "Office2"):
        for keys in traces.values():
            for key in keys:
                if not totals[plot, key]:
                    raise ValueError(f"{folder}: no {key} comparison on {plot}")
    print(f"{folder.name}: verified section reuse and swept bounds {dict(totals)}")


def windows(folder):
    log = checked_log(folder)
    with (folder / "times.csv").open(encoding="utf-8-sig", newline="") as source:
        rows = [{k: float(v) for k, v in row.items() if k != "phase"}
                for row in csv.DictReader(source) if row["phase"] == "collapse"]
    if not rows or rows[-1]["crushed"] <= 32 or rows[-1]["secondary"] < 1:
        raise ValueError(f"{folder}: incomplete collapse")
    if any(not math.isfinite(r["wall_ms"]) or r["wall_ms"] <= 0 for r in rows):
        raise ValueError(f"{folder}: invalid frame duration")
    phases = ("begin_sync_us", "interstep_sync_us", "end_sync_us")
    if any(key in rows[0] for key in phases):
        if not all(key in rows[0] for key in (*phases, "sync_us")):
            raise ValueError(f"{folder}: incomplete synchronization trace")
        for r in rows:
            parts = [r[k] for k in phases]
            if any(not math.isfinite(v) or v < 0 for v in parts) or sum(parts) != r["sync_us"]:
                raise ValueError(f"{folder}: invalid synchronization trace at frame {r['frame']}")
    rush = [r for r in rows if r["releases"] >= 1 and r["crushed"] <= 32]
    if not rush:
        raise ValueError(f"{folder}: missing release interval")
    # Do not dilute missed catch-up frames with idle/draw-only frames.
    # Keep exactly two steps distinct from a deeper catch-up spiral.
    groups = {"collapse": rows, "rush": rush,
            "rush_1": [r for r in rush if r["physics_steps"] == 1],
            "rush_2": [r for r in rush if r["physics_steps"] == 2],
            "rush_3+": [r for r in rush if r["physics_steps"] >= 3],
            "dense": [r for r in rows if r["active_pile"] >= 500]}


    if "unstable_sites" in rows[0]:
        # Intersection of the individual release-to-half-collapse windows.
        # Do not attribute the other tower's idle tail to simultaneous load.
        overlap = [r for r in rows if r["unstable_sites"] >= 2]
        groups["overlap"] = overlap
        groups["overlap_2"] = [r for r in overlap if r["physics_steps"] == 2]
        groups["overlap_3+"] = [r for r in overlap if r["physics_steps"] >= 3]
        # Partition the existing double-step population. A displaced spike
        # just after a batch is different from dense, sustained contact.
        releases = re.findall(r"^HANDOFF frame=(\d+) units=(\d+)", log, re.M)
        if releases:
            batches = {int(frame) for frame, units in releases if int(units) >= 16}
            for r in groups["overlap_2"]:
                frame = int(r["frame"])
                event = ("batch" if frame in batches else
                         "next" if frame - 1 in batches else "other")
                groups.setdefault("overlap_2_" + event, []).append(r)

    # Separate process-to-process timing from the renderer's completed
    # frames. Keep the same engine frame IDs, not the CSV row offset:
    # a phase change can occur between _process and frame_post_draw.
    post = folder / "times_post.csv"
    if post.exists():
        with post.open(encoding="utf-8-sig", newline="") as source:
            completed = {int(r["frame"]): int(r["frame_post_draw_us"]) / 1000
                         for r in csv.DictReader(source)}
        for label in ("collapse", "rush", "rush_2", "overlap", "overlap_2"):
            if label not in groups:
                continue
            measured = []
            for row in groups[label]:
                frame = int(row["frame"])
                if frame not in completed or completed[frame] <= 0:
                    raise ValueError(f"{folder}: missing post-draw time for {frame}")
                measured.append(dict(row, wall_ms=completed[frame]))
            groups["post_" + label] = measured
    return groups


def _resident_units(source, line, record):
    n = int(record["units"])
    if n <= 0 or int(record["resident"]) != n or int(record["driven"]) != n or (
            int(record["registered"]) != 0 or int(record["modes"]) != 0):
        raise ValueError(f"{source}: non-resident or switched body: {line}")
    return n


def check_spread(log_path):
    """Count all handoffs, including multiple packets in one physics tick."""
    limit = 80
    totals = Counter()
    site_ticks = Counter()
    block_ticks = Counter()
    air_peaks = {}
    fields = ("plot", "tick", "units", "resident", "driven", "registered", "modes")
    for line in log_path.read_text(encoding="utf-8").splitlines():
        if line.startswith("FLIGHT "):
            flight = dict(re.findall(r"(\w+)=(\S+)", line))
            if "plot" in flight and "peak" in flight:
                site = flight["plot"]
                air_peaks[site] = max(air_peaks.get(site, 0), int(flight["peak"]))
        if not line.startswith("HANDOFF "):
            continue
        record = dict(re.findall(r"(\w+)=(\S+)", line))
        if not all(k in record for k in fields):
            raise ValueError(f"{log_path}: incomplete handoff counters: {line}")
        plot, tick = record["plot"], int(record["tick"])
        if tick < 0:
            raise ValueError(f"{log_path}: invalid physics tick: {line}")
        n = _resident_units(log_path, line, record)
        totals[plot] += n
        site_ticks[plot, tick] += n
        block_ticks[tick] += n
    if max(totals.values(), default=0) < limit:
        raise ValueError(f"{log_path}: no site reached {limit} handoffs, totals={dict(totals)}")
    (site, site_tick), site_peak = site_ticks.most_common(1)[0]
    block_tick, block_peak = block_ticks.most_common(1)[0]
    detail = (f"totals={dict(totals)} site_peak={site_peak} plot={site} tick={site_tick} "
              f"block_peak={block_peak} tick={block_tick}")
    if site_peak >= limit or block_peak >= limit:
        raise ValueError(f"{log_path}: expected <{limit} handoffs per physics tick, {detail}")
    print(f"{log_path}: resident handoffs verified, {detail}")
    if air_peaks:
        # Occupancy is not a transition count. A detached but still
        # deforming bay need not have changed a single physics RID.
        print(f"{log_path}: peak concurrent airborne bays in structure solver {air_peaks}")


def check_listeners(folder, rows):
    log = checked_log(folder)
    plots = set(re.findall(r"^BLOCK plot=(\w+) ", log, re.M))
    driven = Counter()
    reports = {}
    contacts = {}
    for line in log.splitlines():
        if not line.startswith(("HANDOFF ", "LISTENERS ", "CHAIN frame=")):
            continue
        fields = dict(re.findall(r"(\w+)=(\S+)", line))
        plot = fields["plot"]
        if line.startswith("HANDOFF "):
            driven[plot] += int(fields["driven"])
        elif line.startswith("LISTENERS "):
            # There can be an empty report from a reset before site start.
            reports[plot] = tuple(int(fields[k]) for k in ("deferred", "attached", "driven"))
        elif int(fields["hits"]) > 0:
            contacts.setdefault(plot, int(fields["frame"]))
    if not plots or plots != set(reports) or not set(driven) <= plots or not sum(driven.values()):
        raise ValueError(f"{folder}: missing site or listener trace, use --proxy-trace")
    for plot, (deferred, attached, moved) in reports.items():
        if not (0 < deferred and 0 <= attached <= deferred and attached == moved == driven[plot]):
            raise ValueError(f"{folder}: listener mismatch {plot} {reports[plot]} vs {driven[plot]}")
    print(f"{folder.name} listener totals (deferred, attached, transferred) {reports}")
    frames = {int(r["frame"]): r for r in rows}
    for plot, frame in contacts.items():
        # sync_us is the whole frame's physics boundary time, not a timer
        # around a single contact or a narrow-phase CPU measurement.
        for n in (frame, frame + 1):
            if n in frames:
                r = frames[n]
                print(f"{folder.name} first incoming {plot} F{frame}+{n-frame} "
                      f"wall={r['wall_ms']:.3f} ms steps={int(r['physics_steps'])} "
                      f"sync={r['sync_us']/1000:.3f} ms")


def check_driven(folder, rows, minimum):
    """Correlate actual batches with wall time, including the following frame."""
    frames = {int(row["frame"]): row for row in rows}
    log = (folder / "game.log").read_text(encoding="utf-8")
    largest = 0
    for line in log.splitlines():
        if not line.startswith("HANDOFF frame="):
            continue
        record = dict(re.findall(r"(\w+)=([^\s]+)", line))
        fields = ("frame", "units", "resident", "driven", "registered", "modes", "patched", "ms")
        if not all(k in record for k in fields):
            raise ValueError(f"{folder}: incomplete handoff counters: {line}")
        n = _resident_units(folder, line, record)
        frame = int(record["frame"])
        largest = max(largest, n)
        if n < minimum:
            continue
        if frame not in frames or frame + 1 not in frames:
            raise ValueError(f"{folder}: no elapsed intervals for F{frame} and F{frame + 1}")
        elapsed = float(record["ms"])
        if not math.isfinite(elapsed) or elapsed < 0:
            raise ValueError(f"{folder}: invalid release duration")
        intervals = ", ".join(
            f"{row['wall_ms']:.3f} ms / {int(row['physics_steps'])} steps"
            for row in (frames[frame], frames[frame + 1]))
        print(f"{folder.name} F{frame} driven={n} patched={record['patched']} "
              f"handoff={elapsed:.3f} ms, wall now and next: {intervals}")
    if largest < minimum:
        raise ValueError(f"{folder}: largest observed release {largest}, required {minimum}")


def street_outcome(folder):
    """Ignore render frame IDs, scheduler counts and wall time."""
    log = (folder / "game.log").read_text(encoding="utf-8")
    fields = ("direct", "received", "rubble", "impulse", "cross_removed",
              "total_removed", "points", "work", "drift", "releases",
              "crushed", "secondary", "standing")
    outcomes = {}
    for line in log.splitlines():
        if not line.startswith("BLOCK plot="):
            continue
        values = dict(re.findall(r"(\w+)=([^\s]+)", line))
        name = values["plot"]
        if name in outcomes or values["direct"] not in ("true", "false"):
            raise ValueError(f"{folder}: invalid block result for {name}")
        for key in fields:
            if key not in values or (key != "direct" and not math.isfinite(float(values[key]))):
                raise ValueError(f"{folder}: missing or invalid {name}.{key}")
        outcomes[name] = {k: values[k] for k in fields}
    if len(outcomes) != 3:
        raise ValueError(f"{folder}: expected the three South Street sites")
    return outcomes


def paired_schedule(folder, mounted=False):
    log = checked_log(folder)
    mounts = re.findall(r"^SITE_MOUNTS bank=(-?1(?:\.0)?) step=(\d+) count=(\d+)$", log, re.M)
    if mounted and len(mounts) != 2:
        raise ValueError(f"{folder}: expected two banks of surface anchors")
    dispatch = re.findall(r"^SITE_DISPATCH bank=(-?1(?:\.0)?) index=(\d+) actual=(\d+) hit=(true|false) accepted=(true|false)$", log, re.M)
    if len(dispatch) != 8:
        raise ValueError(f"{folder}: need eight hit and acceptance reports")
    events = re.findall(r"^SITE_INPUT bank=(-?1(?:\.0)?) index=(\d+) due=(\d+) actual=(\d+)$", log, re.M)
    if len(events) != 8:
        raise ValueError(f"{folder}: expected eight paired site events")
    sign = int(float(events[0][0]))
    ticks = []
    for i, (bank, index, due, actual) in enumerate(events):
        if (int(float(bank)) != (sign if i < 4 else -sign) or int(index) != i % 4
                or int(due) != int(actual) or (ticks and int(actual) <= ticks[-1][1])):
            raise ValueError(f"{folder}: invalid paired event {i}")
        ticks.append((int(float(bank)), int(actual)))
        if dispatch[i] != (bank, index, actual, "true", "true"):
            raise ValueError(f"{folder}: scheduled site input {i} missed or was rejected: {dispatch[i]}")
    if mounts and mounts != [(events[i][0], events[i][3], "4") for i in (0, 4)]:
        raise ValueError(f"{folder}: incomplete anchors or late bank selection {mounts}")
    if sum(v['direct'] == 'true' for v in street_outcome(folder).values()) != 2:
        raise ValueError(f"{folder}: expected exactly two directly struck buildings")
    return ticks


def check_glance(folder, plots):
    log = (folder / "game.log").read_text(encoding="utf-8")
    counts = set(re.findall(r"^MATERIAL .*?carriers=(\d+)", log, re.M))
    if len(counts) != 1:
        raise ValueError(f"{folder}: expected identical office layouts")
    active = [p for p in plots.values() if p["direct"] == "true"]
    passive = [p for p in plots.values() if p["direct"] == "false"]
    if len(active) != 1 or int(active[0]["releases"]) < 1 or not any(
            int(p["received"]) > 0 and float(p["impulse"]) > 0
            and int(p["cross_removed"]) > 0 for p in passive):
        raise ValueError(f"{folder}: no actual indirect damage in light-contact control")
    for p in passive:
        if p["standing"] not in counts or any(float(p[k]) != 0 for k in ("work", "releases", "crushed")):
            raise ValueError(f"{folder}: light contact damaged a bearing")
    print(f"{folder.name}: indirect surface damage, all passive supports intact")


def check_local(folder, plots):
    """Require a real, isolated bearing loss as well as a surviving building."""
    log = (folder / "game.log").read_text(encoding="utf-8")
    counts = set(re.findall(r"^MATERIAL .*?carriers=(\d+)", log, re.M))
    if len(counts) != 1 or sum(p["direct"] == "true" for p in plots.values()) != 1:
        raise ValueError(f"{folder}: expected identical offices and one active site")
    count = int(counts.pop())
    damaged = False
    for p in plots.values():
        if p["direct"] == "true":
            continue
        if int(p["standing"])*4 < 3*count or int(p["crushed"]) >= 8:
            raise ValueError(f"{folder}: local contact propagated through a passive site")
        damaged |= (int(p["cross_removed"]) > 0 and int(p["received"]) > 0
                    and float(p["work"]) > 0 and int(p["releases"]) > 0
                    and int(p["standing"]) < count)
    if not damaged:
        raise ValueError(f"{folder}: no localized bearing loss measured")
    print(f"{folder.name}: local support loss, no global collapse")


def check_rest(folder):
    log = (folder / "game.log").read_text(encoding="utf-8")
    sample = re.findall(r"^REST_WINDOW ticks=(\d+) max_excursion_m=(\S+) peak_speed=(\S+)", log, re.M)
    if len(sample) != 1:
        raise ValueError(f"{folder}: need one complete rest window")
    ticks, travel, speed = sample[0]
    if not (int(ticks) >= 351 and 0 <= float(travel) <= .03 and 0 <= float(speed) <= .03):
        raise ValueError(f"{folder}: no sustained rest ({sample[0]})")
    if "REST_CORNERS " in log:
        tail = re.findall(r"^REST_CORNERS ticks=(\d+) samples=(\d+) supports=(\d+) max_travel_m=(\S+) peak_mps=(\S+)", log, re.M)
        if len(tail) != 1:
            raise ValueError(f"{folder}: unreadable 12-second remnant check")
        n, samples, supports, distance, peak = tail[0]
        if not (int(n) >= 1080 and int(supports)>0 and int(samples) >= int(supports)*8*1080
                and 0 <= float(distance) < .05 and 0 <= float(peak) < .05):
            raise ValueError(f"{folder}: unstable remnant {tail[0]}")
    print(f"{folder.name}: {ticks} rest ticks, excursion {100*float(travel):.3f} cm, peak {float(speed):.4f} m/s")


def check_chain(folder):
    log = (folder / "game.log").read_text(encoding="utf-8")
    plots = [dict(re.findall(r"(\w+)=([^\s]+)", x)) for x in log.splitlines()
             if x.startswith("BLOCK plot=")]
    if len(plots) < 2 or sum(p["direct"] == "true" for p in plots) != 1:
        raise ValueError(f"{folder}: expected a single active site")
    first, second = plots[:2]
    if second["direct"] == "true":
        first, second = second, first
    if (first["direct"] != "true" or int(first["releases"]) < 1 or
            int(second["received"]) <= 0 or int(second["crushed"]) < 32 or
            not float(second["work"]) > 0 or int(second["secondary"]) <= 0):
        raise ValueError(f"{folder}: missing indirect failure or secondary fracture")
    events = [dict(re.findall(r"(\w+)=([^\s]+)", x)) for x in log.splitlines()
              if x.startswith("CHAIN frame=")]
    def first_at(plot, key):
        return next((int(r["frame"]) for r in events
                     if r["plot"] == plot["plot"] and float(r[key]) > 0), None)
    times = (first_at(first, "released"), first_at(second, "hits"),
             first_at(second, "work"),
             first_at(second, "released"), first_at(second, "crushed"))
    if None in times or sorted(times) != list(times):
        raise ValueError(f"{folder}: missing or unordered chain events {times}")
    print(f"{folder.name} chain frames (release, contact, work, passive release, crush) {times}, passive {second['plot']}, "
          f"crushed {second['crushed']}, secondary {second['secondary']}")


def summary(rows):
    ms = sorted(row["wall_ms"] for row in rows)
    return (1000 / statistics.mean(ms), ms[int(.95 * len(ms))],
            ms[int(.99 * len(ms))], ms[-1], sum(t > 1000 / 60 for t in ms), len(ms))


def interval_overlaps(folder, probe):
    """Correlate an independent latency probe. Never remove a frame."""
    text = (folder / "game.log").read_text(encoding="utf-8")
    marker = re.search(r"^PACING queue=\d+ wall=([0-9.]+)", text, re.M)
    if not marker:
        raise ValueError(f"{folder}: --frame-trace required for correlation")
    with probe.open(newline="") as src:
        events = [(float(x["start"]), float(x["blocked_ms"])) for x in csv.DictReader(src)]
    t = float(marker[1])
    rush_over = overlaps = 0
    with (folder / "times.csv").open(newline="", encoding="utf-8-sig") as src:
        for row in csv.DictReader(src):
            ms = float(row["wall_ms"])
            end = t + ms / 1000
            if ms > 1000 / 60:
                hit = max((delay for at, delay in events if at < end and at + delay / 1000 > t), default=0)
                busy = (row["phase"] == "collapse" and int(row["releases"]) >= 1
                        and int(row["crushed"]) <= 32)
                stage = "rush" if busy else row["phase"]
                if busy:
                    rush_over += 1
                    overlaps += int(hit > 0)
                print(f"frame {row['frame']}  {t:.4f}..{end:.4f}  {ms:.3f} ms  overlapping call {hit:.3f} ms  {stage}")
            t = end
    print(f"rush over budget {rush_over}, overlapping probe intervals {overlaps}")
    return overlaps


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folders", nargs="+", type=Path)
    parser.add_argument("--require-60", action="store_true")
    parser.add_argument("--require-overlap", action="store_true")
    parser.add_argument("--require-chain", action="store_true")
    parser.add_argument("--require-tick-sites", action="store_true")
    parser.add_argument("--require-mounts", action="store_true",
                        help="require all paired contacts anchored before each bank fires")
    parser.add_argument("--require-repeat", action="store_true")
    parser.add_argument("--require-deck-parity", action="store_true")
    parser.add_argument("--require-equilibrium", action="store_true")
    parser.add_argument("--require-sections", action="store_true")
    parser.add_argument("--require-glance", action="store_true")
    parser.add_argument("--require-local", action="store_true")
    parser.add_argument("--require-rest", action="store_true", help="check 3.9 s of sustained rest at 90 Hz")
    parser.add_argument("--controls-only", action="store_true",
                        help="run structural checks on partial damage, with no frame-rate verdict")
    parser.add_argument("--require-driven", type=int, metavar="N")
    parser.add_argument("--require-listeners", action="store_true")
    parser.add_argument("--require-spread", action="store_true",
                        help="require 80 resident handoffs on one site, fewer than 80 per physics tick block-wide")
    parser.add_argument("--probe", type=Path, help="optional independent CSV with start (Unix seconds), blocked_ms")
    parser.add_argument("--combined", action="store_true", help="pool frames across runs with matching settings")
    args = parser.parse_args()
    if args.require_mounts:
        args.require_tick_sites = True
    if args.require_tick_sites and (args.controls_only or args.require_chain or args.require_glance or args.require_local):
        parser.error("paired site events require a separate simultaneous collapse test")
    if args.require_driven is not None and args.require_driven < 1:
        parser.error("minimum release count must be positive")
    if sum((args.require_chain, args.require_glance, args.require_local)) > 1:
        parser.error("use separate runs for collapse, local and light-contact controls")
    if args.controls_only:
        if not (args.require_rest or args.require_glance or args.require_local):
            parser.error("--controls-only needs --require-rest, --require-glance or --require-local")
        if any((args.require_60, args.require_overlap, args.require_driven, args.require_spread, args.require_chain,
                args.require_repeat, args.combined, args.probe)):
            parser.error("partial-damage controls cannot replace full-collapse tests")
    if args.require_repeat:
        logs = [(f / "game.log").stat() for f in args.folders]
        if len(logs) < 2 or len({(s.st_dev, s.st_ino) for s in logs}) != len(logs):
            parser.error("repeat comparison requires at least two distinct logs")
    reference = None
    schedule = None
    pooled = {}
    overlaps = 0
    missed = 0
    for folder in args.folders:
        if args.require_deck_parity:
            check_deck_parity(folder)
        if args.require_equilibrium:
            check_equilibrium(folder)
        if args.require_sections:
            check_sections(folder)
        if args.controls_only:
            checked_log(folder)
            groups = {}
        else:
            groups = windows(folder)
        if args.require_tick_sites:
            ticks = paired_schedule(folder, args.require_mounts)
            if args.combined and not args.require_mounts and "SITE_MOUNTS " in checked_log(folder):
                parser.error("use --require-mounts to pool anchored runs separately")
            if schedule is not None and ticks != schedule:
                raise ValueError(f"{folder}: paired input schedule changed")
            schedule = ticks
            print(f"{folder.name}: paired inputs verified {ticks}")
        if args.require_driven is not None:
            check_driven(folder, groups["collapse"], args.require_driven)
        if args.require_spread:
            check_spread(folder / "game.log")
        if args.require_listeners:
            check_listeners(folder, groups.get("collapse", []))
        if args.require_rest:
            check_rest(folder)
        if args.require_repeat or args.require_glance or args.require_local:
            result = street_outcome(folder)
            if args.require_local:
                check_local(folder, result)
            if args.require_glance:
                check_glance(folder, result)
            if args.require_repeat:
                if reference is None:
                    reference = result
                if result.keys() != reference.keys():
                    raise ValueError(f"{folder}: site list changed")
                for plot, values in result.items():
                    for key, value in values.items():
                        if reference[plot][key] != value:
                            raise ValueError(f"{folder}: {plot}.{key} changed from {reference[plot][key]} to {value}")
        if args.controls_only:
            continue
        if args.require_chain:
            check_chain(folder)
        if args.require_overlap and not groups.get("post_overlap_2"):
            raise ValueError(f"{folder}: no measured two-step overlap after drawing")
        print(f"{folder.name}   FPS    P95 ms   P99 ms   max ms    >16.667 ms")
        for name, rows in groups.items():
            if not rows:
                continue
            if args.combined:
                pooled.setdefault(name, []).extend(rows)
            fps, p95, p99, worst, over, total = summary(rows)
            print(f"{name:9} {fps:6.1f}  {p95:7.3f}  {p99:7.3f}  {worst:7.3f}    {over}/{total}")
            # Count each trace once. Later contact piles still matter after
            # the last bearing crosses the 32-point threshold.
            if name in ("collapse", "post_collapse"):
                missed += over
        if args.probe:
            overlaps += interval_overlaps(folder, args.probe)
        rush = groups["rush"]
        steps = sum(r["physics_steps"] for r in rush)
        if steps:
            print("rush us/step", " ".join(
                f"{k[:-3]}={sum(r[k] for r in rush)/steps:.0f}"
                for k in rush[0] if k.endswith("_us")))
        rows = groups["collapse"]
        print("peak active", int(max(r["active_pile"] for r in rows)),
              "secondary", int(rows[-1]["secondary"]))
    if args.require_repeat:
        print(f"Matching physical summaries for all three sites in {len(args.folders)} runs")
    if args.combined:
        print("Combined   FPS    P95 ms   P99 ms   max ms    >16.667 ms")
        for name, rows in pooled.items():
            fps, p95, p99, worst, over, total = summary(rows)
            print(f"{name:9} {fps:6.1f}  {p95:7.3f}  {p99:7.3f}  {worst:7.3f}    {over}/{total}")
        if args.probe:
            print(f"collapse process and post-draw misses {missed}, rush intervals overlapping probe {overlaps}")
    return int(args.require_60 and missed > 0)


if __name__ == "__main__":
    raise SystemExit(main())

