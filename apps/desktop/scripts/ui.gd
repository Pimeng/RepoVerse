extends RefCounted

const BG := Color("#11151e")
const SURFACE := Color("#161b26")
const RAISED := Color("#1c2330")
const LINE := Color("#2a3345")
const TEXT := Color("#eaf0fa")
const MUTED := Color("#a3afc3")
const QUIET := Color("#78869d")
const ACCENT := Color("#ff9b83")
const GREEN := Color("#78d6ae")
const BLUE := Color("#83b4fb")
const RED := Color("#ff8990")
const RADIUS := 5
const ICON_SIZE := 19
const TRANSITION := 0.14
const LANES := [Color("#ff9b83"), Color("#82b5fb"), Color("#77d7ad"), Color("#bfa0fb"),
	Color("#edd17f"), Color("#78d0d8"), Color("#e295bd")]
const WORDS := {
	"Back": "后退", "Forward": "前进", "Camera": "相机", "Search": "搜索", "Filters": "筛选",
	"Searching…": "正在搜索…", "Contains": "包含", "Hash, message or identity": "哈希、提交消息或身份",
	"Full snapshot · %d commits": "完整引用快照 · %d 个提交", "Partial snapshot · %d commits searched": "部分快照 · 已搜索 %d 个提交",
	"Locating commit…": "正在载入并定位提交…", "Commit is outside the displayed graph. Search the snapshot to locate it.": "提交位于当前图形范围之外，请通过快照搜索定位。",
	"Inspector opened. This commit is beyond the one-million-row graph limit.": "已打开提交详情。该提交位于图形视图的一百万行上限之外。",
	"Exploration history": "探索历史", "Clear exploration history": "清空探索记录", "Current position": "当前位置",
	"Workspace settings…": "工作区设置…", "Workspace settings": "工作区设置", "Find a setting or shortcut": "搜索设置或快捷键",
	"Press a shortcut. Esc cancels.": "请按下新的快捷键。Esc 取消。", "Default shortcuts restored.": "已恢复默认快捷键。",
	"Already assigned to %s": "该快捷键已分配给「%s」", "Reserved for navigation": "此按键用于导航",
	"Restore defaults": "恢复默认设置", "Zoom speed": "缩放速度", "Camera inertia": "相机惯性", "Show control guide": "显示操作提示",
	"Repository index…": "仓库索引…", "Repository index": "仓库索引", "Rebuild this index": "重建此仓库索引",
	"Clear this index": "清除此仓库索引", "Clear all indexes": "清除全部仓库索引",
	"Drag to seek · wheel to zoom · middle-drag to pan · double-click to fit": "拖动定位 · 滚轮缩放 · 中键拖动平移 · 双击显示全范围",
	"Playback position": "播放位置", "Layout": "布局",
	"Alt-click to cycle overlapping commits.": "Alt 加单击可轮换重叠的提交。",
	"Spatial group · %d commits": "空间分组 · %d 个提交",
	"Gold: tags · gray: merges · purple: search page · green: filter span · white: selection": "金色代表标签，灰色代表合并，紫色代表当前搜索页，绿色代表筛选跨度，白色代表选中提交。",
	"Calendar bars show the number of commits per interval. Topology ticks show event rank and recorded committer date.": "日历柱形显示各区间的提交数量。拓扑刻度显示事件序号与记录的提交者日期。",
	"Focus mode": "专注模式", "Emphasize related commits in the loaded graph": "在已加载图中突出相关提交",
	"Selected commit": "选中的提交", "History reachable from a reference…": "从引用可达的历史…",
	"Ancestors of selection": "选中提交的祖先", "Descendants of selection": "选中提交的后代",
	"Spatial group of selection": "选中提交所在空间块", "Leave focus and return": "退出专注并返回",
	"Open folder": "打开文件夹", "Open repository": "打开仓库", "Recent repositories": "最近打开的仓库",
	"Topology": "拓扑图", "History": "提交历史", "References": "引用", "Files": "文件", "Diff": "差异",
	"Repository": "仓库", "Inspector": "提交详情", "Workspace": "工作区", "Refresh": "刷新",
	"Search loaded history": "搜索已加载历史", "Settings": "设置", "Fit view": "适应视图",
	"Local branches": "本地分支", "Remote branches": "远程跟踪分支", "Tags": "标签", "Other refs": "其他引用",
	"Read-only": "只读", "Ready": "就绪", "Cancel": "取消", "No active repository": "尚未打开仓库",
	"Select a commit to inspect it.": "选择一个提交以查看详情。", "Explore a repository": "探索 Git 仓库",
	"Browse the evolution of a local Git repository.": "浏览本地 Git 仓库的演化历史。",
	"Choose a folder or drop it anywhere in this window.": "选择文件夹，或将文件夹拖入窗口。",
	"Open a local Git repository": "打开本地 Git 仓库", "Loading repository…": "正在加载仓库…",
	"No commits yet": "暂无提交", "Detached HEAD": "分离的 HEAD", "References changed": "引用已变化",
	"Language": "语言", "Previous": "上一页", "Next": "下一页", "All references": "全部引用",
	"Filter references": "筛选引用", "Locate": "定位", "Clear highlight": "清除高亮", "Reachable history": "可达历史",
	"Copy hash": "复制哈希", "Browse files": "浏览文件", "Open diff": "打开差异", "Author": "作者",
	"Committer": "提交者", "Parents": "父提交", "Children": "子提交", "Compare": "比较",
	"Apply": "应用", "From": "基准提交", "To": "目标提交", "Commit hash or reference": "提交哈希或引用",
	"Select a file to preview it.": "选择文件进行预览。", "Binary file": "二进制文件",
	"Preview exceeds 512 KiB.": "预览超过 512 KiB。", "View patch": "查看补丁", "Copy patch": "复制补丁",
	"No changes": "没有变化", "Load more": "加载更多", "No matching commits": "没有匹配的提交",
	"Commit graph": "提交拓扑", "Reading commit…": "正在读取提交…", "Opening history…": "正在读取历史…",
	"Choose a commit to browse files.": "选择要浏览文件的提交。", "No repository opened": "未打开仓库",
	"Open…": "打开…", "Shallow": "浅克隆", "Bare": "裸仓库", "Close": "关闭",
	"Search hash, subject or author": "搜索哈希、标题或作者", "Navigation": "导航",
	"Toggle navigation": "折叠或展开导航", "Toggle inspector": "折叠或展开提交详情",
	"Repositories": "仓库列表", "No recent repositories": "暂无最近打开的仓库",
	"Loading…": "加载中…", "Canceled": "已取消", "Commit": "提交", "Empty tree": "空树",
	"Repository snapshot": "仓库快照", "Git unavailable": "Git 不可用", "Copy shown patch": "复制当前补丁",
	"Child → parent. Dashed edges indicate unavailable parents.": "子提交 → 父提交。虚线表示缺失或尚未加载的父提交。",
	"Unified": "统一差异", "Submodule": "子模块", "Symbolic link": "符号链接",
	"Trace ancestry": "追踪父子历史", "Interface scale": "界面缩放", "System": "系统",
	"3D Explorer": "三维探索", "Temporal River": "时间河流", "Branch Tree": "分支树", "Galaxy": "星系",
	"Orbit": "环绕", "Free flight": "自由飞行", "Auto camera": "自动相机", "Cinema view": "简洁观察模式",
	"Focus selected commit": "聚焦选中提交", "Reset camera": "重置相机", "Close repository": "关闭仓库",
	"Inspect selected commit in space": "展开选中提交的空间信息", "Close spatial inspection": "收起空间信息",
	"Changes": "变化", "Metadata": "元数据", "Reading changes…": "正在读取变化…", "Change map": "变化关系图",
	"Choose parent…": "选择比较基准…",
	"Changes relative to the selected parent": "相对于所选父提交的变化",
	"Choose one parent to see changes relative to that commit.": "选择一个父提交，查看相对于该提交的变化。",
	"%d changed files": "%d 个变化文件", "%d files  +%d  −%d  ◇ %d": "%d 个文件  +%d  −%d  ◇ %d",
	"Showing %d of %d changed files within the inspection limit.": "受详情上限约束，显示 %d 个文件（共 %d 个）。",
	"Expand the change hierarchy": "增大变化层级间距", "Load changes": "加载变化", "Show all changes": "显示全部变化",
	"Added": "新增", "Modified": "修改", "Deleted": "删除", "Renamed": "重命名", "Type changed": "类型变化",
	"Change actions": "变化操作", "Pin change to workspace": "固定变化至工作区", "Toggle directory": "展开或折叠目录",
	"Hide unrelated changes": "隐藏无关变化", "Restore changes": "恢复变化显示", "Add changes to workspace": "将变化加入工作区",
	"Return to 3D": "返回三维", "The requested path is outside the diff preview.": "该路径超出差异预览范围。",
	"Explorer settings": "探索设置", "Building spatial layout…": "正在计算空间布局…", "Expanded group of %d commits": "已展开包含 %d 个提交的空间块",
	"Pin or unpin selected commit": "固定或取消固定选中提交", "Compare selected pair": "比较所选的两个提交",
	"Commit comparison": "提交比较", "Swap": "交换方向", "Comparing commits…": "正在比较提交…",
	"Finding related commits…": "正在查找关联提交…", "Select two commits to compare.": "选择两个提交进行比较。",
	"Outside current graph": "图形窗口之外", "Checking…": "正在检查…", "Checking object availability…": "正在检查对象可访问性…",
	"Object unavailable in Git": "Git 对象不可用", "Availability unknown": "可访问性未知",
	"Same commit": "同一提交", "Source is a direct parent of target": "基准是目标的直接父提交",
	"Target is a direct parent of source": "目标是基准的直接父提交", "Source is an ancestor of target": "基准是目标的祖先",
	"Target is an ancestor of source": "目标是基准的祖先", "Diverged history · common ancestor": "历史已分叉 · 存在共同祖先",
	"No common ancestor in available history": "可用历史中没有共同祖先",
	"Changed directories": "变化目录", "All directories": "全部目录", "Repository root": "仓库根目录", "Open file diff": "打开文件差异",
	"Preview limited to %d files": "预览上限 %d 个文件", "Same path": "相同路径", "Git rename · %d%%": "Git 重命名 · %d%%",
	"Manual observation link": "手动观察关联", "Link selected paths": "关联所选路径", "Remove observation link": "移除观察关联",
	"%d files  ·  A %d  M %d  D %d  R %d  T %d  ◇ %d  ·  +%d / −%d lines": "%d 个文件  ·  A %d  M %d  D %d  R %d  T %d  ◇ %d  ·  +%d / −%d 行",
	"A added · M modified · D deleted · R Git rename · T type changed · ◇ binary": "A 新增 · M 修改 · D 删除 · R Git 重命名 · T 类型变化 · ◇ 二进制",
	"Two commits selected. Use Explorer settings to compare.": "已选中两个提交，可在探索菜单中比较。",
	"Parent-first time axis and topology lanes": "按父先顺序延伸的时间轴和拓扑通道",
	"Topological depth and radial first-parent tracks": "拓扑深度和径向首父轨道",
	"Author regions sized by commit count": "按作者分区，区域大小取决于提交数",
	"Original committer time spacing. Clock order can cross parent edges.": "按原始提交者日期取间距。日期顺序可能与父子关系交错。",
	"Drag to orbit · middle-drag to pan · wheel to zoom": "拖动旋转 · 中键平移 · 滚轮缩放",
	"Right-click to capture · WASD / Q E · Shift faster / Alt slower · Esc releases": "右键捕获鼠标 · WASD / Q E 移动 · Shift 加速 / Alt 减速 · Esc 释放",
	"Topology lanes": "拓扑通道", "Author identities": "作者身份", "Committer periods": "提交者时间区间", "Layout regions": "布局区域",
	"Color": "配色", "Layout default": "布局默认", "Real time spacing (River)": "真实时间间距（时间河流）",
	"HEAD, branch and tag markers identify current reference targets.": "HEAD、分支和标签标记表示当前引用指向。",
	"Layout and color legend": "布局及配色图例", "Layout and color legend…": "布局及配色图例…",
	"Lines show recorded parent links. Dashed lines end at unavailable parents.": "连线表示记录中的父关系。虚线指向不可用的父提交。",
	"Coral ring · HEAD    Green ring · Branch    Gold diamond · Tag": "珊瑚色圆环 · HEAD    绿色圆环 · 分支    金色菱形 · 标签",
	"The seven colors repeat across groups.": "七种颜色在各组之间循环使用。",
	"Largest author regions (%d total)": "提交量最多的作者区域（共 %d 个）",
	"Display and camera settings": "显示与相机设置", "Display and camera settings…": "显示与相机设置…",
	"Node size": "节点大小", "Edge width": "连线粗细", "Label density": "标签密度", "Layout spacing": "布局间距",
	"Animation strength": "动画强度", "Camera sensitivity": "相机灵敏度", "Flight speed": "飞行速度",
	"Motion effects": "动态效果", "Reduced motion": "减弱动态效果",
	"Related commits": "关联提交", "Showing first %d files. Open the diff for more.": "显示前 %d 个文件。打开差异查看更多。",
	"Go to the start": "回到起点", "Previous event": "上一个事件", "Next event": "下一个事件",
	"Play or pause": "播放或暂停", "Play in reverse": "倒放", "Playback options": "播放选项", "Playback speed": "播放速度",
	"Committer date": "提交者日期", "Author date": "作者日期", "References and tags indicate snapshot targets.": "引用和标签表示会话快照中的指向。",
	"%d commits precede a loaded parent by date.": "按日期排序时，%d 个提交比其某个已加载父提交更早出现。",
	"%d unavailable parent IDs.": "%d 个不可用的父提交 ID。", "Future commits": "未来提交", "Hide": "隐藏", "Preview": "预览", "Outline": "轮廓",
	"Skip calendar gaps over 30 days": "跳过超过 30 天的日历空档", "Loop range": "循环播放范围",
	"Set loop start (%s)": "设置循环起点（%s）", "Set loop end (%s)": "设置循环终点（%s）",
	"Jump to commit or UTC date": "跳到提交或 UTC 日期", "Jump to commit or UTC date…": "跳到提交或 UTC 日期…",
	"Commit or UTC date unavailable": "找不到该提交，或 UTC 日期无效",
	"Jump to tag": "跳到标签", "Jump to tag…": "跳到标签…", "No tags in the snapshot": "快照中没有标签",
	"Tag target is outside the loaded history": "标签目标超出已加载历史范围",
	"History slice and activity": "历史切片与活动", "Reachable from": "从引用可达", "Name or email": "姓名或邮箱",
	"From UTC": "起始时间（UTC）", "Through UTC": "结束时间（UTC）", "Commit message": "提交消息", "Text in title or body": "搜索标题或正文",
	"Changed path": "变更路径", "Exact repository-relative file or directory, compared with the first parent.": "输入相对于仓库根目录的文件或目录，按首父比较。",
	"Merges only": "仅合并提交", "Hide other commits": "隐藏其他提交", "Reset filters": "重置筛选",
	"Apply the current conditions to show activity.": "应用条件后显示活动统计。", "Calculating activity…": "正在计算活动…",
	"Enter a valid UTC date or date and time.": "请输入有效的 UTC 日期或日期时间。",
	"Start date must precede the end date.": "开始日期必须早于或等于结束日期。",
	"Enter the exact Base64 bytes of a repository-relative path.": "请输入仓库相对路径原始字节的 Base64 表示。",
	"%d matching commits · %d contributors": "%d 个匹配提交 · %d 位贡献者", "Committer activity": "提交活动",
	"Visible commits %d · Aggregate markers %d": "视口内 %d 个提交 · %d 个聚合标记",
	"Projected commit centers count once. Aggregate markers represent groups.": "投影落在视口内的提交中心只计一次。聚合标记代表一组提交。",
	"Refresh visible counts": "刷新视口统计",
	"Active contributors": "活跃贡献者", "Most changed paths": "变更最频繁的路径",
	"%d candidates have an unavailable first parent.": "%d 个候选提交的首父不可用。",
	"Path counts cover a bounded set of changed paths.": "路径统计覆盖的变更路径数量有上限。"
}

const CODE_WORDS := {
	"Text lines": "文本行数", "Return to Code World": "返回代码世界", "Code World": "代码世界", "Enter Code World": "进入代码世界", "Versions…": "版本…", "Research": "研究记录",
	"Snapshot versions": "历史版本", "Historical snapshot": "历史快照", "Current directory": "当前目录",
	"Comparison base": "比较基准", "Comparison base (optional)": "比较基准（可选）", "Target commit": "目标提交",
	"Swap direction": "交换方向", "Return": "返回", "Saved to research": "已保存研究记录", "No saved files": "暂无文件记录",
	"Choose an ancestry path to start playback.": "选择祖先路径以开始播放。", "Evolution path": "演化路径", "Path…": "路径…",
	"Reverse direction": "反向播放", "Stride": "采样间隔", "Snapshots": "快照", "Limited range": "已达到范围上限",
	"Commit limit": "提交上限", "File preview": "文件预览", "Changed files in subtree": "子树内变化文件",
	"Leave blank for first-parent history. For an explicit route, enter consecutive parent and child revisions, oldest first.": "留空时沿首父路径回溯。指定路径时，每行输入一个版本，从最早的祖先开始，相邻版本必须是父子关系。",
	"Find files in snapshot": "在快照中查找文件", "Path contains": "路径包含", "Extension": "扩展名",
	"Min bytes": "最少字节", "Max bytes": "最多字节", "Enter a nonnegative byte count.": "请输入非负字节数。",
	"Maximum is below minimum.": "最大值小于最小值。", "Research records could not be read.": "无法读取研究记录。",
	"File unavailable at this revision.": "此版本中的文件不可用。", "Entry kind": "条目类型", "Unknown": "未知",
	"Size": "大小", "Path": "路径", "Object ID": "对象 ID", "Root tree": "根树", "files": "个文件", "directories": "个目录"
}

const WORKSPACE_WORDS = preload("res://scripts/workspace_words.gd")

static func t(source: String) -> String:
	if TranslationServer.get_locale().begins_with("zh"):
		return CODE_WORDS.get(source, WORKSPACE_WORDS.ZH.get(source, WORDS.get(source, source)))
	return source

static func font(mono := false) -> Font:
	var result := SystemFont.new()
	result.font_names = PackedStringArray(["Cascadia Mono", "Menlo", "DejaVu Sans Mono"] if mono else
		["Segoe UI", "Inter", "Helvetica Neue", "Noto Sans", "Microsoft YaHei UI"])
	return result

static func box(fill: Color, border := Color.TRANSPARENT, radius := RADIUS, pad := 8) -> StyleBoxFlat:
	var result := StyleBoxFlat.new()
	result.bg_color = fill
	result.border_color = border
	result.set_border_width_all(0 if border.a == 0.0 else 1)
	result.set_corner_radius_all(radius)
	result.content_margin_left = pad
	result.content_margin_right = pad
	result.content_margin_top = 4
	result.content_margin_bottom = 4
	return result

static func make_theme() -> Theme:
	var result := Theme.new()
	result.default_font = font()
	result.default_font_size = 14
	result.set_color("font_color", "Label", TEXT)
	for type in ["Button", "OptionButton", "MenuButton", "LineEdit"]:
		for style in ["normal", "hover", "pressed", "focus", "disabled", "read_only"]:
			var fill := RAISED
			var border := LINE
			if style == "pressed":
				fill = Color("#303b4d")
				border = Color("#47556b")
			elif style == "hover":
				fill = Color("#273143")
				border = Color("#3c4960")
			elif style == "focus":
				fill = Color.TRANSPARENT
				border = BLUE
			elif style == "disabled" or style == "read_only":
				fill = SURFACE
			result.set_stylebox(style, type, box(fill, border, RADIUS, 10))
		result.set_color("font_color", type, TEXT)
		result.set_color("font_hover_color", type, TEXT)
		result.set_color("font_pressed_color", type, TEXT)
		result.set_color("font_disabled_color", type, QUIET)
	result.set_color("font_placeholder_color", "LineEdit", QUIET)
	result.set_color("font_selected_color", "LineEdit", TEXT)
	result.set_color("selection_color", "LineEdit", Color("#32496b"))
	result.set_stylebox("panel", "PanelContainer", box(SURFACE, LINE, 0, 0))
	result.set_stylebox("panel", "PopupMenu", box(RAISED, LINE))
	result.set_stylebox("hover", "PopupMenu", box(Color("#303b4d")))
	result.set_color("font_color", "PopupMenu", TEXT)
	result.set_color("font_hover_color", "PopupMenu", TEXT)
	result.set_constant("v_separation", "PopupMenu", 9)
	result.set_stylebox("panel", "ItemList", box(BG, LINE, RADIUS))
	result.set_stylebox("selected", "ItemList", box(Color("#263951")))
	result.set_stylebox("selected_focus", "ItemList", box(Color("#263951"), BLUE))
	result.set_color("font_color", "ItemList", TEXT)
	result.set_color("font_selected_color", "ItemList", TEXT)
	result.set_constant("v_separation", "ItemList", 10)
	result.set_stylebox("panel", "Tree", box(BG, LINE))
	for style in ["selected", "selected_focus"]:
		result.set_stylebox(style, "Tree", box(Color("#263951"), LINE))
	result.set_color("font_color", "Tree", TEXT)
	result.set_color("font_selected_color", "Tree", TEXT)
	result.set_color("guide_color", "Tree", LINE)
	result.set_constant("v_separation", "Tree", 7)
	result.set_stylebox("normal", "CodeEdit", box(BG, LINE))
	result.set_stylebox("focus", "CodeEdit", box(Color.TRANSPARENT, BLUE))
	result.set_color("font_color", "CodeEdit", TEXT)
	result.set_color("font_readonly_color", "CodeEdit", TEXT)
	result.set_color("line_number_color", "CodeEdit", QUIET)
	result.set_color("current_line_color", "CodeEdit", Color("#212b3b"))
	result.set_font("font", "CodeEdit", font(true))
	result.set_stylebox("normal", "TextEdit", box(BG, LINE))
	result.set_stylebox("read_only", "TextEdit", box(BG, LINE))
	result.set_color("font_readonly_color", "TextEdit", MUTED)
	result.set_stylebox("background", "ProgressBar", box(RAISED))
	result.set_stylebox("fill", "ProgressBar", box(ACCENT))
	result.set_constant("separation", "HSplitContainer", 5)
	result.set_constant("separation", "VSplitContainer", 5)
	return result

static func column(separation := 10) -> VBoxContainer:
	var result := VBoxContainer.new()
	result.add_theme_constant_override("separation", separation)
	return result

static func row(separation := 8) -> HBoxContainer:
	var result := HBoxContainer.new()
	result.add_theme_constant_override("separation", separation)
	return result

static func label(text: String, size := 14, color := TEXT) -> Label:
	var result := Label.new()
	result.text = text
	result.add_theme_font_size_override("font_size", size)
	result.add_theme_color_override("font_color", color)
	return result

static func clip(label_node: Label) -> Label:
	label_node.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label_node.clip_text = true
	return label_node

static func wrap(label_node: Label) -> Label:
	label_node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label_node

static func button(text: String, action: Callable, primary := false) -> Button:
	var result := Button.new()
	result.text = text
	result.custom_minimum_size.y = 32
	if primary:
		result.add_theme_stylebox_override("normal", box(ACCENT))
		result.add_theme_stylebox_override("hover", box(Color("#ffb6a3")))
		result.add_theme_stylebox_override("pressed", box(Color("#db826e")))
		for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			result.add_theme_color_override(key, BG)
	if action.is_valid():
		result.pressed.connect(action)
	return result

static func field(placeholder: String) -> LineEdit:
	var result := LineEdit.new()
	result.placeholder_text = placeholder
	result.custom_minimum_size.y = 33
	return result

static func margin(control: Control, left := 16, top := 12, right := 16, bottom := 12) -> MarginContainer:
	var result := MarginContainer.new()
	for item in [["left", left], ["top", top], ["right", right], ["bottom", bottom]]:
		result.add_theme_constant_override("margin_" + item[0], item[1])
	result.add_child(control)
	return result

static func panel(control: Control, color := SURFACE) -> PanelContainer:
	var result := PanelContainer.new()
	result.add_theme_stylebox_override("panel", box(color, LINE, 0, 0))
	result.add_child(control)
	return result

static func spring() -> Control:
	var result := Control.new()
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return result

static func line() -> ColorRect:
	var result := ColorRect.new()
	result.color = LINE
	result.custom_minimum_size.y = 1
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return result

static func list_box() -> ItemList:
	var result := ItemList.new()
	result.size_flags_vertical = Control.SIZE_EXPAND_FILL
	result.allow_reselect = true
	result.auto_height = false
	return result

static func date(timestamp: int, offset := "+0000") -> String:
	var seconds := (offset.substr(1, 2).to_int() * 60 + offset.substr(3, 2).to_int()) * 60
	if offset.begins_with("-"):
		seconds = -seconds
	if timestamp < -62135596800 or timestamp > 253402214399:
		return "%s %s" % [timestamp, offset]
	return Time.get_datetime_string_from_unix_time(timestamp + seconds, true) + " " + offset

static func clear(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()
