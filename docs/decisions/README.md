# 架构决策

| 决策 | 阶段 | 设计边界 |
| --- | --- | --- |
| [0001 · Git CLI 后端](0001-git-cli-backend.md) | Phase 0 | 系统 Git 负责对象解释，Rust 后端约束调用及结构化输出。 |
| [0002 · 提交与拓扑](0002-raw-commits-and-graph.md) | Phase 0 | 原始提交、引用、DAG 与展示数据保持独立。 |
| [0003 · 原生桌面](0003-native-desktop.md) | Phase 1 | Godot 通过 Rust GDExtension 使用仓库会话和布局。 |
| [0004 · 空间布局与历史播放](0004-spatial-history.md) | Phase 2 | 2D、3D、筛选和播放共用固定快照与会话行号。 |
| [0005 · 固定行序、索引与探索历史](0005-snapshot-index-and-navigation.md) | Phase 2.5 | 分页复用拓扑遍历，可重建对象缓存，探索状态可回退。 |
| [0006 · 空间工作区](0006-spatial-workspace.md) | Phase 3 | 稀疏空间编辑和本地研究数据以完整对象 ID 关联真实提交。 |
| [0007 · 固定代码快照与祖先路径](0007-code-world.md) | Phase 4 | 原始树路径定位历史文件，真实 Git 树差异驱动目录帧与版本比较。 |
| [0008 · 固定快照分析与研究交换](0008-historical-analysis.md) | Phase 5.2 | 按首父批量分析固定版本，复用本地工作区和可重建 SQLite 缓存。 |

另见[架构总览](../architecture.md)、[数据契约](../data-model.md)和[迭代沿革](../history.md)。[gitoxide 评估](../gitoxide-evaluation.md)记录候选后端的独立试验。
