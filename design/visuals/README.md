# 首轮可视化

日期：2026-11-29。用于讨论游戏方向，**不是实机截图或已经实现的功能**。

## 概念画面

![安全基地与工程车收展对照](home-and-vehicle-v1.png)

上方展示可自由扩建的固定基地；下方比较同一辆紧凑工程车的收起与展开状态。场景、外形、材质和镜头只是本轮概念提案。画面展示的是发展后的组合，不表示开局已经拥有工坊和吊臂。

生成方式：内置 image_gen 工具，单张新图，没有使用已有游戏资产。已检查基地与车辆关系、收展前后底盘、主要中文标签；本图不用于证明引擎画质或性能。

原图：`D:\project\temp\haven-expedition\design\visuals\home-and-vehicle-v1.png`。

## 交互图解

聊天内提供开局、仓库返家、维修站返家、工业场返家四个状态，以及独立的车辆收展切换。使用同一座基地和同一辆车展示新增部分；车棚只是布局示例，未把它作为强制蓝图。

实际检查：在无界面的 Edge 预览中执行 4 个探索阶段 × 2 种车辆状态，核对升级设备、120/160 kg 载重标签和按钮状态；检查 736 px 与 320 px 下的浅色/深色布局。8 种状态均通过，4 种布局无横向溢出，没有脚本运行异常，并查看了截图。此检查只覆盖图解，不是游戏运行测试。

图解源保存在当前聊天的专用可视化目录，不作为新游戏工程。

## 本轮完整提示词

```text
Use case: stylized-concept
Asset type: survival game design concept board for discussion, NOT a screenshot or implemented game.
Primary request: Make the proposed game immediately understandable visually: a safe permanent home that can be freely expanded, and a compact folding utility expedition vehicle that explores dangerous cold outdoors.
Composition: landscape 3:2 premium art-direction board, three generously sized illustrated panels with extremely little text. Upper panel occupies 58%: an inviting fixed base in a chilly wooded hill clearing, in a shallow elevated three-quarter view. Show one small warm timber-and-metal cabin, an adjacent open modular carport and a separate modest workshop with visible machine tool; connected floor modules and two unfinished foundation bays demonstrate free extension beyond one house. Human-scale paths, stacked lumber, storage racks, orange windows, a steaming stove chimney. The base feels lived-in, protected and peaceful. A rough road visibly leads outward into cool mist and bare trees. Not a giant fortress, not a city, not a whole house on wheels.
Two equal lower panels show the EXACT SAME compact four-wheel olive-grey expedition utility truck, same wheelbase, cabin and cargo. Bottom left folded travel mode on a chilly forest road: everything contained within the compact vehicle width, visible folded hydraulic arm and side work platform, practical orange equipment accents, front winch. Bottom right deployed mode at an abandoned maintenance yard: same truck has a hinged side workbench platform, raised small knuckle-boom crane with a compact machine module, a short windscreen shelter, work light. A bundled adult beside the truck provides scale. No bedroom, no extended living-room box, no large RV slideout, no stabilizers that imply deployment is only possible at a special home pad. Crane must be recognizably attached to the same chassis. Present both modes at the same scale and angle for comparison.
Style/medium: polished detailed survival-game production concept illustration, believable proportion and material rendering, restrained painterly realism, crisp architecture and mechanical forms, atmospheric natural light, NOT pixel art, not low-poly blocks, not toy miniatures, not cartoon icons.
Typography: only four short labels in clean readable Chinese sans-serif. Top small caption exactly "概念示意 · 非实机画面". Upper panel label exactly "安全基地 · 自由扩建". Lower left label exactly "收起 · 驾驶探索". Lower right label exactly "展开 · 现场作业". No other words, no statistics, no paragraphs, no UI, no logos, no watermark.
Constraints: emphasize warm permanent home versus exposed outdoor expedition; expansion modules attach to the fixed base, never to a mobile travelling house. No combat, no zombies, no copying existing game assets. Clear silhouette and legible composition at conversation size.
```

