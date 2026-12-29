# 南街旧址的支承、倾覆与补拆

## 「继续破坏效果」从这里接手

正式工程 E:/zhanggenhua/temp/project/chaiqian，main。破坏效果基线 28d4044，提交前已有玩法提交 f69d70c。这里负责结构物理、Jolt、钢筋、瓦砾、破坏表现和相关性能。玩法与公司经营由另一会话维护，见 GameplayFlow.md。共用同一工作区和发布目录，先看 git status -sb、git log 和发布文件哈希。保留新改动，不要回退到基线。下方验收记录描述当时的实测版本，不代表用户已认可效果。

### 下一步，按优先级执行

1. 先复现自由挑战「南街旧址」的停手补拆。重点是让同一大片楼体倾斜后能搭到新支点或瓦砾上，出现清晰回摆、停稳，再因玩家补拆失去支撑。保留单角卸载、偏心倾覆、钢筋牵连、不规则撕裂、反弹和二次破坏。用户明确反对单纯加大底层难度、上层一碰就碎、整栋垂直下落和规则劈开。不得按命中位置或次数强制结果，也不事后修正位移或速度。
2. 先看 D:/ChaiqianReview/Current/bearing.html 及下列原片。对照第 4 次后等待与直接继续的差别。当前能局部停住并补拆，但大段重新承托回摆未达标。先在 godot/tests/stages.gd 的 --watch-panels 和 tools/check_rocking.py 记录实际接收支点身份、冲量和后续命中格，区分仍在原框架、落在其他楼板、落在瓦砾及纯钢筋悬挂。沿 godot/office/tower.gd 的 _landing、_step_feet、_sample_rubble_seat、_consume_crossings 追到 native/kernel.hpp 和 native/solver/spatial.hpp。核对失联时刻和接触持续时间，再选择改法。保留未修改的对照路线。
3. 并行目标为正式版稳定 60 FPS。当前密集接触和多物理步同步仍超预算。下文已有独立 Jolt 同负载对照，全局合并会异常弹飞。下一轮优先按物体和子形状定位冗余接触、持续唤醒和钢筋批处理开销，避免降低物理频率、砍交互或强制休眠。再验只操作首栋的多楼连锁，记录每栋独立受力。邻楼目前只有局部损伤，强连锁用例仍失败。

### 交付与样本

发布目录内 Office-Bearing-Hold.mp4 为完整补拆录像，36.5 秒局部坍塌后还有大段楼体站立，98.4 秒显示补拆后的连续弯折。Office-Bearing.mp4 为连续单侧，Office-Bearing-Base.mp4 为低位对照。三段均为正式 Win64 1600×900、30 FPS 带声音录制，已完整解码，逐次输入和结束状态与对应固定步日志一致。内置浏览器禁止控制本地 file:// 页面，复盘页按钮尚未实点验证。参考原片为同目录 rt_repeat.mp4 的 33.72 至 39.36 秒、rt_run.mp4 的 18.96 秒。交付时区分真实发布包、编辑器诊断、固定步录制和实时测量。

固定测试根目录为系统临时目录下 CodexTests/chaiqian-fd35b038ae82。复用 parcel、parcel_fps、bearing_hold、bearing_film、bearing_base 中对应用途的文件。录制辅助脚本 ship.py 在该根目录，非工程源码。用正式工程重新构建，核对 PCK 与 DLL，保留旧版 balance.html 和原始参考。每轮完成后更新本节及下方数据，说明仍未达到的物理和性能目标。

本轮目标是在同一栋楼上，让玩家看清哪个局部脱落、哪部分仍在承重，决定等一等还是补拆。打中底层可以导致全楼失稳。求解器不读取施工路线、玩家花费、奖励、操作次数和过关状态。下述量只用于游戏验证，不能作为工程参数使用。

## 生效范围

- 正式源码在 main 上，先保存 c510646，物理改动基于包含并行流程提交 787fd26 的工作目录。公司流程和报价另行维护。自由挑战首关通过 main.gd 的 individual_bays 进入 TRANSFER_OFFICE，244 格。常规多楼场景不默认使用这套异形柱目录。
- Engine 为 Godot 4.6.1 Win64 定制版。用 native/build.ps1 构建 office.windows.x86_64.dll，Godot 的 Win64 预设导出 PCK，发布入口为 D:/ChaiqianReview/Current/office_cells.cmd。对应样本的 PCK 为 DE53990C9A85BB00A087B2CF9418E8412A626B001FD114F33A7C26352E2B5AF1，DLL 为 2F9DC910A999B8F9EF51B0C230DC9EA25C772176B4E4977513B1122D79E8AB08。复测前先核对两者，保留并行开发的较新发布内容。
- 支承和移动楼层共用柱尺寸。-62 查询第二行的 z=529 表示支持 -20 目录在原来的 273 行后追加 256 行尺寸，按原始材料地址存储。17、273 行格式仍可用。新 DLL 和 PCK 应一起发布，旧 DLL 只使用默认截面。支持的首关柱为正方形。截面倍率参与刚度，塑性卸载份额自身限制在 0 到 1 内。
- 面接触使用原始体素分块的柱端与楼板表面交叠，柱或楼板被切后失效重算。底部残留的一层材料不能填满顶面的缺口。混凝土脱座后停止向原下层拟合，拉筋可继续受力。交给 Jolt 时不再附赠一次内部切割。真正的落物碰撞和二次破坏仍走接触路径。
- 新柱脚采用与重力网络一致的名义承载尺度，保留压缩历史。替换刚性脚端后，切向反力受法向压力、摩擦系数、两端的平动及转动有效质量约束。相同力反向施给接收楼板。没有为回摆写入目标角、速度或落点。非柱脚的瓦砾堆积继续使用 Jolt。
- 钢筋按同一对端点复用当步索引，截面参数变化时更新浮点残差。中间版 --audit-bridges 对照 497520 行一致。XPBD 轴向纤维只遍历非零方向，纯角向投影跳过两次无用的点旋转。

## 发布包验收

以 1600×900 运行 Win64 主场景，物理频率 90 Hz。回放通过可见表面拾取、安装和起爆操作触发。四路对照不额外指定随机种子。观察截止是 14 次。实时时间步、固定步和调试编辑器的轨迹可能不同，尤其是切口改变了下一次可拾取的表面时。

|固定步路线|操作数|清场|原框架剩余格|净收入|含时间奖|
|---|---:|---:|---:|---:|---:|
|单侧 wing|5|59%|65|5680|6920|
|中段 mid|7|49%|71|5155|6255|
|绕楼 orbit|8|58%|60|5329|6409|
|低位 base|14|4%|236|−551|仍在施工|

单角 corner0 保留 244 格。四条路线第一击后各保留 243 至 244 格。低位回放最后几次有命中残块的情况，不能解释为打穿整层后必然站立。四条路线均通过 tools/check_routes.py --office，游戏无需满足这些特定数字。普通单侧第五次后，原框架从 239 格减至 65 格。中段和绕楼走了另外两条破裂路径。

单侧第四次后增加 10 秒物理等待，再经过回放自身的观察时间，清场由 2% 增至 17%，原框架由 241 格降至 202 格。之后玩家仍能拾取受损建筑及已落块。第八次后原框架从 190 格降到 61 格，最后清场 62%，净收入 5431，含时间奖 5941。这组回放第七次后仍有 196 格。这不等于全场瓦砾静止。

在 pause-wing.log 的物理步 3228 至 3594，114 和 243 号单格有支撑并保持低速约 4.07 秒，之后仍停在原处。第五次操作离它们超过 15 米，不能把随后断裂归到这两个支点上。物理步 1506 至 1548 的两组三格共享 87 号转角，回摆 1.08° 和 1.33°，期间仍由原框架支撑。未确认同一大片楼体绕新支点摆正、停止、再由一次补拆直接触发断裂。

### 重现

所有日志和 CSV 均在项目固定测试目录。parcel 下的 final-base.log、final-mid.log、final-wing.log、final-orbit.log 对应四路。pause-wing.log 和 pause-orbit.log 分别在第四和第七次后多等十秒。单侧增加 --hold-at=4 --hold-for=10。仅回放驱动等待，求解器继续步进。

```powershell
$review = 'D:/ChaiqianReview/Current'
$test = "$env:TEMP/CodexTests/chaiqian-fd35b038ae82/parcel"
foreach ($route in 'base','mid','wing','orbit') {
    & "$review/office_cells.cmd" --headless --fixed-fps 30 --resolution 1600x900 --log-file "$test/final-$route.log" -- --stages-test --opening-replay "--entry=$route" --route-limit=14 --watch-heap --watch-remains --watch-panels --no-mcp
}
python -B tools/check_routes.py --office "$test/final-base.log" "$test/final-mid.log" "$test/final-wing.log" "$test/final-orbit.log"
python -B tools/check_rocking.py "$test/final-wing.log" "$test/final-base.log" "$test/pause-wing.log"
python -B tools/bearing_review.py "$review"
```

--watch-panels 只在需要跟踪全楼时启用。每 6 个物理步在世界空间跟踪同一组相邻三至四格。跨输入、缺失、断边、跨度和几何形状失真会终止该段。all_edges_turn 要求各相邻边高差一起反向变化，all_edges_supported 还要求新接触出现后能一直追到回程结束。承托路径会在原接头脱座、只剩拉筋、柱消失或无实际反力时截断。不能用质心平移、镜头旋转或两个不同事件的峰值拼出一次回摆。采样无法保证接触点始终是同一块瓦砾。

普通单侧三格 98、102、106 在第 5 次后出现 3.199° 同向回摆。该区段未确认新的持续承托。低位三格有新承托时的同向回摆峰值约 0.27°。原版录像 rt_repeat.mp4 第 33.72 至 39.36 秒所示的大段重新摆正尚未复现。两段 Rubble Trouble 录像由项目先前在 Poki 实玩采集，仅用于观察动作。复盘页使用各自原生帧率，保留原来的 balance.html。

## 接触与性能

单独使用同一 Win64 发布版主场景，RX 6500 XT，Vulkan Forward+，1600×900，90 Hz 物理，垂直同步关闭，显示上限 75。实时回放沿用 --entry=wing，去掉 --headless、--fixed-fps、--watch-panels，添加 --max-fps 75 --disable-vsync 和用户参数 --frame-trace --film-csv=<测试目录>/parcel_fps/wing.csv。无录制和其他本项目实例。按 tools/check_opening.py 的 check_timing 对齐绘制完成回调。记录的实时输入由主场景测试驱动发出，不是手动试玩。

- 最终实时样本 4 次操作通关，55% 清场，净收入 5694。1294 个倒塌窗绘制间隔，均值 29.24 FPS，P95 为 83.352 ms，最大 134.658 ms。连续双步 242 帧中 160 帧超 16.67 ms，P95 为 28.530 ms。三步及以上 425 帧全部超时，P95 为 90.968 ms。显示处理间隔最大为 135.768 ms。
- 活跃瓦砾至少 400 时，模拟耗时中位数 7.371 ms/步，步间同步中位数 6.154 ms。三步及以上超时帧里，423 帧的模拟本身已超预算，270 帧的同步本身已超预算，二者可重叠。未达到稳定 60 FPS。中间版的 39.44 FPS 对应另一场 8 次操作的坍塌，不应据此声称同负载性能改善。
- 在改变接触面积前，对同一路单侧输入第 6 次后等待 9 秒。可压缩柱脚出现 13 次新落座，最终剩 76 格。--rigid-landing 只让 Jolt 刚性接触接管新柱脚，剩 71 格。两组都通关，单这项修改不足以复现参考中的回摆。
- 用 native/tests/build_jolt.py 重新编译独立 Jolt 5.4 回放。输入 bed_jolt.bin，1860 个物体、7478 个盒、6 线程、每次 900 步。--bearing --replay-only 两次单步 P95 为 7.077 和 6.591 ms，双步 P95 为 14.076 和 13.108 ms，最高速度 8.408。追加 --merged 即可在回放对照全局接触合并，单步 P95 降到 4.321 和 4.751 ms，双步 P95 为 8.601 和 9.595 ms，但两次均出现 27.903 的异常高速。正式接入还需重编引擎模块并核对多子形状的命中归属，故保留原来的有限合并策略。独立落高试验未处理时 44/50 失败，启用承载修正后 0/50 失败。独立回放不包含游戏逻辑和绘制。原始数据在 parcel/replay-current.log。
- 多楼只操作首栋。逐格用 --stages-test --office-film --wide --block --banks --side-view --timing-only --chain --office-cells --sway-tail --bank-seconds=7.5 --first-height=3.55 --stagger=-0.4，固定 90 FPS。首栋释放 228 格，剩余原支承 3 格。邻栋仅收到 1 次瓦砾命中，冲量约 0.120，损失 1986 个体素，承重接触功为 0，仍有 244 格。远栋无命中，保留 244 格。chain-cells.log 的强连锁断言失败。分组模式局部和补拆对照也未触发整栋邻楼失稳。没有调整多楼通过条件或直接操作邻楼。

回归覆盖支承岛 162822 项、接触强度阶梯 70 项、自由挑战计价 117 项，以及 offset_load、spatial、office_equilibrium、socket_handoff、continuity 和 rebar。空载 360 步最大位移 0.00000284 米。
