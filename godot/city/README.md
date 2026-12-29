# 南街外围

在仓库根目录运行 `python tools/export_city.py --godot <Godot 4.6.1 路径>` 生成本目录的网格和纹理，需要 NumPy。原始数据包括本仓库的 `three/gz-lab/pearl.bin`、`three/gz-lab/avenue/` 下的 `street-trees.bin`、`Traffic.bin`、`Leaf.png` 与 `three/src/surfaces/paving.webp`。地表三通道的 CC0 资产出处见 [SOURCES.md](../../three/src/surfaces/SOURCES.md)。

为环绕镜头重新排列原街区，沿用建筑和桥梁原始网格，简化远处行道树的细枝、叶片及停放车辆的小零件。街面磨损、立面投影与天空的实现对应网页的 `avenue-paving.glsl`、`pearl.js`、`weathering.js` 与 `sky.js`。这里不包含主楼、碰撞体或物理逻辑。

静态街区在 `main.tscn` 的 `District` 下创建，几何以主楼地面中心为世界原点，单位为米。网格第一套 UV 储存楼层尺度和外观种子，第二套 UV 储存地块中心，桥面用零向量标记。拉远到街道或邻楼内部时，着色器按地块隐藏可能遮挡主楼的建筑，脚本同步隐藏遮挡的树、灯和车辆。判断依据为镜头至地面原点的视线，适用于当前围绕主楼的镜头。

天空和材质共用 `city.gd` 的日光方向。Forward+ 开启两级方向光阴影和屏幕空间环境光遮蔽，其他渲染器关闭这两项。原始资源导出后以 Godot 压缩资源保存在项目内，运行和打包时不需要 Python、网页工程或网络连接。

## 施工围挡与路牌

主场景的 `District` 通过 [street_works.gd](street_works.gd) 生成外围、临街翼墙和道路指示牌。每组各用一个不透明网格，复用地面纹理和同一份[材质](street_works.gdshader)。标语用系统中文字体在载入时生成三角面，随各自网格绘制。缺少中文系统字体的设备需要另行验证文字。这里的布景不参与物理或计分。炮车出场时临街两翼让开炮位和低平弹道，转到低机位时按视线隐藏可能挡住底层的布景。

三张现场照片仅用于目视分析，未嵌入游戏或交给生成工具。地点、公司标识和标语为虚构。

- [武汉友谊大道施工现场](https://www.wuhan.gov.cn/zwgk/xxgk/zdjsxm/ssqk/202011/t20201117_1503686.shtml)的[日间照片](https://www.wuhan.gov.cn/zwgk/xxgk/zdjsxm/ssqk/202011/W020201117335203581467.png)用于核对绿篱、深灰立柱、预制底座及黄黑警示带。
- [武汉市政围挡](https://www.wuhan.gov.cn/zwgk/xxgk/zdjsxm/ssqk/202011/t20201118_1504283.shtml)的[夜景照片](https://www.wuhan.gov.cn/zwgk/xxgk/zdjsxm/ssqk/202011/W020201118329261780649.jpg)用于核对文字分区、压条和柱顶灯。游戏沿用日间光照。
- [泉州丰海路施工现场](https://www.quanzhou.gov.cn/zfb/xxgk/zfxxgkzl/szjs/202608/t20260820_3321078.htm)的[街景照片](https://www.quanzhou.gov.cn/zfb/xxgk/zfxxgkzl/szjs/202608/W020260820591690505516.jpg)用于核对围挡内侧、路牌边框与悬臂支撑。
