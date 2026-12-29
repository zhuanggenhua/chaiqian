"""Build the bearing comparison from the shared, independently timed players."""
import json
import sys
from pathlib import Path


CUTS = [
    ["同一开局，何时补拆", 4, 13.3, 3, 13.3,
     "前四次操作相同。左边多等十秒，右边继续施工。先看左侧框架能留住几层，再看第八次操作后的变化。"],
    ["局部坍塌", 1, 33.72, 4, 23.5,
     "原版左侧楼块倾斜再回摆。南街的局部结构先脱落，大部分上层仍由其余框架承重。"],
    ["继续补拆", 4, 36.5, 4, 90.0,
     "同一局的两个时刻。第五次操作前仍有大段楼体站立。第八次操作后停手，观看后续连锁。"],
    ["单侧失衡", 1, 33.72, 3, 19.5,
     "看屋顶和侧墙。左边的大段墙体向右倾，右边的楼体向左偏转，较完整的右侧框架继续弯曲。"],
    ["回程与撕裂", 1, 37.6, 3, 21.6,
     "左边回到接近水平。右边楼板与柱的运动逐渐分开，部分仍有钢筋牵连。这里还没有同等幅度的整段回摆。"],
    ["局部承托", 0, 18.96, 2, 9.0,
     "左边下沉后由下方残块托住。右边为低位连续施工，观察开口上方的楼板和后排仍在承重的区域。"],
    ["同一花费", 2, 16.5, 3, 16.5,
     "两边都用到第五次。沿缺口向上看，低位路线的楼板继续承重，单侧路线的上部开始偏转。"],
    ["停手之后", 2, 44.0, 3, 29.0,
     "低位路线停在第十四次，楼体仍有支撑。单侧路线第五次之后停止输入，后续落物和残骸继续接触。"],
    ["落稳与结算", 1, 39.36, 3, 38.0,
     "左边重获支撑后还要继续拆。右边的自由挑战达到验收条件，画面仍保留未拆除的结构。"],
    ["两条路线从头看", 2, 0, 3, 0,
     "左边沿同一立面拆低层，右边在一侧的不同楼层施工。两段都是正式版的固定步输入回放。"],
]


def main(folder):
    path = folder / "bearing.html"
    if path.is_symlink() or folder.resolve() != folder.absolute():
        raise ValueError(path)
    text = Path(__file__).with_name("balance_review.html").read_text(encoding="utf-8")
    text = text.replace("Office-Balance", "Office-Bearing")
    text = text.replace("楼体失衡后，停手还是再拆？", "楼体失衡后，哪里还能承重？")
    end = text.index("\n];", text.index("const clips="))
    text = text[:end] + ",\n ['Office-Bearing-Hold.mp4','南街 · 停手后补拆',30]" + text[end:]
    text = text.replace("<footer>", '<footer><a href="Office-Bearing-Hold.mp4">停手后补拆</a> · ')
    for name in ("Office-Bearing.mp4", "Office-Bearing-Base.mp4", "Office-Bearing-Hold.mp4", "rt_run.mp4", "rt_repeat.mp4"):
        if name not in text or not (folder / name).is_file():
            raise FileNotFoundError(name)
    start = text.index("const cuts=")
    end = text.index("const play=", start)
    payload = json.dumps(CUTS, ensure_ascii=False, indent=1)
    page = text[:start] + "const cuts=" + payload + ";\n" + text[end:]
    path.write_text(page, encoding="utf-8")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
