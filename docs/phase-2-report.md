# Phase 2 开发报告

RepoVerse Desktop `v0.3.0-alpha` 将固定引用快照、历史播放器和三维空间布局接入现有桌面工作区。二维拓扑和 3D Explorer 共用提交选择、引用、历史切片、Inspector、文件预览和 Diff。Windows x64 提供便携包。

## 已实现并验证

| 范围 | 验收依据 |
| --- | --- |
| 会话与空间模型 | Rust 自动化测试验证三种布局的确定性、原始 Object ID 映射、八爪合并、多根、空图、缺失父节点、索引和聚合 |
| 三维探索 | 六个标准图形用例验证 Orbit、自由飞行、鼠标释放、视图切换、活动跟随和手动接管。Git 上游额外验证真实时间间距和远景聚合展开。另以百万提交线性仓库验证分页与三维浏览 |
| 历史播放 | Rust 和 Godot 测试验证父先顺序、原始时间、时钟冲突、区间内精确 UTC 跳转、反向、循环及极端时间戳。实机交互确认播放期间可以移动相机并保留 Inspector 选择 |
| 空间信息与切片 | 真实 Git 夹具验证共享筛选、淡化和隐藏、视口统计、跨视图选择、文件目录展开、字节路径预览及差异。Rust 测试验证组合条件、消息正文、首父、浅历史和任意路径字节 |
| 生命周期 | 测试包含活跃 Git 子进程取消，以及关闭仓库时撤销后台结果、清空渲染批次和播放状态。实机记录切仓和关闭后的 CPU 与 GPU 资源 |
| 原生发布 | 使用锁定的 Godot 4.6.3 和 Rust 1.88.0 导出，独立解压后用受限 PATH 打开 1,000 提交的真实仓库，并分别绘制 2D 和 3D |

## 测试与交付

| 门禁 | 结果 |
| --- | --- |
| `cargo fmt --all -- --check` | 通过 |
| `cargo clippy --workspace --all-targets -- -D warnings` | 通过 |
| `cargo test --workspace` | 29 项通过，包含 Phase 0 和 Phase 1 回归 |
| `cargo build --workspace --release` | 通过 |
| `./scripts/desktop.ps1 -Action Smoke` | 通过，包含真实仓库场景、空间联动及播放器边界 |
| `./scripts/desktop.ps1 -Action Verify -Repository target/bench-1000` | 通过，包含归档校验、原生库加载、独立 2D 和 3D 图形启动 |

阶段 Windows ZIP 保存在本地归档 `target/release/desktop/RepoVerse-v0.3.0-alpha-windows-x86_64.zip`，压缩后 38,282,317 字节，解压后 107,348,603 字节。归档包含 EXE、原生 DLL 和第三方声明。本轮核对的 SHA-256 为 `34304558215ba717d234564815b7e4962eb9d1e4aff7f7bd1e46f9c96901ed2f`。原始验证记录保存在本地 `target/phase2-portable-verification.json`。用户运行时需要 PATH 中的 Git 2.48 或更新版本。

实机截图取自使用真实 Git 历史的 1440 × 900 图形窗口。历史录屏作为当前预发布的附件保留。完整帧时间、显示数量和资源数据见性能实测。[Phase 2 实机录像](https://github.com/Pimeng/RepoVerse/releases/download/v0.4.0-alpha/phase-2-spatial-tour.mp4) · [性能实测](phase-2-performance.md)

- [Temporal River](screenshots/spatial-river.png)
- [三维近景](screenshots/spatial-detail.png)
- [自由飞行](screenshots/spatial-flight.png)
- [历史播放](screenshots/spatial-playback.png)
- [空间文件变化](screenshots/spatial-inspection.png)
- [Branch Tree](screenshots/spatial-tree.png)
- [Galaxy](screenshots/spatial-galaxy.png)

## 技术决策和已知限制

- 同一个已加载会话提供固定布局。时间跳转只修改可见性状态，布局切换只过渡相机。远景聚合按空间块生成，主要表达分布和引用位置。放大或点击聚合进入底层提交。
- 时间以已加载提交为事件。当前引用和标签在时间轴上的入口定位到它们的快照目标。Git 的作者时间、提交者时间和拓扑顺序分别保留。
- 当前首批加载上限为 100,000 条，继续加载会重读固定起点的前缀。路径条件使用批量首父路径元数据，完整文本条件读取经前置条件缩减的提交。后台操作沿用 Git 时间和输出上限。超大提交、目录与路径统计采用显示或资源上限。
- 大仓库的远景以聚合和引用为主，近景只提交视口邻域及有预算的穿越长边。完整布局切换会重新安装分块。隐藏 3D 后保留空间缓存以便快速返回，关闭仓库清理会话资源，进程仍可能保留分配器和驱动资源。
- 父边采用屏幕空间线宽。穿越近裁剪面的线段先裁剪中心线，再扩展几何宽度。修复后在真实 Git 近景保留可读的细边。
- 相机把裁剪面的远近比限制在 600 万以内，以保留 Godot Compatibility 的浮点精度。百万提交实测中，Fit View 仍容纳整个布局，加载更多四次累计约 40 秒，首次 3D 画面用时约 2.12 秒。主要瓶颈为重复读取历史和构建整图布局。

## 已实现待平台验证

Linux 和 macOS 的构建配置、扩展库路径和导出预设已保留。桌面图形与便携验收在 Windows 完成。冷缓存、其他 GPU 和显示刷新率的测试范围见性能报告。

## 延后事项与下阶段

下阶段可通过增量全仓索引降低百万提交的分页与布局开销，再增加持久化探索位置。延后事项还包括 XR 设备、多人协作、Git 写入、远程管理及视频导出。后续 OpenXR 输入可复用选择、聚焦、追踪、信息展开和播放操作，使用控制器的射线拾取驱动同一个会话。架构材料见[桌面用法](desktop.md)、[架构](architecture.md)、[数据模型](data-model.md)及[空间 ADR](decisions/0004-spatial-history.md)。
