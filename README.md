# 归途 · 生存与远征

使用 **Godot 4.7.2** 制作的 Windows 单人生存探索原型。固定养护站是安全基地；从徒步寻找补给开始，修好废弃工程车，再外出运输、回收设备，逐步组成前后拼接的多层车组。

**当前可玩版：0.1.28，徒步开局与现场取得车辆。** 源码、Windows导出、原生默认入口和独立便携包已验证，证据见[当前事实](docs/ai/CURRENT.md)。已推送完整源码并发布[0.1.28 Windows便携版](https://github.com/chaoscaros/haven-expedition/releases/tag/v0.1.28)，公开下载文件的SHA256已核对一致。

**AI 接续入口：[AGENTS.md](AGENTS.md)**。玩法变化见[0.1.28说明](docs/releases/0.1.28.md)，唯一任务进度见[STATE.json](docs/ai/STATE.json)。美术依用户要求暂缓，不等于已达到参考游戏的画面水平。

## 开始游玩

拿到便携包后，**完整解压，再双击 `开始游戏.cmd`**，无需安装 Godot 或 Blender。游戏程序与同目录的 PCK 必须一起保留。远程访问使用包内 `远程预览（90秒自动关闭）.cmd`。

0.1.28 本地包：`dist/归途-可玩原型-0.1.28-Windows.zip`，已完成CRC、中文文件名、启动脚本编码与源目录外运行检查。`dist/` 不随源码仓库分发。

[下载0.1.28 Windows便携包](https://github.com/chaoscaros/haven-expedition/releases/download/v0.1.28/GuiTu-0.1.28-Windows-x64.zip) · [发布页与校验文件](https://github.com/chaoscaros/haven-expedition/releases/tag/v0.1.28)。附件名为 `GuiTu-0.1.28-Windows-x64.zip`，和本地中文文件名的包内容相同；页面的 Source code 附件用于开发，不是直接游玩的程序。

**继续旅程会保留旧存档的车辆、材料和车厢布置。** 新的徒步开局适用于“开始新的旅程”。已有进度选择重开后，会在下一次保存时被替换；想保留两个进度，先复制 `saves/` 文件夹。

## 新旅程怎么推进

1. 在养护站落脚。M 查看近郊地图，步行去补给棚、工具箱；Tab 查看20kg随身背包。
2. 沿路寻找电源组件、供油组件与启动油罐，到废弃工地检查故障工程车。三项可以一次带齐，也可分次安装；已经完成的维修会保存。
3. 完成统一检修后启动，靠近驾驶室按 E 上车，沿道路开回基地。初始没有可用主车，也不赠送车厢。
4. 驾车回来搬运之前带不走的建材，再去 A 仓库回收绞盘卷筒；回家卸货、安装 G1，获得基础拖挂能力。
5. 去 B 维修站检查空车厢轮组、解除固定，把主车倒入挂接标线并朝向出口，现场连接后亲自拖回基地。返家即可布置床柜和侧展。
6. 从 C 工业场运回机床，建立精密工坊，再选择加层、追加车厢和后续改装。

随身背包、主车货舱、基地库存分别存放。靠近主车或人与车同在基地时，才能访问货舱；背包普通材料需在基地存放。专用修车组件不会被普通配方消耗，撤回时仍保留。无车撤回只送人回家；没有燃料时仍可徒步去补给棚取油。

首车返家前保持晴冷，返家后开启冷锋预报和天气循环。固定基地提供可靠恢复，野外屋顶只减缓失温，暖车消耗燃料。路线距离、采集和维修操作已实现，**尚未用真人完整游玩验证取得首车或首厢需要多久**。

## 现有玩法与边界

- 生命、体温、食物、饮水、体力及天气；基地自由扩建、集中维修和设施整备。
- 主车驾驶、燃料、货舱和作业平台；绞盘、吊装货架、工坊与效率改装。
- 前后拼接车厢，每节1–3层，原型上限8节；每层6个安装位、每车2个外挂位。布局随车厢保存，收展和编组不会清空家具。
- 柜子和外挂增加共享货舱。暂不支持任意位置与角度装修、各柜独立库存；书桌为装饰，层间通过 E 交互换层。
- 首次运走站点独特设备后，开放该站重复回收计划；现场打包装车，返家卸货入库。
- 中文菜单、地图、背包、任务引导、本地存档和带外部守护的远程预览。

这是持续开发的原型，没有完整长期经济、居民或战斗系统。美术尚未得到用户验收；1080p稳定60帧、16GB实机、长时间行驶和 Mac Windows App 真人输入仍未验收。

## 常用操作

|操作|按键|
|---|---|
|步行 / 驾驶|WASD；步行 Shift 快走|
|观察|直接移动鼠标，无需按住右键|
|交互 / 上下车|E|
|跳跃 / 驾驶手刹|空格|
|主车平台收展 / 车组管理|X / V|
|地图 / 背包 / 建造|M / Tab / B|
|状态详情 / 任务详情|I / J|
|暂停 / 释放鼠标|Esc / F8|
|手动保存 / 性能信息|F5 / F3|

每次启动先显示自由光标。本机连续自由视角需到“画面与操作”选择，鼠标捕获模式不随存档恢复。远程预览保持窗口与自由光标，由游戏外部程序计时关闭，使用存档副本；不能把游戏内 Esc/F8 当作唯一退出保障。

更完整的第一趟路线和存档说明见[快速开始](快速开始.txt)。

## 从源码运行与导出

仓库包含游戏源码和所需素材，**不包含导出的程序、Godot编辑器或玩家存档**。拉下源码后，根目录 `开始游戏.cmd` 要先完成导出才可使用。

用 Godot **4.7.2 标准版**导入 `game/project.godot`，等待素材导入，再运行主场景。引擎使用 Compatibility 渲染。运行现有素材不需要 Blender，重新制作部分模型才需要。

PowerShell 示例，在仓库根目录执行，并把引擎路径改为自己的路径：

```powershell
$Godot = 'D:\你的工具目录\Godot_v4.7.2-stable_win64_console.exe'
& $Godot --path '.\game'
```

导出前需安装同版本 Windows 导出模板；仓库包含 `Windows Desktop` 预设：

```powershell
New-Item -ItemType Directory -Path '.\build' -Force | Out-Null
$GamePath = (Resolve-Path '.\game').Path
$OutputPath = Join-Path (Get-Location) 'build\HavenExpedition.exe'
& $Godot --headless --path $GamePath --editor --import
& $Godot --headless --path $GamePath --export-release 'Windows Desktop' $OutputPath
& $Godot --headless --path $GamePath --script 'res://tests/export_licenses.gd'
python '.\tools\package_release.py'
```

打包脚本只用 Python 标准库，输出到 `dist/`，不包含玩家存档，也不会覆盖已有同名 ZIP。

## 检查与项目结构

新流程的定向检查：

```powershell
& $Godot --headless --path '.\game' --script 'res://tests/opening_model_test.gd'
& $Godot --headless --path '.\game' --fixed-fps 60 --script 'res://tests/opening_sites_test.gd' -- --remote-preview
& $Godot --headless --path '.\game' --fixed-fps 60 --script 'res://tests/opening_scene_test.gd' -- --remote-preview
```

检查采用真实场景回调、定位测试场景和固定步进；通过不代表真人完整游玩、画面或性能合格。旧子系统检查显式使用旧版起点，新的无车开局由 opening 测试覆盖。部分历史美术测试依赖未随仓库分发的旧对照源码，不能把历史比较失败直接当作本版游戏崩溃，也不能隐去失败宣称全部检查通过。

|路径|内容|
|---|---|
|`game/scripts/`|模拟、场景、车辆、建造与界面|
|`game/assets/`|实际素材、来源与许可清单|
|`game/tests/`|模型、场景、界面和原生渲染检查|
|`tools/`|素材制作、打包与受保护的远程预览工具|
|`design/`|设计目标；具体实施状态见AI文档|
|`docs/ai/`|当前事实、唯一任务状态及接续规则|
|`docs/releases/`|按版本记录的变化、证据与限制|
|`art/reference/`|注明类型和来源的概念图及实机图|

`.godot/`、`saves/`、`logs/`、大部分 `evidence/`、`build/` 和 `dist/` 为本机产物，不随源码提交。新克隆缺少本地证据时应重跑检查，不能据文档数字声称自己已经验证。

原生画面检查沿用独立非输入桌面和限时守护，不在用户输入桌面自动捕获鼠标。CMD启动工具保留UTF-8无BOM及CRLF换行。源码目录、正式存档和历史便携包各自保留，禁止用清理命令重置已有工作。

历史变化见[0.1.27车组](docs/releases/0.1.27.md)、[0.1.26回收计划](docs/releases/0.1.26.md)和[0.1.25美术说明](docs/releases/0.1.25.md)。

## 素材与许可

第三方素材各自遵循其许可，详见[素材与许可说明](素材与许可说明.md)及素材目录清单。原创代码的统一开源许可尚待所有者决定，未将整项目标记为CC0或其他开源许可。概念参考图不是实机画面。
