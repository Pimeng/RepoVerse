# 路线图

| 阶段 | 目标 | 状态与范围 |
| --- | --- | --- |
| Phase 0 · v0.1.0 | Git Core & CLI | 已完成本地只读 Git 数据、提交 DAG、快照与 Diff、自动化测试 |
| Phase 1 · v0.2.0-alpha | Desktop Repository Browser | 已完成二维提交浏览、文件、Diff 和 Godot GDExtension，已有 Windows x64 实测 |
| Phase 2 · v0.3.0-alpha | Spatial Repository Exploration | 已完成三种布局、轨道与自由飞行、双向播放、空间检查和历史切片，已有 Windows x64 实测 |
| Phase 2.5 · v0.3.1-alpha | Experience & Performance Update | 已完成固定快照搜索、本地索引、观察位置回退、时间轴和高密度图形验收 |
| Phase 3 · v0.4.0-alpha | Interactive Repository | 已完成三维选择与移动、可撤销的空间整理、按需拆解提交、工作台、轻量版本比较和本地保存，已有 Windows x64 实测 |
| Phase 4 · v0.5.0-alpha | Code World | 已接通历史树、目录空间、版本比较、单一祖先路径播放及文件研究记录。[开发与验证](phase-4-report.md) |
| Phase 5.1 · v0.5.1-alpha | 桌面视觉与交互细节 | 统一深色主题、导航、详情、设置与探索视图。[视觉审查](phase-5.1-ui-audit.md) |
| Phase 5.2 · v0.6.0-alpha | 历史分析与探索记录 | 首父文件生命周期、代码城市热力图、贡献者活动、探索记录库及 `.repoview`。[阶段报告](phase-5.2-report.md) |
| Phase 6 | 产品成熟化 | 计划完善跨平台图形验收、分发与正式发布 |
| 长期可选方向 | VR 探索 | 桌面工具成熟后再评估沉浸式输入、呈现和性能预算 |

Code World 当前使用真实 Git 树和变更元数据。后续优先验证 Linux 与 macOS 的图形与导出，评估超宽目录布局、密集空间编辑及更长历史的分析分段。实验性 Rust 语法分析待有独立验收数据后再纳入。近期范围保持桌面键鼠。[仓库分析](repository-analytics.md) · [技术债务](phase-4-technical-debt.md) · [版本沿革](history.md)
