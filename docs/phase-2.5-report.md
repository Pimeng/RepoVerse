# RepoVerse Desktop v0.3.1-alpha

本次 Windows x64 发布改进了从查找提交到返回原观察位置的完整流程，并让桌面扩页复用同一次 Git 遍历。五类仓库的旧版与新版实测显示，百万提交的后续加载明显加快，首次打开较慢。旧版五个窗口合计向 Git 读取 250 万个提交对象；新版空索引读取 100 万个，复用完整索引时为零。[性能对比](phase-2.5-performance.md)

## 发布与运行

阶段 Windows x64 便携包保存在本地归档 `target/release/desktop/RepoVerse-v0.3.1-alpha-windows-x86_64.zip`。包内的 `RepoVerse.exe` 需要同目录的 DLL，运行环境需提供 Git 2.48 或更新版本。发布包为 **39,406,575 B**，解压后为 **109,391,019 B**。上一版压缩包为 38,282,317 B，本次增加 1,124,258 B，约 2.94%。

本轮核对的 SHA-256 为 `4b903d29acf691eb297a04fd01173dd1a8721f7733323e520ec92c39ed745612`。在阶段验收时，从独立临时目录解压并核对文件和版本，再以 12,000 提交的多分支仓库分别启动二维和三维入口。三维验收帧提交 256 个节点实例、64 个聚合组。[发布实测数据](benchmarks/windows-phase-2.5-release.json)

## 用户可见的修复

| 范围 | 旧版操作问题与本次变化 |
| --- | --- |
| 相机与拾取 | 滚轮原先会把指针下的目标推开。现在以指针为缩放锚点，环绕与飞行切换保留姿态，手动输入可打断聚焦。重叠目标优先选前景，Alt 加单击可循环候选，聚合组可查看规模、时间和分组依据并逐步展开。 |
| 探索上下文 | 从二维选择提交再进三维会定位该对象。返回、前进和最近位置可恢复选中提交、视口、相机、筛选、比较目标与时间。最多记录 64 个有意义的位置。专注模式可临时突出提交、引用、祖先、后代或局部区域，退出可返回原处。 |
| 二维选取 | 点击画出的提交标题、引用标签或日期可以选中对应的行。修复后在最终便携包双击 Git 上游第 3 行标题，Inspector 显示了正确的合并提交与两条父关系。[实机截图](screenshots/phase-2.5/portable-title-selection.jpg) |
| 播放与界面 | 时间轴增加活动密度、动态刻度、选中项、标签、合并、搜索命中与循环范围。高频拖动合并通知，释放时准确定位。加入快捷键冲突检查、设置查找和缩放适配，窄窗口保留正文大小和 Inspector 空间。 |
| 历史与搜索 | 固定快照搜索支持短哈希、消息、作者、提交者、日期、引用范围和合并条件，结果注明覆盖范围。窗口外的可绘制结果按需扩页。SQLite 缓存校验原始提交与完整对象 ID，支持清理和重建，写入失败继续从 Git 读取。 |
| 中断与资源 | 全文检索、布局和 Inspector 使用独立后台线程。切仓令旧请求与结果失效，大型 Rust 对象后台回收。修复了浅克隆边界在独立引用下导致的行号与可达性不一致，及 Git 自身的 commit-graph 掩盖已删除对象的问题。 |

[验收步骤与复现记录](phase-2.5-ux-audit.md) · [相机、时间轴与导航](interaction-design.md) · [索引与失效](repository-index.md)

## 实际图形证据

下图取自 Git 上游真实仓库。两段历史录像均使用同一仓库、1440 × 900 图形视口和同一条场景脚本，依次演示远景、展开聚合、聚焦、播放和切换布局。录像按 30 帧每秒输出。交互帧时间另用实时窗口测量。[Phase 2.5 对比录像 · 优化前](https://github.com/Pimeng/RepoVerse/releases/download/v0.4.0-alpha/phase-2.5-before.mp4) · [Phase 2.5 对比录像 · 优化后](https://github.com/Pimeng/RepoVerse/releases/download/v0.4.0-alpha/phase-2.5-after.mp4)

![Git 上游提交近景与时间工作区](screenshots/phase-2.5/spatial-detail.png)

补充图像保留了手动从短哈希搜索打开合并提交第一父补丁的便携窗口、空间文件检查、播放时的节点状态、Galaxy 布局和两种窗口缩放。[便携版 Diff](screenshots/phase-2.5/portable-diff.jpg) · [文件检查](screenshots/phase-2.5/spatial-inspection.png) · [播放](screenshots/phase-2.5/spatial-playback.png) · [Galaxy](screenshots/phase-2.5/spatial-galaxy.png) · [100%](screenshots/phase-2.5/window-1.00.png) · [150%](screenshots/phase-2.5/window-1.50.png)

## 回归与异常验证

- Rust 1.88.0 workspace 的格式、严格 Clippy、38 项测试及 Release 构建通过。CLI 沿用已有 JSON 契约。真实临时 Git 仓库覆盖 SHA-256、bare、worktree、shallow、引用移动、缺失对象、索引损坏、搜索组合和扩页。[数据契约](data-model.md)
- Godot 4.6.3 的 Smoke 通过桌面、空间和播放场景。图形验收另行检查二维到三维、搜索定位、相机、拾取、文件和 Diff，以及十万真实可见节点。高密基准逐点对比节点有无绘制时的 GPU 像素，100,000 个提交、99,999 条边、1,564 个 draw call，另有垂直同步开关和交错重复结果。[密度测试](phase-2.5-density.md)
- 最终 Release DLL 的百万提交图形复核运行从热索引打开十万行用时 7.09 s，四次扩页共 8.92 s，一百万行切入三维首帧 2.06 s。另一个真实窗口在全文搜索期间读取提交详情用时 36.76 ms，取消到界面清除任务为 9.62 ms，在后台任务进度为 50% 时正常退出。[最终图形复核](benchmarks/windows-phase-2.5-release.json)
- 在有 785 个回滚记录的 SQLite 事务中强制终止独立百万提交探针，重新打开得到一百万项，完整性检查返回 `ok`。真实 `SQLITE_FULL`、索引格式错误、无效配置类型及切仓期间延迟到达的结果均有独立回归。[恢复与解析探针](benchmarks/windows-phase-2.5-index-recovery.json)
- 同一进程连续三次关闭百万提交仓库，工作集在 0.3 秒时为 803–910 MiB，到 2 秒降至 295–309 MiB。8 秒的稳定读数从第一轮到第三轮增加 14.32 MiB，三轮的 Godot 对象数相同。[回收复核](benchmarks/windows-phase-2.5-memory-release.json)

## 限制与 Phase 3 衔接

- 首次捕获所有可达行会增加首屏耗时。Git 上游 83,187 个提交的冷索引首屏从 2.25 s 增至 4.23 s。百万提交热索引全文无匹配扫描仍需约 3.8 s。进一步优化需同时测量首屏、索引写入和完整查询，不宜仅放大页长。[阶段性能对比](phase-2.5-performance.md)
- 单个图形窗口最多绘制一百万行。更深的搜索命中可查看详情。超过一千万行的完整快照搜索覆盖与 Git 子进程时限有明确边界，界面显示实际覆盖范围。Phase 3 可在固定行号之上增加可移动图形窗口，并为原始父边端点建立局部索引。[仓库索引](repository-index.md)
- 全部十万可见节点为专用真实节点压力场景。常规视图使用 LOD 预算。密集场景仍受 CPU 侧批次提交影响，远景存在长帧。全天候运行的内存趋势、实际断电、跨显示器 DPI、Linux 和 macOS 的原生图形与便携导出尚待各自环境验证。Windows 原生目录框已实际打开，窗口控制工具未能完成系统对话框里的最终确认。[GUI 审查记录](phase-2.5-ux-audit.md)
- 探索历史限于当前会话。未来持久观察位置需要保存仓库标识和完整对象 ID，并在重新打开时校验快照、可达性和布局。gitoxide 六类夹具的原始字节比对通过，合并顺序与浅克隆边界需要额外适配，生产后端继续使用 Git CLI。[架构决策](decisions/0005-snapshot-index-and-navigation.md) · [gitoxide 评估](gitoxide-evaluation.md) · [路线图](roadmap.md)
