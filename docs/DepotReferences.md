# 顺拆工程基地的实物参考

玩家从公司采购页看单件设备，也能回到基地总览检查已购资产。总览以空车位、常驻工具柜和设备位置区分状态。近看时，爆破器和钻都由工作台支承，炮车停在带划线的车位中。完工后的调度室应能辨认连通的楼梯和外廊，分拣机的三条输送带各自对应一座料堆。

## 项目内依据

- [采购图版](../godot/office/equipment_plate.gd) 的 `_remote` 和 `_drill` 决定携带提手、钻壳、手柄、电池和螺旋钻头的轮廓与颜色。
- [爆破器](../godot/office/charge_case.gd) 沿用游戏中的封闭外壳网格，另加手提把。
- [炮车](../godot/cannon/rig.gd) 直接实例化施工时的炮车，保留其[轮胎、支脚、回转架及液压件](../godot/cannon/rig_parts.gd)。
- [基地入口](../godot/renewal/depot.gd) 分别调用[项目部](../godot/renewal/depot_office.gd)、[分拣机](../godot/renewal/depot_screen.gd)和[工具及车位](../godot/renewal/depot_tools.gd)。组 0 放永久设施和工作台，组 1、2 放调度室和分拣场，组 3、4、5 放爆破器、切割钻、钢球炮车及随等级变化的附属物。

## 参考原图

下列外部图均为自行查找、逐张目视核对。文件名对应固定测试目录 `%TEMP%/CodexTests/chaiqian-fd35b038ae82/renewal/` 下的原始文件。PDF 中的两幅图由原内嵌 JPEG 直接提取。照片仅用于判断外观、使用状态与部件关系，未导入游戏、制作贴图或上传至生成工具。

| 原图 | 出处 | 采用内容 |
| --- | --- | --- |
| [depot-office.jpg](https://www.ysjcfw.com/u/ueditor/image/20260427/c2969fda67217903834a4525cf5ef57a.JPG) | [东莞市雅顺轻钢结构有限公司，项目航拍](https://www.ysjcfw.com/gsdt/279.html) | 蓝色双坡压型板的开间、白墙板、端部斜撑和场内通道。 |
| [depot-office-side.jpg](https://www.ysjcfw.com/u/ueditor/image/20260427/b158a1f9bbaadb207f5a3db0b3736927.JPG) | [东莞市雅顺轻钢结构有限公司，项目部外立面](https://www.ysjcfw.com/gsdt/279.html) | 两层钢框的接缝、深色玻璃与上悬窗。 |
| [depot-stairs.jpg](https://www.containex.com/-/m/containex/references/images/25/77/ctx-68647/containeranlage-liverpool-2.jpg?ts=639045772937478050) | [CONTAINEX，利物浦工地办公室](https://www.containex.com/lt/en/references?id=ref00000750) | 外挂钢梯的双斜梁、踏板、平台支脚、护栏和路侧混凝土墩。 |
| [depot-fleet.jpg](https://next-ios.com/assets/img/yard-equipment-1600.jpg) | [Next IOS，设备露天存放场](https://next-ios.com/equipment-storage-yards/) | 真实设备停放间距、检修棚、周界围栏、双头灯杆和院中车辆通道。 |
| [depot-yard.jpg](https://cdn.prod.website-files.com/60cb2013a506c737cfeddf74/6a98460417ce986cb3ca7460_megasite%20feature%20image.jpg) | [EquipmentShare，Megasite 概念图](https://www.equipmentshare.com/megasite) | 分区车位线和入口视线。仅作场地布局补充。 |
| `depot-mine.jpeg` | [Finlay，883 系列实际筛分作业，第 1 页](https://www.terex.com/docs/librariesprovider4/case-studies/english-case-studies/883-ts-case-study---iron-ore.pdf#page=1) | 原图对象 24。输送带斜度、分流方向、物料落点及料堆高度。 |
| [depot-screen.jpg](https://www.terex.com/images/librariesprovider4/hotspot-images/terex-finlay-883.jpg?sfvrsn=e4da11dd_3) | [Finlay，883 产品总图](https://www.terex.com/finlay/en/products/scalpers/883) | 厂家三维示意图。筛箱相对底架、履带、上料斗和出料皮带的高度。 |
| `depot-quarry.jpeg` | [Finlay，883 产品手册，第 2 页](https://www.terex.com/docs/librariesprovider4/finlay-brochures/finlay-english-brochures/finlay-883--scalper.pdf#page=2) | 原图对象 253。厂家反侧俯视示意图。斜筛面、检修道和皮带端滚筒。 |
| [depot-tracks.jpg](https://www.terex.com/images/librariesprovider4/hotspot-video-thumbnails/terex-finlay-883-undercarriage.jpg?sfvrsn=22113df8_30) | [Finlay，履带近照](https://www.terex.com/finlay/en/products/scalpers/883) | 钢履带板绕轮、下部支承、轮间遮板与梁下管线。 |
| [depot-feed.jpg](https://www.terex.com/images/librariesprovider4/hotspot-video-thumbnails/terex-finlay-883-hopper.jpg?sfvrsn=258920bf_30) | [Finlay，入料斗近照](https://www.terex.com/finlay/en/products/scalpers/883) | 料斗外翻边、三角加强筋、开口侧板和铰接点。 |
| [depot-tools.webp](https://www.milwaukeetool.com/--/web-images/sc/a443a8909a3949cd9ef2cc8a7cfb686e?hash=d3311893f08a8d858d87fad59430b8f1&lang=en&w=200&h=200) | [Milwaukee，M18 电锤产品侧视图](https://www.milwaukeetool.com/products/details/m18-fuel-1-sds-plus-rotary-hammer/2912-20) | 厂商网页预览原图为 256×256。只核对前辅柄、夹头和握持空间。 |

场地大小、施工单位、颜色与机具比例以本项目为准。资料覆盖城市工地外部观察与停车展示。没有为室内布置、可拆装内部或设备运转流程建模，分拣设备在基地按驻场状态陈列。
