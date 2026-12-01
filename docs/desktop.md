# 桌面端构建、使用与发布

## 版本与依赖

- RepoVerse Desktop `v0.5.1-alpha`，Windows x64 便携版。
- Godot 4.6.3 stable 标准版和同版本的导出模板。Rust GDExtension 锁定 gdext 0.4.5，使用其 Godot 4.5 API 绑定，在 4.6.3 运行时加载。
- 开发工具链为 Rust 1.88.0 和 PowerShell 7。Windows 源码构建需要 MSVC 链接工具。
- 桌面用户需要 PATH 中的 Git 2.48 或更新版本。应用打开仓库时检查 Git。Windows 发布包提供 Godot 运行时与 Rust 扩展。

Godot 引擎和模板下载见 [Godot 4.6.3 发布档案](https://godotengine.org/download/archive/4.6.3-stable/)。开发环境可以用 Godot 编辑器的导出模板管理器安装模板。Windows 可使用下载包内的 `_console.exe` 查看启动和构建日志。

## 安装 Windows x64 便携版

从本地导出目录 `target/release/desktop` 取得 `RepoVerse-v0.5.1-alpha-windows-x86_64.zip` 及同名 `.sha256`。在下载目录执行以下命令，输出应为 `True`。解压到新目录后启动 `RepoVerse.exe`，保留同目录的 DLL 和第三方声明。[GitHub Releases](https://github.com/Pimeng/RepoVerse/releases)

```powershell
$zip = 'RepoVerse-v0.5.1-alpha-windows-x86_64.zip'
$expected = (Get-Content -LiteralPath "$zip.sha256" -TotalCount 1) -split '\s+', 2
(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ieq $expected[0]
```

Windows alpha 便携版当前未签名。在仓库选择器中打开本地目录或把目录拖入应用。配置和 SQLite 缓存由应用写入本地用户目录。

## 从源码运行

```powershell
$env:REPOVERSE_GODOT = (Get-Command godot).Source
./scripts/desktop.ps1 -Action Build -Profile Debug
./scripts/desktop.ps1 -Action Run -Repository (Resolve-Path .).Path
./scripts/desktop.ps1 -Action Smoke
```

第一行适用于 Godot 已加入 PATH 的环境。也可把 `REPOVERSE_GODOT` 设置为下载的可执行文件路径。`Build` 将动态库复制到 `apps/desktop/extensions/debug` 或 `release`。在 Windows 上，如果没有设置 `REPOVERSE_GODOT`，脚本先查找 `target/tools` 中的版本化控制台程序，再查找 PATH 中的 `godot`。`Smoke` 默认建立隔离的真实仓库，通过 Headless 场景验证 GDExtension、2D 与 3D 选择、历史筛选、文件、Diff 和配置，并单独验证时间播放、工作区编辑与保存格式。三栏、模态窗口、缩放和探索视图的实机验收见 [Phase 5.1 审查](phase-5.1-ui-audit.md)。

如果当前 Windows 图形驱动无法启动源码项目的 OpenGL 窗口，完成构建后可用 ANGLE D3D11 运行。

```powershell
& $env:REPOVERSE_GODOT --path apps/desktop --rendering-driver opengl3_angle -- --open (Resolve-Path .).Path
```

## 使用

从仓库菜单选目录，或者将目录拖入窗口。菜单也用于切换最近打开的仓库。普通仓库、bare、linked worktree、浅克隆及 SHA-256 仓库由同一只读后端处理。引用有变化时，状态栏上方会提示刷新以建立新快照。

| 操作 | 入口 |
| --- | --- |
| 打开目录、搜索快照、刷新 | `Ctrl+O`、`Ctrl+F`、`Ctrl+R`，macOS 使用 Command |
| 返回、前进 | `Alt+Left`、`Alt+Right`，或使用顶部箭头。相邻菜单可查看、跳转或清空本次会话的记录 |
| 切换主视图 | `Ctrl+1` 至 `Ctrl+5`，`Ctrl+6` 打开 3D Explorer |
| 调整或折叠面板 | 拖拽分隔线，`F6` 折叠导航，`F7` 折叠详情 |
| 调整高 DPI 显示 | 设置菜单可按系统 DPI 缩放，也可选择 100%、125% 或 150% |
| 操作拓扑图 | 滚轮缩放，拖拽平移，缩放到全图，小地图跳转。将焦点放在图上后，用上下键选择提交 |
| 定位、追踪和引用过滤 | 工具栏定位输入、详情面板父子链接、追踪父子历史、引用页的可达历史 |
| 查看历史文件 | 在 Files 选择提交，逐级展开目录。切换提交时会尝试恢复此前已选文件 |
| 比较提交 | 详情面板选择父提交，或在 Diff 输入两个完整对象 ID、会话中的引用名或唯一的已加载哈希前缀 |
| 取消后台查询 | 状态栏 `Cancel` 或 Escape |

文件预览提供行号、基础语法配色、文件大小和对象类型。图视图的虚线显示当前快照中未加载或缺失的父边。历史页显示固定快照的搜索覆盖和命中的完整对象 ID。可绘图窗口内的深历史命中会按需加载。应用配置位于 Godot 的 `user://desktop.cfg`，保存最近仓库、语言、窗口几何、快捷键和显示偏好。Windows 默认放在 `%APPDATA%\Godot\app_userdata\RepoVerse`。

## 3D Explorer

| 操作 | 入口 |
| --- | --- |
| 换布局 | 左上选择 Temporal River、Branch Tree 或 Galaxy。River 可在 Explorer 菜单改用真实提交者日期间距 |
| 环绕相机 | Navigate 中左键拖动旋转，Shift 加左键拖动平移。中键拖动平移和滚轮缩放可在各工具中使用。双击节点或在空间获得焦点时按 F 聚焦 |
| 自由飞行 | 选择 Free flight，右键或 Enter 捕获鼠标。WASD 移动，Q/E 垂直移动，Shift 加速，Alt 精细移动，滚轮调速，单击选择准星所指提交，Esc 释放 |
| 选择和移动 | `1`–`4` 切换工具。在 Select 中拖动框选，在 Move 中拖动提交或多选组。可以沿屏幕、指定轴或指定平面移动 |
| 展开和隔离 | Arrange 菜单提供展开预览、固定、隔离、隐藏、淡化、分组及恢复位置 |
| 研究和比较 | Workbench 菜单提取选择、切换工作台、保存标记和观察状态。选中两个提交后使用 Compare two selected commits。支持交换方向、筛选变化目录和打开文件 Diff |
| 路径与文件 | 使用 Inspect 点选提交，或点击 ◇ 打开已选提交的空间信息。查看父子、作者、引用及按页加载的目录和文件。多父提交先选比较基准。双击文件进入 Diff |
| 搜索和定位 | 从历史结果双击回到最近使用的拓扑视图。定位输入接受完整对象 ID、唯一前缀、HEAD 和快照引用 |
| 筛选与统计 | 点击 ≡ 组合引用、作者、UTC 时间、消息、合并和路径。默认淡化上下文，可切换为隐藏。统计区分别显示当前视口中的提交和聚合标记，点击刷新可按新视角重算。任意 Git 路径字节可用带 `base64:` 前缀的值输入 |
| 视觉与观察 | Explorer 菜单提供节点与线条大小、标签、间距、配色、动画、相机灵敏度和减弱动态效果。Cinema view 临时隐藏工作区侧栏，Esc 恢复 |

点击远景聚合可移近对应空间块，继续选中真实提交。选中已加载的提交后可通过引用页、详情或历史列表查看同一个 Object ID。切回二维会停止更新 3D 视口并保留相机。用 **Workbench → Save exploration** 保存工作区数据，再从仓库菜单选择 Close repository 释放会话。[工具与快捷键](interaction-tools.md) · [空间工作区](spatial-workspace.md)

图形工具栏的专注模式可以强调单个提交、从引用可达的历史、祖先、后代或选中提交所在的空间块。在菜单中选择退出并返回即可恢复进入前的观察位置。设置菜单可调整快捷键，查看本地仓库索引的占用、清理缓存或重建。详见[交互设计](interaction-design.md)和[索引说明](repository-index.md)。

## Code World

在提交详情点击 **Code World** 或按 `Ctrl+7`。双击目录进入子区域，使用上一级按钮回到父目录。双击文件读取当时的纯文本或对象信息，**Diff** 在对应提交和原始路径上打开补丁。用 **Path…** 选择首父路线或显式祖先，**Versions…** 设置版本比较，顶部的返回箭头恢复进入时的提交和相机。[代码城市、演化与比较操作](code-world.md)

## 播放历史

- 时间轴上的游标表示已出现的事件数。拖动游标、跳到开头、单步前后移动或切换倒放均保留当前 Inspector 选择。
- Topology 按父先于子的逻辑顺序播放。Committer date 和 Author date 用原始 Git 日期排序，并为早于已加载父提交的事件显示提示。
- 播放菜单支持按提交或 UTC 日期跳转、定位到 Tag 指向的提交、设置循环起点和终点、调速、跳过超过 30 天的日历间隔，并在隐藏、预览和轮廓之间切换未来节点。
- Auto camera 跟随活动区域并节流更新。选择环绕或飞行操作可以立即接管视角。活动游标只影响空间可见性，详情和文件仍使用独立的用户选择。

引用与 Tag 表示采集会话时的目标。日历顺序取自提交签名时间。历史上的引用变更时间需要其他记录才能推断。

## 导出与验收

```powershell
./scripts/desktop.ps1 -Action Export -Profile Release -Preset 'Windows Desktop'
./scripts/desktop.ps1 -Action Verify -Repository (Resolve-Path .).Path
```

Windows 输出位于 `target/release/desktop`。脚本把 `RepoVerse.exe`、原生 DLL 和第三方声明压缩成 ZIP，并生成同名 `.sha256`。Verify 会校验 SHA-256、归档结构及 EXE 文件版本，把产物解压到临时目录并用受限 PATH 打开同一测试仓库的 2D 拓扑、3D 提交与 Code World 入口。运行 Verify 需指定至少有一个提交的本地仓库，建议选用隔离夹具。

Linux x86_64 导出预设为 `-Preset Linux`，程序和 `librepoverse_gdextension.so` 同目录分发。macOS 使用 `-Preset macOS`，需要 Xcode 命令行工具和 Rust 的两个 Darwin 目标。脚本用 `lipo` 合并两种架构的 GDExtension。Linux 和 macOS 预设仍待对应系统进行 GUI 和便携分发验收。签名与公证属于后续分发流程。
