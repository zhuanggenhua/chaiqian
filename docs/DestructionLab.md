# 南街办公楼破坏对照试验

基于主分支 `f297e51` 的 16 层办公楼，地块 `lot.x = 4400`，244 个有效开间，3,921 个构件。正式游戏从 `three/SouthStreet.html` 进入。试验单独生成 `Office.html` 和可查看数据、同机位原图的 `index.html`，不修改南街入口。

**选型建议**　沿用原工程的柱、板、连接和成组刚体。将近处的局部损伤写入构件自身坐标系内的体素。默认先试 10 cm 细化，特写再试 5 cm。当前 Three.js 工程适合继续验证这套破坏逻辑。独立游戏可用 Godot + Jolt 做下一轮动态原型。现有结果尚不足以给整款游戏的引擎排性能名次。

## 观察依据

- [交接记录](Handoff.md)与[原片笔记](Aftershock.md)说明了现有承重、二次断裂和扬尘路径。[Aftershock 作者原片](https://somethingbig.ai/post-assets/gpt-6-3-review/media/aftershock-reel.mp4)的 19.87、21.67、23.30 秒分别用来检查连续立面、中段折角和触地后仍可辨识的大块。仅据画面无法判断求解器、网格精度或每秒帧数。
- [Teardown 实机画面](https://images.cgames.de/images/gamestar/226/1_6119102.jpg)用来看破口的深度、断边、邻接墙面与散块。[官方接口](https://www.teardowngame.com/modding/api.html)区分体素形状与刚体，其中默认体素边长为 0.1 m。选用这个量级作为对照，与另一款游戏的内部实现无关。
- [NVIDIA Blast](https://nvidia-omniverse.github.io/PhysX/blast/docs/api/introduction.html)有独立的支撑块、连接和连通分组。可借鉴这个分层思路。[Godot Voxel Tools 性能文档](https://voxel-tools.readthedocs.io/en/latest/performance/)说明了网格碰撞体生成的额外开销。本试验没有运行这两个库。

## 局部破口

三次相邻命中使用 [volume.mjs](../three/lab/volume.mjs) 中的固定位置和半径。三击是一组小范围编辑，用来比较破口。整楼倒塌另用南街火箭参数，两个试验互相独立。

- 原构件调用 [blastMembers](../three/src/avenue-structure.js) 做原有遮挡和扣血，保留变色、构件消失。原游戏的激光多边形穿孔、爆炸后的支撑结算和碎屑没有计入。此组与体素组共用命中范围，移除体积不同。
- 局部模式将受损构件各自转换为 `Uint16` 网格，按构件外尺寸对齐，单元间距不超过指定值。其余构件继续实例化。缓存按三层分组，重建命中影响的组。三击只转换 15 个构件。12 击覆盖 57 个。
- 整楼模式用 24³ 的稀疏页、全局 10 cm 栅格、单元单一归属、跨页邻接和 12 m 分区合批。初始占用 2,711 页。格点量化和覆盖后 63 个钢件丢失独立编号，不能由此推断有 63 个肉眼可见的缺口。预烘焙、压缩和不同的归属策略会改变开销。
- 各体素组使用同一带扰动的球形切除和矩形面合并。[细化处理](../three/lab/rim.mjs)单独保留切面和外侧一圈的网格，依据相邻八个采样点调整共用顶点，固定未损坏外表面。按材质绘制玻璃、混凝土和金属切面。去掉小于 5 个或 40 个单元的孤立小块，未模拟这些小块的飞行。
- [查看器](../three/lab/view.js)使用南街材质程序、天空和实时阴影。左侧菜单选基准，顶栏选右侧，拖动竖线、旋转或滚轮缩放，双击楼体追加命中。整楼倒塌有原速、慢放、逐帧和时间轴。回放只恢复姿态和存活状态，未恢复原场景的全部损伤着色、碎片和烟尘。

### PC 实测

Core Ultra 7 265K、Radeon RX 6500 XT、Windows、Chrome 159.0.8154.113、ANGLE D3D11、Three.js r180、1600 × 900。静态图启用抗锯齿，关闭分屏。时间单位为毫秒。

| 方案 | 初始化 | 首击 | 三击合计 | 最慢单击 | 静态近景 / 帧 | 静态全楼 / 帧 | 体素索引 MiB | 全楼绘制次数 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 原构件 | 3.265 | 0.050 | 0.085 | 0.110 | 2.081 | 0.821 | 0 | 8 |
| 局部 10 cm | 2.260 | 1.175 | 3.940 | 2.515 | 2.368 | 0.833 | 0.042 | 16 |
| 局部 10 cm 细化 | 2.730 | 2.280 | 6.040 | 7.420 | 2.384 | 0.834 | 0.042 | 20 |
| 局部 5 cm | 3.040 | 4.850 | 12.790 | 6.710 | 2.408 | 0.852 | 0.293 | 16 |
| 局部 5 cm 细化 | 2.075 | 8.155 | 25.385 | 10.930 | 2.469 | 0.942 | 0.293 | 20 |
| 整楼 10 cm | 622.365 | 7.960 | 18.755 | 8.845 | 1.688 | 1.077 | 71.481 | 254 |

初始化、首击和三击合计取预热两轮后轮换顺序的七轮中位数。最慢单击取七轮共 21 击的最大值。初始化指 CPU 构造，不含首次着色器编译。编辑计时包含增量重建和 CPU 几何整理，不含 GPU 上传与绘制。静态渲染各预热 60 帧，再测三轮各 120 帧，每轮末读回一像素同步。只计占用数组字节，未计几何、纹理、对象、临时分配与显存。禁止由常驻数组大小推算进程总内存。

近景下整楼组能按分区剔除部分几何，254 次全楼绘制降到 178 次，其他组的完整实例批次仍提交。实测近景整楼组最快，远景优势反转。切面细化可减轻台阶感，5 cm 特写保留的细小断口更多。镜头拉远后，保留楼层线、折角与成组落地更重要。

另取 10 cm 和 5 cm 细化两档的同机位原图逐像素比较。若 8 位 RGB 任一通道相差至少 16，正面近景有 36,990 个像素不同，侧面近景为 21,941，全楼仅 325 个。把阈值换成 8 或 32，正面近景对应 44,356 或 25,827，全楼对应 476 或 134。阈值为本次分析自选。这项指标反映画面改动范围，包含阴影和抗锯齿差异，不能单独给画质打分。

分散命中在相同立面上依次平移 0、10.8、21.6、32.4 m，每处三击，共三轮。局部 10 cm 细化、局部 5 cm 细化、整楼 10 cm 的 12 击 CPU 合计中位为 20.565、91.505、78.185 ms，最慢单击为 2.520、11.050、11.890 ms。局部两组索引升至 0.163 和 1.136 MiB。三击与 12 击分开采样，最慢值会受调度与垃圾回收影响。

## 同轨迹渲染和独立刚体试验

[轨迹采样](../three/tools/collapse-trace.mjs)从南街 `makeDistrict`、`makePhysics` 和 `district.blast` 走原有逻辑，地面不挖坑，特效回调置空。第 15 帧触发南街原参数的爆破，90 Hz 步进，30 Hz 记录，180 帧。最大一次释放 107 个开间，活动楼组峰值 54，17 次折叠、14 次撕裂。相同环境重复生成的姿态文件散列一致。

[Three.js](../three/tools/compare-render.mjs) 和 [Godot](../bench/godot/benchmark.gd) 读取相同构件和姿态，以相同视角、简化 PBR、2048 阴影、无抗锯齿逐帧上传全部实例。两边各 8 次绘制，含阴影。校准了地面明暗，保留各自的材质和投影过滤差异。预热 180 帧，再测三轮各 180 帧，每轮末包含一次全屏读回。Three.js 平均 0.248 ms/帧，Godot 4.6.1 Compatibility OpenGL 平均 0.255 ms/帧。差异太小，不能据此认定引擎优劣。此处与上表渲染内容不同。

[Ammo](../three/tools/collapse-physics.mjs) 与 [Jolt](../bench/godot/stack.gd) 另测 16 个复合刚体、488 个柱板碰撞盒和静态地面。相同初始姿态、速度与重力，禁休眠，90 Hz，预热一次再测三轮各 540 步，读取每层姿态。Jolt 中位 0.185、P95 0.245 ms/步，Ammo 中位 0.323、P95 0.402 ms/步。前者为原生无窗口 Godot 物理帧间隔，含主循环，后者为 Node 22.17.1 内的 WASM 步进和姿态读取。求解器接触与惯量处理不同，未测同一组可断约束。不能将该差异外推到完整破坏或移动设备。

## 复跑

在仓库根目录运行 PowerShell。先按[首页](../README.md)安装网页依赖。只看 3D 试验场时，完成第一段即可。

```powershell
Set-Location three
$out = Join-Path $env:TEMP ('chaiqian-lab-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $out
node --random-seed=1623 tools/collapse-trace.mjs "$out/trace"
node tools/check-volume.mjs "$out/trace"
node tools/build-office.mjs "$out/trace" "$out/Office.html"
```

完整报告另需 Windows 硬件 D3D11、Chrome、Python Playwright（本次 1.65.3）、Godot 4.6.1 控制台版。保留上一段目录，依次执行，避免同时跑图形测试。将 `$godot` 指向本机控制台程序。图形测试需有硬件显示设备，本次在隔离桌面运行同一场景。

```powershell
$godot = (Get-Command godot).Source
$project = (Resolve-Path ../bench/godot).Path
$env:PLAYWRIGHT_LIB = python -c "import pathlib,playwright; print(pathlib.Path(playwright.__file__).parent/'driver'/'package')"
node tools/collapse-physics.mjs "$out/trace" "$out/ammo.json"
& $godot --headless --fixed-fps 90 --disable-vsync --path $project -- "--input=$out/trace" "--out=$out/godot-final" --jolt
& $godot --disable-vsync --max-fps 0 --resolution 1600x900 --path $project --script "$project/launch.gd" -- "--input=$out/trace" "--out=$out/godot-final"
node tools/compare-render.mjs "$out/trace" "$out/three-render"
python -B tools/measure-office.py "$out/Office.html" "$out/results"
node tools/office-report.mjs $out
```

打开 `$out/index.html` 查看结果。每次复跑请新建输出目录。报告校验姿态、元数据与网页散列，原图和 JSON 使用相对路径。移动报告时保留输出目录结构。

可选的原图差异计数使用 Pillow 和 NumPy，仅读取原尺寸图像。

```powershell
@'
import sys
from pathlib import Path
from PIL import Image
import numpy as np
def pixels(mode, view):
    with Image.open(Path(sys.argv[1]) / (mode + '-' + view + '.png')) as im:
        assert im.size == (1600, 900)
        return np.asarray(im, dtype=np.int16)[:, :, :3]
for view in ['close', 'angle', 'full']:
    delta = np.abs(pixels('coarse', view) - pixels('detail', view)).max(axis=2)
    print(view, [int((delta >= t).sum()) for t in (8, 16, 32)])
'@ | python -B - "$out/results"
```

## 下一轮决定是否移植的条件

1. 从同一份局部损伤计算残余截面和连接，接入承重、射线和简化碰撞。验证同一破口再命中、脱落后洞口随楼组旋转、碎块触地再裂。
2. 计时分开记录切除、重建、物理、上传和带烟尘的整帧。检查大范围受击和多栋连锁，局部重建按帧预算排队。
3. 在目标小游戏设备和 PC 重跑同一组交互，记录 P95、P99、最慢帧、峰值内存、同时活动刚体与落地烟尘。只有需要频繁挖穿任意位置、搬动和再次切割大量残骸时，再把专用体素运行时列为优先候选。
