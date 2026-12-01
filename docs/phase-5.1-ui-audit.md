# Phase 5.1 桌面视觉审查

## 实施前

基线为 `v0.5.0-alpha`，完整提交 `92d41a93b4711da5475a6e1c3f85d36fcaae04e3`。从该提交提取桌面工程，用 Godot 4.6.3 的 Windows OpenGL 图形窗口在 1440 × 900、100% 界面缩放下依次打开欢迎页、拓扑、设置、历史、文件、差异、三维与代码城市。仓库为 `scripts/code_world_fixture.py` 生成的 WeatherArchive.git，含四个提交和 1,000 个文件。基线使用默认英语和临时会话设置。

| 优先级 | 页面及证据 | 观察到的问题 | 调整方向 |
| --- | --- | --- | --- |
| P0 | [欢迎页](screenshots/phase-5.1/before-welcome.png)、打开或切换仓库 | 中心只有小菱形和按钮，未打开仓库时仍占用两侧栏和空工具条。打开、刷新、导航在头部缺少分组。 | 给打开入口完整空间，仓库切换保留单一入口，显示活动任务、错误与重试方式。 |
| P0 | [设置](screenshots/phase-5.1/before-settings.png)、其他模态和菜单 | 设置使用引擎默认灰色浮窗。视觉焦点落在快捷键清单和「恢复默认」，显示设置入口在列表末尾，搜索无匹配时缺少反馈。 | 搜索和页脚固定，按用途分组，显示快捷键键帽，明确重置范围，打通主题继承与键盘退出。 |
| P0 | [Code World](screenshots/phase-5.1/before-city.png)、[三维探索](screenshots/phase-5.1/before-spatial.png) | 两个视图的版本、视角、模式、播放和状态散落在多层横排中，多个符号按钮依赖字体且含义难辨。 | 分组高频动作和播放控件，留出可拾取的画布，窗口变窄时仍可触达。 |
| P1 | [拓扑和详情](screenshots/phase-5.1/before-topology.png) | 导航图标混用字符，仓库统计像三枚普通按钮。右栏中完整 ID、正文、操作、作者和关系彼此紧贴，长内容难以扫描。 | 用统一图标和选中态；统计名称与数值对齐；按阅读顺序排列详情并保留完整复制、来源和比较基准。 |
| P1 | 历史、搜索、文件、Diff | 历史结果的字段用空格拼接；无匹配和加载反馈主要出现在页脚；Diff 两个版本输入后来源和目标不明显。 | 让筛选、结果、对象路径和版本方向可辨识，优先保障内容和长字符串的阅读宽度。 |
| P1 | 全局控件、缩放、过渡 | 表面反复描边，字体图标随系统回退而改变。控件、弹窗和原生列表的悬停、键盘焦点和禁用样式不一致。 | 集中管理颜色、文字、间距、密度、图标和短动效，验证窄窗、中英文与 150% 缩放。 |

### 保留的交互与数据边界

三栏布局及分隔拖动、导航顺序、可改快捷键、历史返回、原生目录选择、提交选择与两个探索空间的相机/拾取/播放继续沿用。Git 原始路径和完整对象 ID、后台查询和缓存、拓扑布局、实例分批和工作区持久化均沿用既有契约。桌面端继续离线只读。

## 实施后对照

| 场景 | v0.5.0-alpha | v0.5.1-alpha |
| --- | --- | --- |
| 欢迎 | ![旧欢迎页](screenshots/phase-5.1/before-welcome.png) | ![新欢迎页](screenshots/phase-5.1/after-welcome.png) |
| 设置 | ![旧设置弹窗](screenshots/phase-5.1/before-settings.png) | ![新设置面板](screenshots/phase-5.1/after-settings.png) |
| 提交详情 | ![旧三栏](screenshots/phase-5.1/before-topology.png) | ![新三栏](screenshots/phase-5.1/after-topology.png) |
| 三维探索 | ![旧工具条](screenshots/phase-5.1/before-spatial.png) | ![新工具条](screenshots/phase-5.1/after-spatial.png) |
| Code World | ![旧城市工作区](screenshots/phase-5.1/before-city.png) | ![新城市工作区](screenshots/phase-5.1/after-city.png) |

### Windows 图形窗口验收

环境为 Windows 11 x64、Godot 4.6.3 stable、OpenGL Compatibility、GeForce RTX 5060 Ti、Git 2.55.0。默认视图为 1440 × 900。打开应用后测试实际图形窗口，并从独立解压的 EXE 使用鼠标、键盘复查提交、Diff、三维、代码城市与设置。表内截图保留原始窗口分辨率。

| 项目 | 实际操作和结果 |
| --- | --- |
| 欢迎、打开与切换 | 无仓库时打开入口占整个工作区。由最近仓库菜单打开 WeatherArchive，又将空 bare 仓库送入拖放入口。加载期间有任务与取消按钮，空仓库可查看引用；不存在的目录显示 Git 错误并保留重新打开入口。关闭后返回欢迎页。 [仓库菜单](screenshots/phase-5.1/after-repository-menu.png) |
| 左侧导航 | 探索和仓库浏览分别对齐。当前项同时有背景、边缘标记和图标反馈；引用名称与计数分列。920 × 600 时七个视图可逐项点击。 [紧凑导航](screenshots/phase-5.1/after-narrow-city.png) |
| 右侧详情 | 核对选中 HEAD 的标题、完整 ID 复制入口、作者、父提交、变更列表和底部快捷操作；F7 收起与恢复均生效。通过“打开差异”可得到该父对象与当前提交的真实补丁。 [拓扑与详情](screenshots/phase-5.1/after-topology.png) |
| Code World | 从详情进入代码城市，双击 catalog 后显示 332 个文件与对应目录；关闭设置后仍留在该目录。另打开 Git 的固定提交核对大根目录的地块、标题和工具条。 [Git 根目录实图](screenshots/phase-5.1/git-city.png) |
| 三维探索 | Ctrl+6 切到真实图形视图，确认布局与相机控件、一个播放区、时间游标和选中提交。固定夹具跑过节点拾取、相机、播放、时间拖动及关闭释放。 [三维截图](screenshots/phase-5.1/after-spatial.png) · [图形采样](phase-5.1-performance.md) |
| 历史、文件与 Diff | 顶栏搜索将焦点送入历史搜索框，输入无匹配词后旧行清空并显示说明。打开历史树和 Git 补丁，查看两个完整比较端点。窄视口预览区可纵向分割。 [结果列](screenshots/phase-5.1/after-history.png) · [无匹配](screenshots/phase-5.1/after-search-empty.png) · [文件树](screenshots/phase-5.1/after-files.png) · [Diff](screenshots/phase-5.1/after-diff.png) |
| 设置 | 从齿轮菜单进入，切换减弱动态效果，验证搜索、空结果、键位冲突、还原、落盘回读、Esc 和关闭按钮。搜索与页脚留在可见区域，关闭后回到原视图。 [设置](screenshots/phase-5.1/after-settings.png) |
| 菜单、右键菜单、Tooltip | 打开最近仓库与设置菜单，在历史输入框用右键呼出编辑菜单，悬停刷新按钮查看提示；浮层与编辑窗口具有一致的深色表面和焦点样式。 [Tooltip](screenshots/phase-5.1/after-tooltip.png) |
| 尺寸与 DPI | 920 × 600 下逐项访问七个视图并打开设置。另以 2400 × 640 宽窗和 920 × 1280 竖窗逐项检查工作区边界；1800 × 1080 实际窗口启用 150% 界面缩放，再访问七个视图，检查中英文设置的文字、键帽及矢量图标。物理显示器报告 96 DPI；跨不同系统 DPI 显示器的窗口迁移仍待验证。 [中文 150%](screenshots/phase-5.1/after-zh-settings.png) |
| 性能 | 在相同窗口和原生扩展下复测 1 万提交、十万文件的项目以及独立可辨的千节点密度夹具。帧时间、实际绘制数、关闭前后资源及差异见[对照报告](phase-5.1-performance.md)。 |

### 复现图形回归

在仓库根目录运行。以下命令使用新的临时目录。先通过桌面 Smoke 构建并部署 Debug 扩展。案例会打开真实窗口、改变窗口大小并保存截图；默认设置及最近仓库采用非持久会话。

```powershell
./scripts/desktop.ps1 -Action Smoke
$caseDir = Join-Path ([IO.Path]::GetTempPath()) ('rv-visual-' + [Guid]::NewGuid())
$shots = New-Item -ItemType Directory -Path (Join-Path $caseDir 'screens')
$repo = Join-Path $caseDir 'WeatherArchive.git'
$empty = Join-Path $caseDir 'Empty.git'
python scripts/code_world_fixture.py $repo 1000
git -c init.templateDir= init --bare --initial-branch=main $empty
& $env:REPOVERSE_GODOT --path apps/desktop --resolution 1440x900 --script res://tests/visual_shell.gd -- --no-restore --repository $repo --empty-repository $empty --capture $shots.FullName
```
