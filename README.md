# RepoVerse

RepoVerse 是一个面向本地 Git 仓库的只读历史探索工具。桌面端 `v0.6.1-alpha` 采用全屏画布与悬浮玻璃工作台，支持基于主题色实时衍生的动态配色系统、查看文件生命周期、按历史变更和贡献者活动着色代码城市，以及保存和交换可恢复的研究记录。Rust 核心库和 CLI 也可独立使用。

## 当前状态

| 范围 | 状态 |
| --- | --- |
| Git Core 与 CLI | 已实现引用、提交 DAG、历史树、对象预览及快照 Diff。支持普通仓库、bare 仓库、linked worktree、shallow clone 和 SHA-256 仓库。 |
| 桌面浏览与播放 | 已实现共享提交选择的 2D 拓扑、3D Explorer、固定快照搜索、历史切片和双向播放。 |
| 研究工作区 | 三维工作台、可恢复的书签、关联笔记和已保存分析共用本地工作区。研究记录可预览后导出和导入。 |
| Code World | 目录和文件对应固定提交的 Git 树。支持历史搜索、原始路径对比、文件生命周期和可切换的变更及贡献者指标。 |
| Windows x64 桌面 | 便携包与 SHA-256 校验文件通过 GitHub 预发布提供。[版本说明](docs/releases/v0.6.1-alpha.md) · [更新记录](CHANGELOG.md) |
| Linux 与 macOS 桌面 | 有原生库映射和导出预设，桌面图形、安装与分发仍待实机验证。 |
| 实验评估 | gitoxide 后端有独立的兼容性与性能测量。产品继续使用系统 Git。见 [gitoxide 评估](docs/gitoxide-evaluation.md)。 |

Phase 0 至 Phase 5.2 的交付范围与可追溯资料见[迭代沿革](docs/history.md)和 [CHANGELOG](CHANGELOG.md)。产品和便携包使用独立的桌面版本号。

## 桌面端

Windows x64 用户下载 ZIP 及同名 `.sha256`，核对校验值后解压并运行 `RepoVerse.exe`。保留同目录的 `repoverse_gdextension.dll`。系统需要在 `PATH` 中提供 Git 2.48 或更新版本。便携包包含 Godot 运行时，当前 alpha 未签名。[GitHub 预发布](https://github.com/Pimeng/RepoVerse/releases/tag/v0.6.1-alpha)

从源码构建需要 Rust 1.88.0、PowerShell 7 和 Godot 4.6.3 stable。Windows 需要 MSVC 链接工具，导出时还需安装同版本 Godot 导出模板。将 `REPOVERSE_GODOT` 指向可执行文件，或把 `godot` 加入 `PATH`。

```powershell
./scripts/desktop.ps1 -Action Run
./scripts/desktop.ps1 -Action Smoke
./scripts/desktop.ps1 -Action Export -Profile Release
./scripts/desktop.ps1 -Action Verify -Repository (Resolve-Path .).Path
```

用 `Ctrl+O` 或拖入本地仓库目录开始。`Ctrl+F` 打开快照搜索，可按哈希、消息、作者、提交者、引用、日期和合并条件筛选。双击结果定位，`Ctrl+1` 与 `Ctrl+6` 切换二维和三维。双击节点靠近，Alt 加单击可在重叠目标之间切换。`Alt+Left` 与 `Alt+Right` 返回或前进。时间轴可切换拓扑顺序、作者或提交者日期，滚轮放大局部范围，中键拖动窗口。

在三维视图中，`1`–`4` 切换 Navigate、Select、Move 和 Inspect。通过 **Arrange** 展开、固定、分组或隔离提交，通过 **Workbench** 提取选择、标记提交、比较两个版本并保存观察位置。`Ctrl+Z` 撤销工作区编辑，`Ctrl+Shift+Z` 或 `Ctrl+Y` 重做。

在提交详情点击 **Code World**，或用 `Ctrl+7` 进入当前提交的代码城市。双击目录下钻，双击文件查看当时的文本。`Ctrl+F` 搜索整个版本。**Versions…** 接受目标提交和可选基准，**Path…** 设置首父路径、显式父子路线和采样间隔。顶部的返回箭头恢复进入时的提交与相机。[代码世界操作与数据契约](docs/code-world.md)

在代码城市、文件树、版本比较或代码搜索中选中文件可打开生命周期。用时间窗口和事件类型筛选路径变化，从任一事件打开历史源码、Diff 或提交。代码城市的分析面板可切换修改次数、最近变更、增删行、作者数量和快照大小，并按目录下钻。在历史视图可单独打开贡献者活动。[文件生命周期](docs/file-lifecycle.md) · [仓库分析](docs/repository-analytics.md)

通过仓库菜单进入研究记录库，可保存当前观察位置，关联提交和历史文件，保存分析参数，或导入导出 `.repoview`。选择本地仓库后，可预览交换文件引用的对象状态。[探索记录库](docs/exploration-library.md) · [研究交换](docs/research-exchange.md)

![Git 自身仓库的代码城市，目录与文件按真实历史树分区](docs/screenshots/phase-5.1/git-city.png)

![工作区设置与快捷键，简体中文 150% 缩放](docs/screenshots/phase-5.1/after-zh-settings.png)

![v0.5.1 的提交拓扑与详情分组](docs/screenshots/phase-5.1/after-topology.png)

参阅[桌面构建与使用](docs/desktop.md)、[交互工具](docs/interaction-tools.md)、[研究工作区](docs/spatial-workspace.md)和[索引与缓存](docs/repository-index.md)。

## 安装 CLI

使用仓库锁定的 Rust 1.88.0，以及位于 `PATH` 中的 Git 2.48 或更新版本。仓库目录可以包含空格。

```sh
cargo install --path crates/cli --locked
repoverse --version
repoverse --help
```

也可以在源码目录运行 `cargo run -p repoverse-cli -- info .`，或执行 `cargo build --workspace --release` 后使用 `target/release/repoverse`。Windows 的发布二进制为 `target\release\repoverse.exe`。

## 使用

以下命令以当前目录为目标仓库。公开源码的第一个提交已包含示例中的文件。

```sh
repoverse info .
repoverse refs .
repoverse branches .
repoverse tags .
repoverse commits . --limit 100
repoverse commits . --all --limit 100 --skip 100
repoverse graph . --format json
repoverse tree . HEAD --recursive
repoverse show . HEAD:README.md
repoverse show . HEAD --path Cargo.toml --max-bytes 4096
repoverse show . HEAD:apps/desktop/assets/repoverse.png --raw > logo.png
```

在含有相应分支、Tag 和至少两个提交的仓库中，可以为历史设置多个起点和排除点，并比较两个快照。将示例的 Revision 替换为目标仓库中的名称。

```sh
repoverse commits . --rev main --rev develop --exclude v1.0
repoverse diff . 'HEAD~1' HEAD
repoverse diff . 'HEAD~1' HEAD --no-patch --format json
```

- `commits` 默认从当前 worktree 的 HEAD 开始，`graph` 默认从所有可解析为 Commit 的引用及 HEAD 开始。`--rev` 和 `--exclude` 可重复指定。
- `tree`、`show` 和 `diff` 使用 Git 快照。由 `tree --format json` 得到的 Base64 路径可传入 `show <repo> <rev> --path-base64 <data>`。使用 `--raw` 输出文件原始字节。
- `--format json` 将单个版本化 JSON 对象写入 stdout。`-v` 将 Git 诊断日志写入 stderr。成功、运行失败和命令用法错误的退出码分别为 0、1、2。
- 空仓库的 `info` 显示 unborn HEAD，默认的 `commits` 和 `graph` 返回空数据。读取具体快照需要有效 Revision。

## 技术栈与架构

项目使用 Rust 2024、系统 Git、Godot 4.6.3、gdext 0.4.5 和桌面对象索引的 SQLite。CLI 直接消费 Rust 数据。桌面经 GDExtension 调用应用层，应用层后台捕获引用快照、读取 Git 对象及生成布局。原始 Git 数据、拓扑、布局、渲染和可编辑的研究状态各自建模。2D、3D、搜索和播放用完整对象 ID 与会话行号定位。同一快照内的研究操作只写入应用本地数据和缓存。见[架构](docs/architecture.md)、[数据模型与 JSON](docs/data-model.md)和[架构决策](docs/decisions/README.md)。

## 性能与限制

Phase 3 的 Windows 11、RTX 5060 Ti、ANGLE D3D11 图形压力测试在专用 1440×900 视口中核对了 100,000 个独立提交节点、99,999 条父边、零标签及零聚合。同步开启时帧时间 P50 / P95 / P99 为 8.17 / 9.85 / 10.60 ms。Phase 4 加入分块预筛选后，相同框选区域仍选中 8,280 个提交，P95 从 1.11 秒降至 187 ms。常规视口按空间块预算近景细节，远景使用聚合。实测和复现步骤见 [Phase 3 基线](docs/phase-3-performance.md)和 [Phase 4 复测](docs/phase-4-performance.md)。

Code World 按目录分页，每页最多 1,024 个地块。十万文件夹具的完整树与批量大小读取 P50 / P95 / P99 为 311 / 475 / 601 ms。真实显示数量、图形帧时间、搜索和版本切换分别记录在[代码世界性能报告](docs/phase-4-performance.md)。

单个图形窗口最多容纳 100 万会话行，超出窗口的命中仍可用完整 ID 查询详情。工作区最多选择或加入 10,000 个提交，万对象编辑及撤销可产生约 0.15–0.23 秒的 P95 长帧。提交拆解、预览、Diff 和比较各有资源上限。仓库读取在本地离线完成，桌面预览展示纯文本或对象信息。桌面分发与实际图形验证目前以 Windows x64 为准。[已知边界](docs/phase-3-report.md#已知边界)

## 路线图

下一步关注跨平台图形验收、大目录搜索和编辑长帧。语义依赖分析保留为后续实验。见[路线图](docs/roadmap.md)。

## 开发

```sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo build --workspace --release
```

集成测试通过 Git 创建独立临时仓库。CI 为 Windows、Linux 和 macOS 配置 Rust 检查，Windows 另有 Godot Headless 冒烟。桌面打包需另跑独立目录验收。原始性能 JSON、截图及夹具生成脚本保存在仓库中。见[开发规范](AGENTS.md)。

## 许可证

RepoVerse 项目许可证尚未确定。便携包中的 Godot 和 Rust 依赖声明见包内的 `ThirdPartyNotices.txt`。
