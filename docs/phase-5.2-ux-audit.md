# Phase 5.2 桌面交互验收

## 文件考古（A）

在 Windows 11 x64 的 Godot 4.6.3 图形窗口打开本地 `git/git` 镜像，固定快照为 `566b6997dd4710b625c0882cf10a7443bf52d183`。仓库有 83,187 个可达提交，首父路径包含 24,583 个提交。进入代码城市，从搜索结果选中 `builtin/commit.c`。生命周期中筛选重命名，预览对应的 1,310 行源码，再打开显示 `R100` 的事件补丁。使用返回按钮回到同一事件，点击定位提交。拓扑选中合并提交 `2e0e8b68e3ba8ea87f001c45c78f9b7ce549c61f`。用 Git 独立核对首父版本 `e007240cb940811a6e075d35f5c3a93a44c54f5a`，两侧路径分别为 `builtin-commit.c` 与 `builtin/commit.c`。

范围选择器最初在应用读取语言配置前创建，中文启动时仍带英文选项。改为在主题和语言就绪后创建。Git 相似匹配受限时，覆盖摘要直接标出限制。书签保留事件类型、自定义 UTC 端点、当前事件与源码显示状态。测试保存重命名和单日条件，再还原此视图并核对当时的提交。

在最终 Windows 便携包上复查同一操作链。`WeatherResearch.git` 历史快照中的 `runtime/engine.rs` 显示创建、迁移和修改。选择 `40ab0672fa1ee830a8752e4da37afa1ee1db105d` 后，源码预览为 57 B 和 1 行。打开 Diff 显示 `src/engine.rs` 到 `runtime/engine.rs` 的 100% 重命名。返回按钮还原到同一事件和已开的源码预览。[便携版源码和迁移事件](screenshots/phase-5.2/a-portable-rename-source.jpg)

## 热点下钻（B）

在最终便携版选择 `71cdee8c7ae7badefd6cc4549f4aff0ada20f93b`，从检查器进入代码城市。根目录选择 `Changes` 与最近 90 天，界面显示 2024-04-19 到 2024-07-18（UTC）。`/runtime` 排第一，为 2 次变化，`/docs` 为 1 次，`/README.md` 为 0。双击 `/runtime` 后，`/runtime/engine.rs` 保留 2 次变化。选中该文件并点击定位，拓扑选中 `71cdee8c7ae7badefd6cc4549f4aff0ada20f93b`，检查器显示运行时代码和文档的两项变化。Git 独立核对得到 7 月 7 日的迁移和 7 月 18 日的代码修改。9 月 8 日修改 README 的后续提交位于快照之外。[根目录热力图和排名](screenshots/phase-5.2/b-portable-hotspot-root.jpg)

## 作者活动（C）

从同一快照的 History 打开贡献者活动。最近 90 天结果中 Morgan 对应 1 个提交、3 个路径以及 `+0 −1` 行，Casey 对应 1 个提交、2 个路径和 `+2 −0` 行。切换到全部可用历史后，Morgan 默认保留选中，并新增显示 Rea 与 Owen 的较早提交。Morgan 的路径菜单列出 `/legacy/notes.txt`、`/src/engine.rs` 和 `/runtime/engine.rs`。Git 的一次删除及一次保留两侧路径的重命名与该结果一致。作者筛选仍锚定 7 月 18 日，9 月的提交不计入活动。[作者活动和 Git 身份](screenshots/phase-5.2/c-portable-author-activity.jpg)

## 研究现场恢复（D）

在 Windows 11 x64 的 Godot 4.6.3 图形窗口打开双提交夹具，定位 `bc771dafd0ee2c56b99356f02b1eeb0d530d4d32`，在三维视图创建工作台 `Fixture investigation`。用 `Ctrl+7` 进入代码城市并点选 `README.md`，保存带分类 `Fixture study` 的书签 `Historical README`。新建笔记 `README history review`，分别关联当前提交和该历史文件。用 `Alt+F4` 退出，在同一隔离应用数据目录中启动新进程，验证工作台仍在，并通过书签重新打开同一提交的 `README.md`。[笔记与两项关联](screenshots/phase-5.2/d-note-associated.jpg) · [重启后恢复的书签](screenshots/phase-5.2/d-bookmark-restored.jpg)

## 会话分享（E）

在研究库查看导出预览，用文件对话框保存 2,225 字节的版本 1 `.repoview`。文件包含一份书签、一则带有两项关联的笔记和一个命名工作台。关闭源程序，从新的独立应用数据目录启动，打开该文件，并在导入预览中手动选中另一份本地克隆。导入后打开历史文件书签，查看笔记中的提交和文件关联，再在三维视图打开工作台，确认它定位到同一提交。[导出预览](screenshots/phase-5.2/e-export-preview.jpg) · [独立应用数据目录中恢复工作台](screenshots/phase-5.2/e-workbench-restored.jpg)

另用三个夹具验证边界。缺少对象的研究文件列出完整对象 ID，并显示 2 项引用中有 1 项不可用。格式版本为 `999` 的文件和语法损坏的 JSON 均在预览之前被拒绝，原工作台仍可见。图形测试发现切换文件对话框模式会重置自定义标题，且查询完成后预览仍留有「正在检查引用的提交…」。现已改为在设置模式后应用标题，并以结果替换查询进度。缺失对象截图记录的是修复前的图形现场。新增的 headless 研究回归验证标题和查询完成状态。[导入预览中的缺失对象](screenshots/phase-5.2/e-missing-commit.jpg)

## 大型仓库分析（F）

以最终 Windows 便携版打开十万提交夹具 `bench-100000`，固定快照为 `bb789abf150969f4c5531b3142a27d9528c8b9fb`。从代码城市启动扫描，在进度 37% 时切换至 Files，选中 `README.md` 时进度仍在进行，随后点击底栏 Cancel。面板显示 `Canceled`，其后验证文件视图显示 48 B、3 行以及 `Commit 100000`。返回代码城市，将时间范围切到全部可用历史。鼠标在分析面板外拖动，分析进行至 67% 时已能看到相机角度改变。该轮完成时报告扫描到根、100,000 个提交和 100,001 条变更。两轮切换、文件选择、取消和相机拖动均通过真实图形窗口操作。

在独立应用数据目录打开百万提交夹具 `bench-1000000-phase2`。Git 计数为 1,000,000，固定快照为 `834473d5113a591f264e67531668c676c5a885ba`。Code World 中拖动相机后，面板仍显示 55% 的分析进度。点击 Files 时进度为 76%，随后打开 `README.md`，文件预览显示 49 B 和 `Commit 1000000`。该轮明确报告到达当前扫描上限，已处理 100,000 个提交及 100,000 条变更。将时间范围切到全部可用历史触发第二轮，点击底栏 Cancel 后显示 `Canceled`，文件预览仍保留。另一组六轮实机图形基准验证了取消后旧响应不会写回，并记录帧间隔和关闭仓库后的资源变化。[性能记录](phase-5.2-performance.md) · [六轮原始记录](benchmarks/windows-phase-5.2-gui-cancel.json)

## 视觉与交互回归（G）

使用最终 Windows 便携版，按 `940×700` 客户区启动，截图边界含标题栏为 `942×732`。左侧导航收为图标栏。通过图标从提交拓扑切到代码城市，再打开仓库分析，确认筛选、排名和图例均在窗口内，右侧检查器仍可辨读。本轮此前在同一便携包中切换过英文与简体中文，使用应用内 150% 界面缩放，启用减少动画，并将搜索改为 `Ctrl+Shift+F` 后打开本地化的历史文件搜索。测试覆盖应用内部缩放，Windows 系统 DPI 沿用原设置。

## 复现环境

热点和作者场景使用 `scripts/code_world_fixture.py` 的可重复本地裸仓库。`--analysis-demo` 生成五个提交、四个原始标识以及可独立核验的日期分布。历史工作点为倒数第二个提交，后续提交修改 `README.md`。该文件可用来核对分析窗口是否正确停在选定快照。

```powershell
python scripts/code_world_fixture.py target/WeatherResearch.git 40 --analysis-demo
git -C target/WeatherResearch.git log --first-parent -m --find-renames --format='%h %an %cs' --numstat 'HEAD~1' --since='2024-06-18'
./scripts/desktop.ps1 -Action Smoke
```
