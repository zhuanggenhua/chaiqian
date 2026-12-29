"""Compare three complete strategy_probe.gd logs from the first office."""
import json
import sys
from pathlib import Path


def run(filename):
    lines = Path(filename).read_text(encoding="utf-8-sig").splitlines()
    if any(s.startswith(("ERROR:", "SCRIPT ERROR:", "FATAL:")) for s in lines):
        raise ValueError(f"{filename} engine failure")
    rows = [json.loads(s.removeprefix("STRATEGY ")) for s in lines if s.startswith("STRATEGY ")]
    if len(rows) < 3 or rows[0]["result"] != "initial" or rows[-1]["result"] != "end":
        raise ValueError(f"{filename} incomplete input")
    end = rows[-1]
    for i, row in enumerate(rows[1:-1], 1):
        if row["slot"] != i or row["route"] != end["route"] or row["result"] != "fired":
            raise ValueError(f"{filename} unequal opportunity at slot {i}")
        if row["uses"] != i or row["escaped"] or "xyz" not in row:
            raise ValueError(f"{filename} invalid operation at slot {i}")
    if end["uses"] != len(rows)-2 or end["escaped"] or end["slot"] != end["uses"]:
        raise ValueError(f"{filename} post-observation count changed")
    return end


def compare(files):
    rows = [run(filename) for filename in files]
    routes = {row["route"]: row for row in rows}
    if len(rows) != 3 or routes.keys() != {"repeat", "spread", "mixed"}:
        raise ValueError("Expected repeat, spread and mixed")
    if len({(r["goal"], r["uses"], r["expenses"]) for r in rows}) != 1:
        raise ValueError("Different contract or budget")
    for name in ("repeat", "spread", "mixed"):
        r = routes[name]
        print(name, "uses", r["uses"], "standing", r["standing"], "cash", r["cash"],
              "goal", r["goal"], "state", r["state"], "settling", r["settling"])
    # Regression for this fixed opening budget only. No game code reads it.
    if rows[0]["uses"] == 8:
        for name in ("repeat", "spread"):
            r = routes[name]
            if r["settling"] or r["cash"] >= r["goal"] or r["cash"] >= routes["mixed"]["cash"]:
                raise ValueError(f"{name} matched the mixed route or triggered early settlement")


if __name__ == "__main__":
    compare(sys.argv[1:])
