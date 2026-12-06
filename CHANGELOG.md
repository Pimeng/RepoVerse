# 更新记录

版本对应项目的迭代里程碑。Phase 4 在首个公开源码基线上按功能提交。早期版本的报告、实测和局部项目副本见[迭代沿革](docs/history.md)。

## v0.6.1-alpha · 全屏悬浮工作台与动态主题系统

- 重构桌面端外壳为全屏画布与悬浮玻璃岛屿布局：取消固定三栏分割与重复标题栏，采用顶部三段悬浮岛（品牌与仓库切换、横向分段视图 Dock、搜索与抽屉开关）、右侧可收起悬浮详情抽屉以及左下悬浮状态与引用快捷计数胶囊。
- 2D 拓扑图铺满全屏并自动避让悬浮详情抽屉与缩略小地图，补充宽屏作者/短哈希/日期列；提交历史表格升级为 4 列（摘要、作者、日期、提交）。
- 3D Explorer 与 Code World 改为 100% 全屏视口与底部统一悬浮控制台岛屿，新增径向渐隐空间网格地坪、带引线的防重叠 3D 浮空标签以及建筑层次着色器。
- 新增基于种子色衍生的动态主题系统（默认炽焰橙 `#FB923C`），在工作区设置中提供 7 套预设、实时调色盘、Hex 输入与衍生色板预览，切换时实时联动全界面与 3D 着色器并持久化保存。

[版本说明](docs/releases/v0.6.1-alpha.md)

## v0.6.0-alpha · Phase 5.2 · 历史分析与探索记录

- 增加文件生命周期时间轴。可沿首父路径浏览 Git 记录的修改、重命名、删除和重建，按需预览、比较和定位真实版本。
- 代码城市可按当前历史快照着色，查看目录聚合、趋势范围、原始贡献者身份和对应提交，并保留相机和目录布局。
- 增加可取消的分析任务和本地 SQLite 变更缓存。结果报告使用的时钟、父边策略、分析范围和结束边界。
- 探索记录库集中管理书签、关联笔记、工作台和已保存分析，并支持预览、导入及导出版本化 `.repoview`。

[阶段报告](docs/phase-5.2-report.md) · [性能实测](docs/phase-5.2-performance.md) · [GUI 验收](docs/phase-5.2-ux-audit.md)

## v0.5.1-alpha · Phase 5.1 · 桌面视觉更新

- 欢迎页、仓库切换、导航和提交详情共用深色主题、线性图标与焦点反馈，可继续用现有快捷键切换工作区。
- 设置按用途分组，提供搜索、快捷键和减少动态效果的入口。历史、Diff、文件与两个探索空间使用统一的工具条，并按窗口宽度调整内容布局。
- 修复关闭或切换仓库时清空历史筛选会触发一次延迟搜索的问题。

[视觉系统](docs/visual-system.md) · [改版前后对照](docs/phase-5.1-ui-audit.md) · [版本说明](docs/releases/v0.5.1-alpha.md)

## v0.5.0-alpha · Phase 4 · Code World

- 新增独立的历史代码快照与 Code City 工作区。可从提交进入真实目录、选择和筛选文件、读取原始版本、保存带路径的研究记录，再返回原观察位置。
- 支持经父边验证的演化路径、采样、双向播放和快速跳转。Temporal Layers 支持并排、覆盖、只看变化、按目录计数、交换方向和按原始路径打开 Git 补丁。
- 目录读取和对象大小查询按批次运行。宽目录分页绘制，搜索覆盖整个版本，已知元数据与已绘制地块分别计数。
- 拆分桌面外壳与 3D 分块裁剪，密集框选 P95 从 1,114 ms 降至 187 ms。保留历史版本、缓存边界和大对象限制的回归证据。

[阶段报告](docs/phase-4-report.md) · [性能实测](docs/phase-4-performance.md) · [GUI 验收](docs/phase-4-ux-audit.md) · [技术债务](docs/phase-4-technical-debt.md) · [发布说明](docs/releases/v0.5.0-alpha.md)

## v0.4.0-alpha · Phase 3 · Interactive Repository

- 新增 Navigate、Select、Move 和 Inspect 工具，支持框选、轴向移动、固定、分组、展开、隔离及撤销重做。
- 提交变化支持按选定父对象拆解，目录和文件按需分页。原始路径字节贯穿查询、预览和 Diff。
- 新增研究工作台、轻量版本比较、标记、备注和本地现场保存。恢复时保留原始对象 ID，检查窗口之外的提交是否仍可访问。
- Windows x64 阶段验收涵盖实际鼠标键盘交互、独立便携包、多父比较及百万行会话。批量移动、撤销和极端密度框选的长帧已有记录。

[开发报告](docs/phase-3-report.md) · [性能实测](docs/phase-3-performance.md) · [GUI 验收](docs/phase-3-ux-audit.md) · [发布说明](docs/releases/v0.4.0-alpha.md)

## v0.3.1-alpha · Phase 2.5 · Experience & Performance Update

- 固定快照搜索覆盖哈希、消息、身份、时间和引用。图窗口扩展复用固定拓扑行序，SQLite 对象缓存可清理或重建。
- 增加探索位置回退、相机交接、稳定拾取和时间轴精确拖动。
- 实测包括百万行扩展、索引恢复、高密度渲染和资源回收。首次采集快照的成本仍取决于遍历规模与缓存。

[开发报告](docs/phase-2.5-report.md) · [性能实测](docs/phase-2.5-performance.md) · [GUI 验收](docs/phase-2.5-ux-audit.md)

## v0.3.0-alpha · Phase 2 · Spatial Repository Exploration

- 新增 Temporal River、Branch Tree、Galaxy，支持轨道相机、自由飞行、空间块聚合和提交拾取。
- 增加双向历史播放、历史切片和提交空间信息。二维与三维共用会话行号和选择。
- Windows x64 阶段验收覆盖独立便携包和百万提交线性仓库。

[开发及图形验收](docs/phase-2-report.md) · [性能实测](docs/phase-2-performance.md)

## v0.2.0-alpha · Phase 1 · Desktop Repository Browser

- 新增 Godot 桌面、Rust GDExtension、二维提交拓扑、引用、文件树和统一 Diff。
- 后台仓库会话支持固定引用范围、分页和取消。Windows x64 阶段验收覆盖独立运行和真实仓库。

[开发及 GUI 证据](docs/phase-1-report.md) · [性能实测](docs/performance.md)

## v0.1.0 · Phase 0 · Git Core & CLI

- 建立核心仓库契约、原始提交和独立 DAG 模型，以及系统 Git 的本地只读后端。
- CLI 支持引用和提交历史、提交图、历史树、对象查看及快照 Diff，提供带版本的 JSON。
- 真实临时 Git 仓库覆盖 bare、worktree、shallow、SHA-256 和任意路径字节。

[阶段资料](docs/phase-0-report.md) · [Git 后端决策](docs/decisions/0001-git-cli-backend.md) · [拓扑决策](docs/decisions/0002-raw-commits-and-graph.md)
