# 人物资产可重建输入

制作工具：Blender 4.5 LTS（使用其内置 Python 与 NumPy），不需要安装或执行 MakeHuman 软件。上游核心资产以固定提交保存；皮肤单项的官方许可和哈希另列。完整来源见 `game/assets/player/source_manifest.json`、`skin/source_manifest.json` 和 `game/assets/player/PLAYER_ART_SOURCES.md`。

从项目根目录运行：

```powershell
& 'D:\GameDevTools\Blender\4.5.17\blender.exe' --background --factory-startup --python tools\generate_player_materials.py -- --output-dir evidence\player-material-candidate --skip-render
```

省略 `--skip-render` 可生成离线中性光站姿、面部、衣褶和坐姿图。制作链每次都会从本目录内的源文件重建 B 阶段中性人物，再应用 C 阶段材质；不读取任何旧 `evidence` 文件作为制作源。`evidence` 仅存放本次新生成的中间 `.blend`、图像和候选结果。

默认输出为独立候选 `survivor.glb`、`manifest.json`、`material_provenance.json`，不会覆盖正式人物。只有显式添加 `--publish` 才会写入 `game/assets/player`，整合前应先完成原样导入检查与实机对照。灰模单独重建入口为 `tools/generate_player.py`，使用相同的输出参数。

```powershell
& 'D:\GameDevTools\Godot\4.7.2\Godot_v4.7.2-stable_win64_console.exe' --headless --path game --script res://assets/player/player_skinned_asset_check.gd -- --manifest=D:/project/temp/haven-expedition/evidence/player-material-candidate/manifest.json --report=D:/project/temp/haven-expedition/evidence/player-material-candidate/asset-check.json
```

该检查仅验证原样 GLB、骨架、权重、材质预算及图集，不启动游戏、不捕获鼠标、不读取玩家存档。实机检查仍须遵守根目录 `AGENTS.md` 的隔离桌面与独立限时退出要求。

`rig_grip_profile.json` 保存经过真实轮管和蒙皮几何校验的手掌/指节配置。生成器在输出元数据时显式应用它，材质重建不能恢复旧的反向卷指轴。轮管握点是中心线约束点，不等同于皮肤表面的掌心点。每次更改都需要重新执行握轮专项及原生近景验收。
