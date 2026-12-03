# 人物素材来源与处理范围

人物身体基网格、体型目标和权重数据来自 MakeHuman 核心资产，许可为 CC0 1.0。固定提交、原始地址、字节数和 SHA-256 见同目录 `source_manifest.json`。项目没有复制上游 AGPL 程序代码；本项目的网格解析、服装构形、兼容骨架及材质生成脚本位于 `tools`。

头部颜色来自 wolgade 提供的原官方 MakeHuman 皮肤。该单项资产在官方 `assets.json` 中明确标为 CC0；记录编号 `uid=14 / nid=89`，来源、原记录和下载文件哈希保存在 `tools/player_sources/skin/source_manifest.json`。这份单项许可依据独立于核心资产许可，不能从 MakeHuman 项目许可推断所有社区资产许可。

原始全身贴图仅作为制作输入保存在 `tools/player_sources/skin`；游戏导出的 GLB 只嵌入现有人物头颈部 UV 对应的 2048×2048 图集。转换通过 UV 三角形与双线性像素采样完成，保留原始颜色，不烘焙方向光、阴影或 AO。不读取原 `.mhmat` 中的着色器、发光或光照参数。

帆布织纹、针织纹、皮革微表面和虹膜图案为项目脚本生成。0.1.23 的 `tools/player_garment_shape.py` 在原衣身上增加袖筒松量、肘部和腕上聚褶、侧腰悬垂，先于口袋/前襟构造和第一人称复制；本次 2019 个顶点改变，实际最大位移 9.634 mm，设计上限 12 mm。既有 `player_cloth_folds.py` 的局部浅褶上限仍为 5 mm；两步合计保守上限 17 mm，如实记录在 manifest，不声称总位移小于 5 mm。第一人称沿未变形衣身的原顶点集合切口，避免形变改变切口拓扑数量。

眉毛和帽沿为项目制作的附加蒙皮网格。领口包边、袖口、拉链、服装缝线及靴帮拼缝由 `tools/player_garment_details.py` 贴合现有表面生成，复用原 8 种材质，并从相邻原顶点转移归一化蒙皮权重。运行时使用标准受光 PBR 材质，不启用自发光或旧版假明暗服装着色器。

生成结果及每次具体处理统计记录在 `material_provenance.json`。此文档说明来源与方法，不代表实机视觉、动画、性能或用户审美验收已通过。

当前 0.1.23 衣物候选 `evidence/player-v0123-garment-r2` 已由主流程接入，GLB SHA256 为 `8ca86654f144e1640c49b3279c6e0ded862d82eade3b01d402cfd2ece3e96aef`，55,164 三角 / 45 骨 / 8 材质；全 rig 与冻结握轮 profile 保持一致。正式资源无窗口检查已过 307 结构、510 人物、216 握轮、362 转身、25 落地；固定原生镜头与连续走跑、驾驶、低头转身记录已完成，原帧与编码核对一致。关键帧抽查未发现新穿插或切口露空，但不等于用户审美认可或真人输入验收；暗车舱的衣褶仍较弱。详细证据以 `docs/ai/STATE.json` 为准。人物运行脚本保持上一版 EF8F 接地修复。

可重建入口为 `tools/generate_player_materials.py`，默认只输出候选；使用独立输出目录，不依赖历史 evidence 中的源码。`tools/player_candidate_contract.py --candidate-dir <目录>` 比较候选与当前正式资源，原始逐字差异和排序无关的位置/蒙皮合同分别记录；导出端盖重三角化、帽体的微小法线/UV差异不能被描述为全部字节相同。当前合同是在发布前与上一版正式资源比较所得。

发布使用 `tools/publish_player_candidate.py --candidate-dir <已检查候选目录> --target-version 0.1.23`，不能遗漏必填版本参数。发布器备份旧资源，不重新生成候选。详细制作状态与回退路径见 `tools/player_sources/HANDOFF.json`。
