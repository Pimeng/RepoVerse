extends RefCounted

const UI = preload("res://scripts/ui.gd")
const Player = preload("res://components/spatial/player.gd")
const ZH := {
	"File lifecycle": "文件生命周期", "Repository analytics": "仓库分析", "Analysis": "分析",
	"Contributor activity": "贡献者活动", "Coverage": "覆盖范围", "Event": "事件", "Any event": "全部事件",
	"Created": "创建", "Modified": "修改", "Renamed": "重命名", "Deleted": "删除",
	"Recreated": "重新创建", "Type changed": "类型变化", "Possible copy": "可能的复制", "Identity uncertain": "身份不确定",
	"All available history": "全部可用历史", "Last 30 days": "最近 30 天", "Last 90 days": "最近 90 天",
	"Last year": "最近一年", "Custom UTC range": "自定义 UTC 范围", "UTC range": "UTC 范围",
	"First-parent route · Committer time (UTC) · Merges compared to first parent":
		"首父路径 · 提交者时间（UTC） · 合并提交与首父比较",
	"Git rename matches · Identity is uncertain beyond an unmatched boundary":
		"Git 重命名匹配 · 未匹配的边界之外无法确认身份",
	"Historical activity by raw path · Renames counted at the destination":
		"按原始路径统计 · 重命名计入目标路径",
	"Git limited rename matching in some commits.": "Git 对部分提交的重命名匹配设有限制。",
	"Added · Origin uncertain": "新增 · 来源不确定",
	"Complete to root": "完整追溯到根提交", "Shallow history boundary": "浅克隆历史边界",
	"Root reached · Rename matching limited": "已到达根提交 · 重命名匹配受限",
	"Missing history object": "历史对象缺失", "Commit limit reached": "已达到提交上限",
	"Change limit reached": "已达到变更上限", "Event limit reached": "已达到事件上限",
	"Coverage unavailable": "覆盖范围不可用", "%d commits scanned · %d changes read": "已扫描 %d 个提交 · 已读取 %d 条变更",
	"Unknown": "未知", "Pending": "待计算", "Measured zero": "测得零值",
	"File versions": "文件版本", "Source preview": "源码预览", "Read source": "查看源码", "Absent": "不存在",
	"Event diff": "事件差异", "Compare previous version": "比较前一版本", "Mark as comparison base": "设为比较基准",
	"Compare with marked version": "与标记版本比较", "Comparison base %s": "比较基准 %s",
	"Locate commit": "定位提交", "Locate in Code World": "在代码世界中定位",
	"No matching events": "没有符合条件的事件", "No readable version on this event": "此事件无可读取的文件版本",
	"Event %d of %d · %s": "第 %d / %d 个事件 · %s", "Episode %d": "第 %d 段连续历史",
	"Git similarity %d%%": "Git 相似度 %d%%",
	"First event": "最早事件", "Last event": "最新事件", "Previous event": "上一个事件", "Next event": "下一个事件",
	"Loading file history…": "正在读取文件历史…", "Analyzing history…": "正在分析历史…",
	"Apply range": "应用范围", "Use both UTC endpoints in ascending order.": "请输入先后顺序正确的两个 UTC 时间端点。",
	"File type": "文件类型", "Changes": "修改次数", "Last change": "最近修改", "Lines added": "累计新增行",
	"Lines deleted": "累计删除行", "Unique authors": "不同作者数", "Snapshot bytes": "快照字节数",
	"Known creation time": "已知创建时间", "File count": "文件数量", "Changes per file": "每文件修改次数",
	"Selected identities": "所选身份", "Linear": "线性", "Logarithmic": "对数",
	"Visible directory page · Rank by metric": "当前目录页 · 按指标排序",
	"Raw Git identities · Select one or more rows to highlight their paths":
		"Git 原始身份 · 选择一行或多行以高亮其路径",
	"Author and Committer are separate Git fields.": "作者和提交者是不同的 Git 字段。",
	"Open example commit": "打开示例提交", "Show files": "查看文件", "Open selected path": "打开所选路径",
	"No matching entries on this page": "当前页无符合条件的条目", "No contributing authors in range": "范围内无参与的作者",
	"Metric minimum": "指标下限", "All values": "所有数值",
	"Partial counts describe the history scanned so far.": "部分统计仅描述已扫描的历史。",
	"Color uses page minimum and maximum with no outlier clipping.": "颜色对应当前页最小值与最大值，不截断极端值。",
	"%d commits · %d files · +%s −%s": "%d 个提交 · %d 个文件 · +%s −%s",
	"Select an author to inspect its commits and affected paths.": "选择作者以查看其提交与受影响的路径。",
	"Example paths": "示例路径", "Example commits": "示例提交", "No contributors in range": "范围内无参与者",
	"Lower": "较低", "Higher": "较高", "Cache size": "缓存占用", "Oldest covered commit": "最早覆盖的提交",
	"Identity list capped · %d / %d": "身份列表有上限 · %d / %d",
	"Snapshot %s · %s": "快照 %s · %s",
}

static func t(source: String) -> String:
	if TranslationServer.get_locale().begins_with("zh"):
		return ZH.get(source, UI.t(source))
	return source

static func range_choices() -> OptionButton:
	var options := OptionButton.new()
	for label: String in ["All available history", "Last 30 days", "Last 90 days", "Last year", "Custom UTC range"]:
		options.add_item(t(label))
		options.set_item_metadata(options.item_count - 1, [0, 30, 90, 365, -1][options.item_count - 1])
	options.fit_to_longest_item = false
	options.custom_minimum_size.x = 126
	return options

static func parse_range(start: LineEdit, end: LineEdit) -> Array[int]:
	var first: Variant = Player.parse_date(start.text.strip_edges())
	var last: Variant = Player.parse_date(end.text.strip_edges())
	if first == null or last == null:
		return []
	last += 86399 if end.text.strip_edges().length() == 10 else 0
	if first > last:
		return []
	return [int(first), int(last)]

static func date(value: Variant) -> String:
	return t("Unknown") if value == null else UI.date(int(value))

static func bytes(value: Variant) -> String:
	return t("Unknown") if value == null or int(value) < 0 else String.humanize_size(int(value))

static func count(value: Variant) -> String:
	return t("Unknown") if value == null or int(value) < 0 else str(value)

static func coverage(data: Dictionary) -> String:
	var names := {"root": "Complete to root", "shallow": "Shallow history boundary",
		"missing": "Missing history object", "commit_limit": "Commit limit reached",
		"change_limit": "Change limit reached", "event_limit": "Event limit reached"}
	if data.get("renames_limited", false):
		names["root"] = "Root reached · Rename matching limited"
	var boundary := t(names.get(data.get("boundary", ""), "Coverage unavailable"))
	var summary := t("%d commits scanned · %d changes read") % [data.get("scanned", 0), data.get("scanned_changes", 0)]
	return boundary + " · " + summary

static func coverage_details(data: Dictionary) -> String:
	var lines := [coverage(data)]
	var oldest: String = data.get("oldest", "")
	if not oldest.is_empty():
		lines.append(t("Oldest covered commit") + " " + oldest)
	lines.append(t("Cache size") + " " + bytes(data.get("cache_bytes")))
	if data.get("renames_limited", false):
		lines.append(t("Git limited rename matching in some commits."))
	return "\n".join(lines)
