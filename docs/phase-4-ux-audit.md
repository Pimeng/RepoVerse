# Phase 4 图形交互验收

Windows 11 x64（26200）、Godot 4.6.3 stable、NVIDIA GeForce RTX 5060 Ti。最终七组图形回归使用 1440 × 900 的真实窗口、Compatibility 渲染和垂直同步。独立解压的 Windows 便携包另通过二维拓扑、3D Explorer 与 Code World 三个入口检查。

Windows 桌面实录保留了鼠标和键盘操作，从 Commit Explorer 进入气象站夹具，深入运行时目录、打开历史文本和 Diff，再回到代码城市、切换版本叠层与并排视图，最后返回提交视图。自动回归在生产主场景中通过控件信号、相机和播放器方法操作真实 Git 仓库，并等待实际绘制完成。另一个独立图形测试向根视口注入鼠标事件，使用固定的模拟页面核对拾取与手势。[实机操作录屏](https://github.com/Pimeng/RepoVerse/releases/download/v0.5.0-alpha/RepoVerse-v0.5.0-alpha-code-world.mp4) · [生产场景图形回归](../apps/desktop/tests/code_world_gui.gd) · [鼠标事件回归](../apps/desktop/tests/code_city.gd)

## 十项操作

| 操作 | 验收方式与实际结果 |
| --- | --- |
| 1. 从 Commit Explorer 进入 | 实录中从四提交夹具的提交视图进入代码城市。七组真实仓库窗口均核对了打开前的完整选中 ID 与首个城市帧的 ID。 |
| 2. 从全局深入目录和文件 | 实录从根目录进入 `runtime/` 并选中 `engine.rs`。图形回归在 RepoVerse 固定基线上进入 `crates/core/src/` 并定位 `model.rs`。独立鼠标事件测试核对目录屋顶的双击结果和原始路径。 |
| 3. 查看历史文件内容 | 实录展示 `runtime/engine.rs` 的只读文本。七组图形回归均核对预览窗口打开且文本非空，并保存、重新定位一条带提交 ID 与原始路径的研究记录。 |
| 4. 播放含增删改名的历史 | 四种规模的气象站夹具均沿完整四提交首父路径播放到指定末帧。序列依次建树、增加测试、移动 `src/engine.rs` 至 `runtime/engine.rs` 并删除旧笔记、修改运行时与说明。图形回归交换中间两个提交的方向后仍得到 Git 返回的两条不同路径。Git 上游与 TypeScript 各播放了固定版本结尾的四个真实首父快照。 |
| 5. 暂停并自由观察 | 多版本窗口回归启动倒放并暂停，旋转相机，等待后确认提交 ID 未推进且播放器保持暂停。连续跳到首帧、末帧后核对最终游标与目标提交。独立鼠标测试确认拖动确实改变相机变换。 |
| 6. 比较两个版本 | 实录经版本对话框进入比较，在同一空间的变化覆盖与左右并排两种模式间切换。图形回归核对固定基准和目标 ID，绘制两种模式。独立图形用例还检查仅显示变化，以及跨目录移动时各侧实际存在的实例数。 |
| 7. 从变化文件打开 Diff | 实录可见文件预览、版本补丁与返回操作。四个夹具在最后两个快照的 `runtime/` 中选择修改文件，正式 Diff Viewer 返回包含 `fahrenheit` 的 Git 补丁。从 Diff 返回后仍是原目标版本。 |
| 8. 返回原提交观察位置 | 实录最后返回 Commit Explorer。七组回归在进入前保存相机状态，离开时逐项核对视图、完整选中提交和相机状态字典，全部通过。 |
| 9. 在大型文件树中搜索、框选、切换 | 十万文件夹具从整树搜索定位 `catalog/station-099990.csv`，核对所在目录、页偏移与选区。随后在 33,332 个子项的目录中框选当前页的 1,024 项，完整操作耗时 18.001 ms。切换到首父并保留该目录耗时 105.542 ms。框选耗时取自窗口中的框选计算与选区更新，Shift 拖动的事件分派由独立图形用例验证。 |
| 10. 切仓、关窗和资源回收 | 七组回归分别从代码城市返回提交视图，切换到另一座夹具仓库，再打开 Code World，核对只显示新仓库选中的提交且研究记录为空。关仓两秒后城市数据和实例表均为空。十万文件夹具的私有提交量从大目录下的 405.98 MiB 变为关闭两秒后的 356.83 MiB。另有同一进程两轮百万提交会话的延时采样，两次关闭 30 秒后的私有量分别为 321.05 和 332.03 MiB。[延时回收原始记录](benchmarks/windows-phase-4-million-close.json) |

## 复核材料与边界

RepoVerse 自身固定到公开基线 `b5a1c9feada6118210405e9839590cdbaabb9945`，共 248 个文件、40 个目录，首父路径仅有该根提交。公开多版本窗口分别使用 Git 上游的 `0b6218211dbf6e1161bfe29c645fa13a56f34c57`（4,876 个文件）和 TypeScript 的 `23091b541b898c22c9695f72b417bdb631261c37`（69,719 个文件）。TypeScript 的宽目录含 25,172 个直接子项，当前页提交 1,024 个实例，按屋顶中心投射可区分 998 个文件，页外 24,148 项，额外聚合标记为零。[RepoVerse 基线城市](screenshots/phase-4/repoverse-baseline.png) · [Git 上游城市](screenshots/phase-4/git-code-city.png) · [版本并排比较](screenshots/phase-4/temporal-layers.png) · [运行时文件的实际补丁](screenshots/phase-4/runtime-diff.png)

此次实机回归修正了窄窗口路径对话框的确认按钮可见性、版本跳转期间过期结果覆盖、搜索显示名与非 UTF-8 路径的对应，以及未变化文件打开 Diff 的空结果提示。原生集成测试另覆盖浅克隆边界、缺失的显式祖先、字节路径定位和超出摘要保留上限的诊断。图形密度、分位帧时间及资源留存按各自的测量范围列出。Windows 以外的桌面体验仍待实机验收。[夹具生成器](../scripts/code_world_fixture.py) · [图形场景及七组参数](../scripts/code_world_gui.py) · [原生测试](../crates/application/tests/code_world.rs) · [性能实测](phase-4-performance.md)
