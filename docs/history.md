# 迭代沿革

| 阶段 | 里程碑版本 | 交付范围 | 保留的证据 |
| --- | --- | --- | --- |
| Phase 0 | `v0.1.0` | Git Core & CLI | [阶段资料](phase-0-report.md)及 [Git 后端](decisions/0001-git-cli-backend.md)、[提交图](decisions/0002-raw-commits-and-graph.md)决策。 |
| Phase 1 | `v0.2.0-alpha` | Desktop Repository Browser | [开发报告和截图](phase-1-report.md)、[Windows 2D 性能](performance.md)及[原始数据](benchmarks/windows.json)。 |
| Phase 2 | `v0.3.0-alpha` | Spatial Repository Exploration | [开发与图形验收](phase-2-report.md)、[性能实测](phase-2-performance.md)、本地便携包和阶段性 Godot 项目副本。 |
| Phase 2.5 | `v0.3.1-alpha` | Experience & Performance Update | [开发报告](phase-2.5-report.md)、[性能实测](phase-2.5-performance.md)、[GUI 验收](phase-2.5-ux-audit.md)、本地便携包和阶段性 Godot 项目副本。 |
| Phase 3 | `v0.4.0-alpha` | Interactive Repository | 首个公开源码基线、[开发报告](phase-3-report.md)、[性能实测](phase-3-performance.md)、[GUI 验收](phase-3-ux-audit.md)及[发布说明](releases/v0.4.0-alpha.md)。 |
| Phase 4 | `v0.5.0-alpha` | Code World | 历史树、代码城市、演化路径和版本叠层。[阶段报告](phase-4-report.md)、[性能](phase-4-performance.md)及[实机验收](phase-4-ux-audit.md)。 |
| Phase 5.1 | `v0.5.1-alpha` | Desktop Visual System | [视觉审查](phase-5.1-ui-audit.md)及[预发布](https://github.com/Pimeng/RepoVerse/releases/tag/v0.5.1-alpha)。 |
| Phase 5.2 | `v0.6.0-alpha` | Exploration & Knowledge | [阶段报告](phase-5.2-report.md)、[性能](phase-5.2-performance.md)及[实机验收](phase-5.2-ux-audit.md)。 |
| Phase 5.3 | `v0.6.1-alpha` | Full-Bleed Floating UI & Dynamic Theme | [发布说明](releases/v0.6.1-alpha.md)及[更新记录](../CHANGELOG.md)。 |

## Phase 5.1 · v0.5.1-alpha

本轮的基线为 v0.5.0-alpha（92d41a93b4711da5475a6e1c3f85d36fcaae04e3）。相同的合成 Git 仓库分别在两个版本的真实窗口中渲染。Windows 便携包来自本地 `v0.5.1-alpha` 源码和现有 Rust 工作区。50 秒录屏截自最终校验包的鼠标与键盘操作。源码 Smoke、图形回归与独立解压验证均已重跑。[视觉审查和截图](phase-5.1-ui-audit.md) · [版本与验收记录](releases/v0.5.1-alpha.md)

公开标签保留了原提交 `975cba430dc1cf81a96de074fc37a9bc85dc5e46`，`main` 快进合并。Linux、Windows、macOS 的 Rust CI 和 Windows Godot Smoke 均通过。发布前在独立解压目录重新验证了 ZIP，GitHub 附件的 SHA-256 与本地校验文件一致。[标签 CI](https://github.com/Pimeng/RepoVerse/actions/runs/46850745521) · [GitHub 预发布](https://github.com/Pimeng/RepoVerse/releases/tag/v0.5.1-alpha)

## Phase 5.2 · v0.6.0-alpha

本轮从已发布的 `v0.5.1-alpha` 继续开发。变更分为批量 Git 查询、文件追踪与仓库聚合、桌面交互、研究记录和发布验证。便携包构建于源码提交 `5fea26eb2ed980e2aab716a18f08d7ebfb8f803f`，标签继续纳入基准、验收及发布文档。夹具来源、测量环境和覆盖边界见阶段资料。[阶段报告](phase-5.2-report.md) · [性能](phase-5.2-performance.md) · [图形验收](phase-5.2-ux-audit.md) · [便携包](releases/v0.6.0-alpha.md)

## Phase 5.3 · v0.6.1-alpha

本轮在 `v0.6.0-alpha` 基础上彻底重构桌面端交互框架与主题系统：移除传统三栏分栏外壳，改为全屏画布 + 顶部三段悬浮玻璃岛、右侧可收起悬浮详情抽屉与底部悬浮控制台；新增基于种子色（默认炽焰橙 `#FB923C`）实时衍生的动态主题引擎，并在工作区设置中提供预设与自定义颜色选择器。Windows 便携包通过源码 Rust 门禁、Godot Smoke、图形回归及独立目录 `Verify` 验证。[发布说明](releases/v0.6.1-alpha.md)

## Git 历史边界

发布整理前，根仓库与 Git 元数据目录中的 `.git/repoverse-core-initial.git` 均无提交、引用、Tag 或可恢复对象。已检查 Git 引用、日志及对象库。工作树保存了 Phase 3 的完整源码、前期报告和实现沿革。本次以该工作树作为公开 Git 历史的起点，发布提交日期记录整理时间。Phase 0 至 Phase 2.5 缺少可对应版本的完整源码提交，其版本号用于标识阶段记录。

## 局部源文件和本地产物

| 版本 | 本地来源 | 范围 |
| --- | --- | --- |
| `v0.3.0-alpha` | `target/desktop-bench-project` | `project.godot` 与导出预设记录了版本。基准脚本的 `stage_project` 从桌面目录复制 Godot 项目并放入编译后的原生扩展，用于性能测试。 |
| `v0.3.1-alpha` | `target/phase-2.5-validation/final-project` | `project.godot` 与导出预设记录了版本。桌面项目副本保留 GDScript、场景、着色器和随验证安装的原生扩展。 |

上述测试目录只覆盖 Godot 侧工程，缺少配套的 Rust workspace 源码和 Git 元数据。记录中的路径相对开发仓库根目录。产物与阶段报告可用来核对版本、界面与测量，完整版本源码仍缺失。测试目录留在本地忽略目录。

两个副本的 `project.godot` 文件 SHA-256 分别为 `d07984d1a204e0a77f6bcf85cfd2392318013d1df1deda0bf6483fc965132e45`（Phase 2）和 `54a933af4d9f1c5256f1deca2acbc44ac2ff0f404409530468c6c72c450e803d`（Phase 2.5）。这些校验值仅标识各副本的项目配置文件。

Phase 1 报告记录了便携包大小和 SHA-256，整理时未找到该 ZIP。Phase 2 和 Phase 2.5 的本地 Windows ZIP 仍在 `target/release/desktop`，实测 SHA-256 与各自报告一致。`v0.4.0-alpha` 使用 Phase 3 的完整源码和对应便携包。


## Phase 4 开发记录

以 `b5a1c9feada6118210405e9839590cdbaabb9945` 为父基线。桌面拆分见 `3dab7d9`，路径布局见 `840949b`，快照与批量 Git 查询见 `74677b4`，后台切换及播放见 `5b9544a`，渲染与历史叠层见 `b67b375`，桌面入口、播放和研究记录见 `e62b0b9`。性能原始数据按测量对象注明基线与范围。RepoVerse 的基线文件树用于自举验收，演化回归另有四提交夹具与公开项目历史。

本阶段的完整源码以带注释的 `v0.5.0-alpha` 标签定位。Windows x64 便携包在独立临时目录通过了二维、三维提交与代码城市验收。ZIP、校验文件与 70 秒实际操作录屏由 [GitHub 预发布](https://github.com/Pimeng/RepoVerse/releases/tag/v0.5.0-alpha) 提供。[发布说明](releases/v0.5.0-alpha.md) · [便携包验收记录](benchmarks/windows-phase-4-portable.json)
