# 归途 · 生存与远征

一款使用 **Godot 4.7.2** 制作的 Windows 单人生存探索游戏。以固定养护站为安全基地，驾驶能够随时展开、收起的工程车外出，回收设备、升级车辆，再把新的建设能力带回家。

**当前版本：0.1.18，可玩原型，仍在开发。** 画面、场景细节和内容量尚未达到成熟商业游戏水平。

## 下载直接游玩

**[下载 Windows 64 位便携包](https://github.com/chaoscaros/haven-expedition/releases/download/v0.1.18/GuiTu-0.1.18-Windows-x64.zip)** · [版本说明与文件校验](https://github.com/chaoscaros/haven-expedition/releases/tag/v0.1.18)

完整解压后，双击 **`开始游戏.cmd`**。便携版不需要安装 Godot 或 Blender。远程访问可使用包内的 **`远程预览（90秒自动关闭）.cmd`**。

## 已实现内容

- 生存状态：生命、体温、食物、饮水、体力，以及随时间变化的寒冷与风雪。
- 基地建设：扩建构件、放置设施、修理与整备；固定基地是主要安全区。
- 车辆探索：驾驶、燃料、货舱、收展作业平台，以及绞盘、吊装货架和效率改装。
- 回收流程：从近镇仓库、维修站、旧工业场带回设备，解锁工坊与后续升级。
- 中文界面：主菜单、行装、地图、基地整备与引导目标。
- 本地存档，以及带外部限时关闭保障的远程预览入口。

## 从源码运行

本仓库包含源码和游戏所需素材，**不包含导出的游戏程序、Godot 编辑器或玩家存档**。直接下载源码后，根目录的 `开始游戏.cmd` 需要先完成下方导出步骤才能使用。

1. 克隆或下载完整仓库。
2. 使用 Godot **4.7.2 标准版**导入 `game/project.godot`，等待首次素材导入完成。
3. 在编辑器中运行主场景 `game/main.tscn`，或使用下方命令行。

PowerShell 示例，请先把引擎路径改为自己的路径：

```powershell
$Godot = 'D:\你的工具目录\Godot_v4.7.2-stable_win64_console.exe'
& $Godot --path '.\game'
```

引擎使用 Compatibility 渲染。运行现有素材不需要安装 Blender；只有重新制作部分模型时才需要 Blender 和相应制作脚本。

## 导出 Windows 可玩版

先在 Godot 中安装与引擎版本一致的 Windows 导出模板。仓库已包含 `Windows Desktop` 导出预设。

在仓库根目录执行：

```powershell
$Godot = 'D:\你的工具目录\Godot_v4.7.2-stable_win64_console.exe'
New-Item -ItemType Directory -Path '.\build' -Force | Out-Null
$GamePath = (Resolve-Path '.\game').Path
$OutputPath = Join-Path (Get-Location) 'build\HavenExpedition.exe'
& $Godot --headless --path $GamePath --editor --import
& $Godot --headless --path $GamePath --export-release 'Windows Desktop' $OutputPath
```

导出后，双击 **`开始游戏.cmd`**。`build/HavenExpedition.exe` 与 `build/HavenExpedition.pck` 必须同时保留。便携版运行不需要安装 Godot 或 Blender。

如需重新生成引擎许可清单和便携 ZIP，在根目录继续执行：

```powershell
& $Godot --headless --path '.\game' --script 'res://tests/export_licenses.gd'
python '.\tools\package_release.py'
```

打包只使用 Python 标准库；输出位于 `dist/`，不会打入玩家存档。

## 基本操作

| 场景 | 操作 |
|---|---|
| 步行 | WASD 移动，Shift 快走，空格跳跃 |
| 观察 | 移动鼠标转视角，无需按住右键 |
| 交互与上下车 | E |
| 驾驶 | WASD，空格手刹，X 收展 |
| 基地与物品 | B 建造，M 地图，Tab 行装 |
| 暂停与退出保障 | Esc 暂停，F8 释放鼠标 |
| 保存与性能信息 | F5 保存，F3 性能信息 |

本机连续自由视角需在主菜单的“画面与操作”中选择。每次启动先显示自由光标，不从存档自动恢复鼠标捕获。

远程桌面使用 **`远程预览（90秒自动关闭）.cmd`**：导出程序存在后，该入口使用独立副本和游戏外部守护进程，90 秒后结束本次预览，不覆盖正式存档。它与本机连续自由视角有区别，不能将某一机器的检查结果当成所有远程客户端都已验收。

更完整的第一趟路线、升级和操作说明见 [快速开始](快速开始.txt)。

## 项目结构

| 路径 | 内容 |
|---|---|
| `game/scripts/` | 生存、车辆、世界、建设与界面逻辑 |
| `game/assets/` | 游戏实际使用的模型、纹理、图像及来源清单 |
| `game/data/` | 游戏数据 |
| `game/tests/` | 自动检查和原生渲染检查脚本 |
| `tools/` | 模型制作、素材处理、导出打包与远程预览工具 |
| `design/` | 首轮设计、初始数值、探索升级与待定项 |
| `art/reference/` | 美术方向参考，**不代表实机画面** |
| `build/LICENSES.txt` | 引擎与第三方素材许可说明 |

`.godot/` 导入缓存、`saves/` 存档、`logs/` 日志、`evidence/` 本机检查记录与历史备份、`dist/` 发布包、测试生成目录均不提交。素材旁的 `.import` 导入设置与 `.uid` 文件会保留。

## 检查与开发注意事项

基础检查示例：

```powershell
New-Item -ItemType Directory -Path '.\evidence' -Force | Out-Null
& $Godot --headless --path '.\game' --script 'res://tests/simulation_test.gd'
& $Godot --headless --path '.\game' --script 'res://tests/title_ui_test.gd'
& $Godot --headless --path '.\game' --script 'res://tests/inventory_ui_test.gd'
```

部分美术回归脚本依赖本机 `evidence/` 中的旧版本对照源码；这些历史备份不在仓库内，不能据此宣称新克隆可以直接运行全部历史测试。制作脚本也可能引用未提交的原始下载，正常运行游戏只需仓库中已经生成的素材。

`tools/render_visual_review.ps1` 的引擎路径仍为开发机配置，其他机器需先调整。原生画面检查采用独立非输入桌面和限时守护；不要在远程会话中随意改成捕获鼠标的自动化测试。

Git 属性会保留 CMD 和 PowerShell 启动工具的原始字节。请保留 CMD 的 UTF-8 无 BOM 与 CRLF 换行，避免启动解析问题。

## 当前版本与已知限制

0.1.18 更新了优化后的冷杉模型、摄影天空、冷灰菜单与 HUD、炉体倒角和石台材质。为避免车辆展开时出现长帧，默认不启用新增室内位置阴影及全屏环境遮蔽。

开发机在 1280×720、60 FPS 上限的晴天与风雪短路线检查中平均约 60 FPS；这是特定硬件、每段 16 秒并排除前 2 秒预热的记录，不代表所有显卡、16 GB 机器、远程连接或长时间游玩结果。地形层次、道路、建筑造型和植被距离切换仍需要完善。

## 素材与许可

详见 [素材与许可说明](素材与许可说明.md)。第三方素材按各自许可使用，来源、校验值与制作说明保存在素材目录。原创代码的统一开源许可尚待项目所有者确定；没有将整个项目标记为 CC0 或其他开源许可证。
