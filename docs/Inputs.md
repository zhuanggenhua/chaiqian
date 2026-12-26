# 已带入网页的运行输入

- 机甲为项目 ZH-01，见 [Blender 制作脚本](../three/forge/) 和机体材质说明。钢材通道来自 Poly Haven 的 [Blue Metal Plate](https://polyhaven.com/a/blue_metal_plate) 和 [Rusty Metal Sheet](https://polyhaven.com/a/rusty_metal_sheet)。
- 广州街区为项目自建场景。[场景导出](../three/tools/export-pearl.py)生成 pearl.bin。[塔基绘制](../three/gz-lab/site.py)、[战术地图](../ue/Tools/Pearl/ChartTerrain.py)、[街区构件导出](../three/tools/export-avenue.py)分别负责地表、地图和建筑数据。周围道路和建筑为战斗调整过，不能作为测绘数据使用。
- 树、树皮、叶片和车辆由 [BuildStreetTrees](../ue/Tools/Pearl/BuildStreetTrees.py)、[TreeSurfaces](../ue/Tools/Pearl/TreeSurfaces.py)、[MakeTraffic](../ue/Tools/Pearl/MakeTraffic.py) 制作。商铺图集由 [ShopNames](../ue/Tools/Finish/ShopNames.py) 绘制，使用 Noto Sans SC 字形，未分发字体文件。
- [地表纹理出处](../three/src/surfaces/SOURCES.md)及[Poly Haven 许可](https://polyhaven.com/license)。游戏音效为项目生成和后制的 [49 项 Ogg 库](../three/src/resonance/manifest.json)，保留独立变体和循环段。未附带历史素材库和原始录音。
- 重新制作模型与地图需要原工作站的 Blender 工程、材质母版及 UE 导出数据。发布版脚本默认按相邻的 three 与 ue 目录定位。未带入编辑器私有设置与 Android 文件服务凭证。录制工具另需浏览器、Playwright、FFmpeg 或 Windows 上的 Python 依赖。
