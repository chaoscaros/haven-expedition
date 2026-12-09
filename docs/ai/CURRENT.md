# 当前事实与接续环境

日期：2026-12-08，America/New_York。当前本地可玩版 **0.1.29**，修复普通启动误用自由光标导致的边缘限制。普通本机进入游戏捕获并隐藏鼠标，远程预览仍不捕获；F8保持应急自由光标。

本地便携包已验证；[GitHub 0.1.29](https://github.com/chaoscaros/haven-expedition/releases/tag/v0.1.29)已发布，源码提交`d5d12dde5eac1dce5eae145535fb0707a838505c`已推送main，公开附件实际下载SHA256一致。包88,625,563字节，SHA256 `81ea1e58b7706bdb2f049fdcc7144aa9035f87032fdd404bf251f660eca6f6a1`。原生隔离194项、远程125项、HUD57项、开局118项、保存入口19项及本机无窗口40项通过；物理鼠标/RDP手感仍待真人重试。详见[0.1.29](../releases/0.1.29.md)与[校验清单](../releases/0.1.29-校验.json)。

正式存档和两份守护哈希未改。下一步G28-10；本轮不涉及存档格式或玩法改变。以下0.1.28是历史开发与发布证据。

## 历史0.1.28记录

日期：2026-12-02，America/New_York。根目录 `D:/project/temp/haven-expedition`。先读[项目入口](../../AGENTS.md)与[唯一任务状态](STATE.json)。

Windows原生Godot 4.7.2 Compatibility。当前源码、导出和本地便携包均为 **0.1.28**。包 `dist/归途-可玩原型-0.1.28-Windows.zip`，88,625,279字节，SHA256 `ec14ee882bf1d6acdcdaa6e8696fbf8b1abccdb0910f8c9ea4cbdcbab552d48d`。完整解压双击开始游戏.cmd，不需要开发工具。旧0.1.27包保留。源码已推送origin/main，版本标签v0.1.28对应`c47f970b86d30c139933b9de78edaef07f1bc5ac`；[GitHub Release](https://github.com/chaoscaros/haven-expedition/releases/tag/v0.1.28)已公开发布。在线附件`GuiTu-0.1.28-Windows-x64.zip`与本地中文名包字节相同，已匿名实际下载并核对大小和SHA256。发布回执见[发布记录](../releases/0.1.28-发布记录.md)。

## 已实现的成长流程

新旅程无自有主车/车厢。住所落脚→近郊补给与工具→搜齐电源/供油/启动油→工地统一检修→首次驾驶返家→建材运输→A卷筒安装G1→B现场解除固定并对位挂接首厢→拖回家布置/侧展→C机床工坊解锁加层和追加。首批货物实际入库才完成运输目标；待交付和撤回缓存优先提示返家/取回，首厢返家优先，允许跳过可选路线自由探索。

随身背包20kg、主车货舱、基地库存独立。任务组件保护，维修进度存档；补给棚回家存放后可重复走，零燃料仍可补救。新档修理包最多4、食水最多6，防可选制造堵住必需物品。首车返家前天气平稳，此后开始正常冷锋预报。未拥有车时撤回不生成或搬回故障车。缺少整套进度字段的旧档迁移保留已有车、材料、车厢与家具；不强迫重开。

核心源码：`opening_model.gd`进度结构/目标、`simulation.gd`原子交易/保存迁移、`opening_sites.gd`近郊实体/待回收车厢、`opening_flow.gd`实际距离/工作交互/背包模型、`main.gd`输入/场景/读档/撤回接入。车组结构继续由`caravan_model.gd`、`caravan_visual.gd`、`caravan_view.gd`负责。没有CodeGraph索引，使用当前源码定向检查。

## 本轮证据与限制

汇总 `evidence/G28-final-verification.json`；28组检查共3968项，索引 `evidence/g28-final-tests.json`（含17项诊断）。新增模型348、场景118、场景几何127、连续旅行67项通过。连续实际物理步行476.27m、驾驶330.01m，12油返家剩8.89；未传送，固定步进8738帧。自动移动约2.4分钟，不含真人搜索、阅读和施工等待，**不代表原设计25–60分钟目标已达到**。

历史`art_contract_test`与0.1.2做严格同一性对照，95项中4项失败仍保留；`evidence/g28-historical-contract-audit.json`核对世界源码与0.1.27冻结相同、三个函数在本轮前已不同于历史许可，其中鼠标移动/光标策略本轮未改，仅X/H/L新增ownership门槛。没有删掉失败断言后声称所有历史测试全绿。

原生7张图来自隔离非输入桌面与独立30秒守护，`evidence/private-render-g28-opening-r2/`、`evidence/private-render-g28-trailer-final/`，受版本管理的图见`art/reference/v0.1.28/actual/manifest.json`。导出默认入口原生验证 `evidence/private-render-g28-exported-title-final/`；源目录外完整解压默认入口运行120帧，`evidence/portable-v0128-final-runtime.json`。241个生产文件冻结后未漂移。正式存档与守护未改。

画面暂缓不代表审美认可。尚未验收真人完整节奏、1080p稳定60帧、16GB实机、长期车组行驶或Mac Windows App实际输入。车厢仍为每层6安装位、共享货舱、E换层；任意位置旋转、独立容器和乘梯动画不是本版已完成内容。旧版本事实详见[0.1.27](../releases/0.1.27.md)。

## 下一步与环境保护

本次G28-00/G28-05已完成。下一项G28-10为深化车厢布置与设备用途；先尊重用户试玩反馈，核对STATE，不把待做功能描述成已实现。美术仍暂停。

Godot `D:/GameDevTools/Godot/4.7.2/Godot_v4.7.2-stable_win64_console.exe`，Blender `D:/GameDevTools/Blender/4.5.17/blender.exe`，Python `C:/Program Files/python/python.exe`。源备份 `evidence/g28-prechange/manifest.json`，测试/文档备份另见同级g28-prechange-tests/docs。正式档SHA `f4dbf52d71abddb77755968088ff0e3303ce0a3123a0be34db32ee2b69166099`，远程守护SHA `1db185161383068562b738a89a373164126f7ae4a67dda0c619f948b728762f5`；用户游玩可能改变存档，不能强制恢复旧哈希。

本次累积源码与素材已提交；后续继续保护新增工作，禁止reset/clean。不得在输入桌面自动运行捕鼠游戏、SwitchDesktop或改守护方便截图。原生检查保留外部限时退出；本轮观察输入桌面Default前后不变，无AllowDisconnected。启动CMD保持UTF-8无BOM/CRLF。evidence/build/dist大多不随Git克隆，缺日志时如实重跑，不引用旧数字冒充本轮验证。
