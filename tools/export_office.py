"""Rebuild the playable Godot office from South Street's own centimetre catalogue."""
import json
import shutil
from pathlib import Path

repo = Path(__file__).resolve().parents[1]
src = repo / "three" / "src"
dest = repo / "godot" / "office"
dest.mkdir(exist_ok=True)
catalogue = json.loads((src / "avenue-lots.json").read_text(encoding="utf8"))
lot = next(parcel for parcel in catalogue["lots"] if parcel["x"] == 4400)
# Same 4 x 4 address space and vacant roof bays as facade.js and structure.js.
panels = []
for cell, indices in enumerate(lot["cells"]):
    for index, key in enumerate(indices or []):
        slot, detail, _, x, y, z, w, h, d = catalogue["types"][key]
        x += (cell % 4 - 1.5) * lot["dx"]
        y += (cell // 16) * 360
        z += (cell // 4 % 4 - 1.5) * lot["dz"]
        panels.append([cell, index, slot, detail, x, y, z, w, h, d])
assert lot["floors"] == 16 and len(panels) == 3921
(dest / "panels.json").write_text("[\n" + ",\n".join(json.dumps(p, separators=(",", ":")) for p in panels) + "\n]\n", encoding="utf8")
for path in (src / "surfaces" / "mineral.webp", src / "steel-wear.webp", src.parent / "gz-lab" / "avenue" / "T_shop_names.png"):
    shutil.copyfile(path, dest / path.name)
print(dest, len(panels))
