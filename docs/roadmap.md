# 路线图

| 阶段 | 目标 | 状态与范围 |
| --- | --- | --- |
| Phase 0 · v0.1.0 | Git Core & CLI | 已完成本地只读 Git 数据、提交 DAG、快照与 Diff、自动化测试 |
| Phase 1 · v0.2.0-alpha | Desktop Repository Browser | 已完成二维提交浏览、文件、Diff 和 Godot GDExtension，已有 Windows x64 实测 |
| Phase 2 · v0.3.0-alpha | Spatial Repository Exploration | 已完成三种布局、轨道与自由飞行、双向播放、空间检查和历史切片，已有 Windows x64 实测 |
| Phase 2.5 · v0.3.1-alpha | Experience & Performance Update | 已完成固定快照搜索、本地索引、观察位置回退、时间轴和高密度图形验收 |
| Phase 3 · v0.4.0-alpha | Interactive Repository | 已完成三维选择与移动、可撤销的空间整理、按需拆解提交、工作台、轻量版本比较和本地保存，已有 Windows x64 实测 |
| Phase 4 | 代码世界与演化分析 | 计划支持可浏览的代码结构、历史版本空间对比和更深入的软件演化分析 |
| Phase 5 | 研究记录与个性化 | 计划扩展探索书签、个性化布局和研究记录管理 |
| Phase 6 | 产品成熟化 | 计划完善跨平台图形验收、分发与正式发布 |
| 长期可选方向 | VR 探索 | 桌面工具成熟后再评估沉浸式输入、呈现和性能预算 |

Phase 3 面向单仓库内的桌面键鼠研究。工作区沿用固定快照的完整对象 ID、可取消查询和相机状态。恢复时根据仓库身份查找保存记录，并在当前窗口投影可用对象。独立代码审查、图形路径的跨平台验收和已记录长帧的评估是当前工作。Phase 4 尚未启动，近期开发范围以桌面为主。[空间工作区](spatial-workspace.md) · [各阶段证据及版本沿革](history.md)
