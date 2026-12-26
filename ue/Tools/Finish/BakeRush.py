"""Bake the project Rush review in UE chest coordinates, metres to cm.
python Tools/Finish/BakeRush.py path/to/Rush.npz
"""
import sys
from pathlib import Path
import numpy as np
from scipy.spatial.transform import Rotation

data = np.load(sys.argv[1])
body = data["Body"]
basis = np.array([[0,-1,0],[1,0,0],[0,0,1]])
rows = []
for n in range(186):
    def rotation(k):
        return data[k][n,:3,:3]
    chest = rotation("Body") @ basis
    inverse = chest.T
    shoulder = data["UpperR"][n,:3,3]
    upper = inverse @ rotation("UpperR") @ basis
    fore = inverse @ rotation("ForeR") @ basis
    wrist = rotation("ForeR").T @ (data["Palm"][n,:3,3] - data["ForeR"][n,:3,3])
    palm = inverse @ rotation("Palm")
    socket = inverse @ rotation("Socket")
    mount = inverse @ (data["Socket"][n,:3,3]-shoulder)
    assert np.allclose(mount, [-29,-14,-11])
    if n >= 29:
        assert np.allclose(data["Palm"][n],data["Maul"][n])
    def fmt(v):
        return ",".join(f"{x:.9f}" for x in v)
    def quat(m):
        return "FQuat("+fmt(Rotation.from_matrix(m).as_quat())+")"
    rows.append("    {"+",".join(map(quat,[chest,upper,fore,palm]))+",FVector("+fmt(wrist*100)+")},")
out = Path("Source/MechaMayhem/RushTrack.inl")
out.write_text("// Generated with Tools/Finish/BakeRush.py from the ZH-01 review, source rate 24 fps.\n"+"\n".join(rows)+"\n",encoding="utf8")
