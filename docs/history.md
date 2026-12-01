# 迭代沿革

| 阶段 | 里程碑版本 | 交付范围 | 保留的证据 |
| --- | --- | --- | --- |
| Phase 0 | `v0.1.0` | Git Core & CLI | [阶段资料](phase-0-report.md)及 [Git 后端](decisions/0001-git-cli-backend.md)、[提交图](decisions/0002-raw-commits-and-graph.md)决策。 |
| Phase 1 | `v0.2.0-alpha` | Desktop Repository Browser | [开发报告和截图](phase-1-report.md)、[Windows 2D 性能](performance.md)及[原始数据](benchmarks/windows.json)。 |
| Phase 2 | `v0.3.0-alpha` | Spatial Repository Exploration | [开发与图形验收](phase-2-report.md)、[性能实测](phase-2-performance.md)、本地便携包和阶段性 Godot 项目副本。 |
| Phase 2.5 | `v0.3.1-alpha` | Experience & Performance Update | [开发报告](phase-2.5-report.md)、[性能实测](phase-2.5-performance.md)、[GUI 验收](phase-2.5-ux-audit.md)、本地便携包和阶段性 Godot 项目副本。 |
| Phase 3 | `v0.4.0-alpha` | Interactive Repository | 当前完整源码、[开发报告](phase-3-report.md)、[性能实测](phase-3-performance.md)、[GUI 验收](phase-3-ux-audit.md)及[发布说明](releases/v0.4.0-alpha.md)。 |

## Git 历史边界

发布整理前，根仓库与 Git 元数据目录中的 `.git/repoverse-core-initial.git` 均无提交、引用、Tag 或可恢复对象。已检查 Git 引用、日志及对象库。工作树保存了 Phase 3 的完整源码、前期报告和实现沿革。本次以该工作树作为公开 Git 历史的起点，发布提交日期记录整理时间。Phase 0 至 Phase 2.5 缺少可对应版本的完整源码提交，其版本号用于标识阶段记录。

## 局部源文件和本地产物

| 版本 | 本地来源 | 范围 |
| --- | --- | --- |
| `v0.3.0-alpha` | `target/desktop-bench-project` | `project.godot` 与导出预设记录了版本。基准脚本的 `stage_project` 从桌面目录复制 Godot 项目并放入编译后的原生扩展，用于性能测试。 |
| `v0.3.1-alpha` | `target/phase-2.5-validation/final-project` | `project.godot` 与导出预设记录了版本。桌面项目副本保留 GDScript、场景、着色器和随验证安装的原生扩展。 |

上述测试目录只覆盖 Godot 侧工程，缺少配套的 Rust workspace 源码和 Git 元数据。记录中的路径相对开发仓库根目录。产物与阶段报告可用来核对版本、界面与测量，完整版本源码仍缺失。测试目录留在本地忽略目录。

两个副本的 `project.godot` 文件 SHA-256 分别为 `d07984d1a204e0a77f6bcf85cfd2392318013d1df1deda0bf6483fc965132e45`（Phase 2）和 `54a933af4d9f1c5256f1deca2acbc44ac2ff0f404409530468c6c72c450e803d`（Phase 2.5）。这些校验值仅标识各副本的项目配置文件。

Phase 1 报告记录了便携包大小和 SHA-256，整理时未找到该 ZIP。Phase 2 和 Phase 2.5 的本地 Windows ZIP 仍在 `target/release/desktop`，实测 SHA-256 与各自报告一致。当前预发布使用 Phase 3 的完整源码和对应便携包。
