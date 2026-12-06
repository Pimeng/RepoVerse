extends Control

const Scene = preload("res://components/code_world/scene.gd")
const Palette = preload("res://components/code_world/palette.gd")
const UI = preload("res://scripts/ui.gd")
const AnalysisText = preload("res://components/analysis_ui.gd")

signal directory_requested(path: PackedByteArray)
signal page_requested(offset: int)
signal search_requested(query: String)
signal preview_requested(commit: String, path: PackedByteArray)
signal diff_requested(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray)
signal research_requested(commit: String, path: PackedByteArray)
signal lifecycle_requested(commit: String, path: PackedByteArray)
signal selection_changed(item: Dictionary)

var scene: Scene
var data := {}
var selected := {}
var active_key := ""
var old_side := false
var mode := "overlay"
var options := {"changed_only": false, "focus": "all", "query": "", "extension": "", "min_bytes": -1, "max_bytes": -1}
var district_cameras := {}
var entering := false
var approach := AABB()
var up: Button
var previous: Button
var next: Button
var pages: Label
var district: Label
var caption: Label
var detail: Label
var open_button: Button
var diff_button: Button
var pin_button: Button
var inspect_button: Button
var lifecycle_button: Button
var mode_choice: OptionButton
var menu: MenuButton
var filters: HFlowContainer
var path_input: LineEdit
var extension: LineEdit
var min_input: LineEdit
var max_input: LineEdit
var info: AcceptDialog
var legend: AcceptDialog
var empty: Label
var reduced_motion := false
var session_controls: HBoxContainer
var evolution_controls: Control
var top_island: PanelContainer
var filter_island: PanelContainer
var bottom_dock: PanelContainer

static func words(en: String, zh: String) -> String:
	return zh if TranslationServer.get_locale().begins_with("zh") else en

static func contents_label(file_count: int, directory_count: int) -> String:
	var files := words("%d file" if file_count == 1 else "%d files", "%d 个文件") % file_count
	var directories := words("%d directory" if directory_count == 1 else "%d directories", "%d 个目录") % directory_count
	return "%s · %s" % [files, directories]

func _ready() -> void:
	clip_contents = true
	# Full-bleed 3D Code City canvas fills 100% of the window edge-to-edge.
	scene = Scene.new()
	scene.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scene)
	scene.picked.connect(_picked)
	scene.boxed.connect(_boxed)
	scene.hovered.connect(func(item: Dictionary) -> void: _caption(item))
	scene.up_requested.connect(_up)
	scene.transition_finished.connect(func() -> void: _render())
	empty = UI.label("", 15, UI.MUTED)
	empty.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(empty)

	# Floating top navigation glass island.
	var header := HFlowContainer.new()
	header.add_theme_constant_override("h_separation", 8)
	header.add_theme_constant_override("v_separation", 4)
	if session_controls:
		header.add_child(session_controls)
	var bar := UI.row(4)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(bar)
	up = UI.icon_button("up", words("Parent directory", "上一级目录"), _up)
	bar.add_child(up)
	district = UI.clip(UI.label("/", 13, UI.TEXT))
	district.add_theme_font_override("font", UI.font(true))
	district.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	district.custom_minimum_size.x = 32
	bar.add_child(district)
	previous = UI.icon_button("back", UI.t("Previous"), func() -> void: _page(-1))
	next = UI.icon_button("forward", UI.t("Next"), func() -> void: _page(1))
	pages = UI.label("", 11, UI.MUTED)
	bar.add_child(previous)
	bar.add_child(pages)
	bar.add_child(next)
	mode_choice = OptionButton.new()
	mode_choice.add_item(words("Overlay", "变化叠层"))
	mode_choice.add_item(words("Side by side", "并排比较"))
	mode_choice.item_selected.connect(func(i: int) -> void: set_view_mode("side" if i == 1 else "overlay"))
	bar.add_child(mode_choice)
	menu = MenuButton.new()
	menu.text = words("View", "视图")
	menu.about_to_popup.connect(_menu_items)
	menu.get_popup().id_pressed.connect(_menu_action)
	bar.add_child(menu)
	top_island = UI.island(header, 12, 10, 5, 0.88)
	top_island.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_island.offset_left = 14
	top_island.offset_top = 64
	top_island.offset_right = -340
	add_child(top_island)
	_build_filters()

	# Unified floating bottom command & evolution glass dock.
	var dock_body := UI.column(6)
	var selection := UI.column(1)
	selection.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var actions := UI.row(4)
	caption = UI.clip(UI.label("", 13, UI.TEXT))
	caption.add_theme_font_override("font", UI.font(false, true))
	selection.add_child(caption)
	detail = UI.clip(UI.label("", 11, UI.MUTED))
	selection.add_child(detail)
	actions.add_child(selection)
	inspect_button = UI.icon_button("inspect", words("Object metadata", "查看对象元数据"), _inspect)
	open_button = _button(words("Open", "打开"), words("Open directory or preview file", "进入目录或预览文件"), _open)
	diff_button = _button("Diff", UI.t("Open file diff"), _diff)
	pin_button = UI.icon_button("bookmark", words("Add to research records", "添加至研究记录"), _pin)
	lifecycle_button = UI.icon_button("history", AnalysisText.t("File lifecycle"), _lifecycle)
	for button: Button in [inspect_button, open_button, diff_button, lifecycle_button, pin_button]:
		actions.add_child(button)
	dock_body.add_child(actions)
	if evolution_controls:
		dock_body.add_child(UI.line())
		dock_body.add_child(evolution_controls)
	bottom_dock = UI.island(dock_body, 14, 12, 8, 0.88)
	bottom_dock.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom_dock.offset_left = 14
	bottom_dock.offset_right = -340
	bottom_dock.offset_bottom = -52
	bottom_dock.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(bottom_dock)

	info = AcceptDialog.new()
	info.title = words("Git object", "Git 对象")
	add_child(info)
	_build_legend()
	_update_ui()

func set_floating_insets(right_margin: float) -> void:
	var right_edge := -right_margin
	if is_instance_valid(top_island):
		top_island.offset_right = right_edge
	if is_instance_valid(filter_island):
		filter_island.offset_right = right_edge
	if is_instance_valid(bottom_dock):
		bottom_dock.offset_right = right_edge

func _button(title: String, hint: String, action: Callable) -> Button:
	var button := UI.button(title, action)
	button.tooltip_text = hint
	return button

func _build_filters() -> void:
	filters = HFlowContainer.new()
	filters.add_theme_constant_override("h_separation", 6)
	filter_island = UI.island(filters, 12, 10, 6, 0.90)
	filter_island.set_anchors_preset(Control.PRESET_TOP_WIDE)
	filter_island.offset_left = 14
	filter_island.offset_top = 112
	filter_island.offset_right = -340
	filter_island.hide()
	add_child(filter_island)
	path_input = _field(words("Path contains", "路径包含"), 115)
	extension = _field(words("Extension", "扩展名"), 68)
	min_input = _field(words("Min bytes", "最小字节"), 70)
	max_input = _field(words("Max bytes", "最大字节"), 70)
	filters.add_child(_button(words("Filter page", "筛选本页"), words("Filter displayed directory page", "筛选当前目录页"), _filter))
	filters.add_child(_button(words("Find in tree", "搜索整树"), words("Search the entire revision", "在整个版本中搜索"), func() -> void: search_requested.emit(path_input.text)))

func _field(hint: String, width: int) -> LineEdit:
	var field := UI.field(hint)
	field.custom_minimum_size.x = width
	field.tooltip_text = hint
	field.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	field.text_submitted.connect(func(_value: String) -> void: _filter())
	filters.add_child(field)
	return field

func _filter() -> void:
	var a := min_input.text.strip_edges()
	var b := max_input.text.strip_edges()
	if (not a.is_empty() and (not a.is_valid_int() or a.to_int() < 0)) or (not b.is_empty() and (not b.is_valid_int() or b.to_int() < 0)) or (not a.is_empty() and not b.is_empty() and a.to_int() > b.to_int()):
		detail.text = words("Enter a nonnegative byte range, with minimum ≤ maximum.", "请输入非负字节数，最小值须小于或等于最大值。")
		detail.show()
		return
	options.query = path_input.text.strip_edges()
	options.extension = extension.text.strip_edges().trim_prefix(".").to_lower()
	options.min_bytes = -1 if a.is_empty() else a.to_int()
	options.max_bytes = -1 if b.is_empty() else b.to_int()
	_render()

func _menu_items() -> void:
	var popup := menu.get_popup()
	popup.clear()
	popup.add_item(words("Focus selection", "聚焦所选对象"), 0)
	popup.add_item(UI.t("Fit view"), 1)
	for item: Array in [[2, words("Box select", "框选工具"), scene.tool == "box"],
		[3, UI.t("Free flight"), scene.camera.flight_mode], [4, words("Page filters", "本页筛选"), filter_island.visible],
		[5, words("Show changes only", "只显示变化"), options.changed_only]]:
		popup.add_check_item(item[1], item[0])
		popup.set_item_checked(popup.item_count - 1, item[2])
	popup.set_item_disabled(popup.get_item_index(5), not data.get("comparison", false))
	popup.add_separator()
	for item: Array in [[6, words("Show all", "显示全部"), "all"], [7, words("Isolate selection", "隔离所选"), "isolate"],
		[8, words("Dim others", "淡化其他对象"), "dim"]]:
		popup.add_radio_check_item(item[1], item[0])
		popup.set_item_checked(popup.item_count - 1, item[2] == options.focus)
		popup.set_item_disabled(popup.item_count - 1, item[0] != 6 and selected.is_empty())
	popup.add_separator()
	popup.add_item(words("Legend and controls…", "图例与操作…"), 9)

func _menu_action(id: int) -> void:
	match id:
		0: scene.focus(_active())
		1: scene.fit()
		2: scene.tool = "select" if scene.tool == "box" else "box"
		3: scene.camera.set_flight(not scene.camera.flight_mode)
		4: filter_island.visible = not filter_island.visible
		5: options.changed_only = not options.changed_only
		6: options.focus = "all"
		7: options.focus = "isolate"
		8: options.focus = "dim"
		9: legend.popup_centered()
	if id >= 5 and id <= 8:
		_render()

func _build_legend() -> void:
	legend = AcceptDialog.new()
	legend.title = words("Code City · legend & controls", "代码城市 · 图例与操作")
	add_child(legend)
	var column := UI.column(4)
	legend.add_child(column)
	column.add_child(UI.label(words("Height · logarithmic blob size in bytes", "高度 · Blob 字节数的对数")))
	column.add_child(UI.label(words("Footprint · 4 shares per directory, 1 per file", "占地 · 每个目录占四份，每个文件占一份")))
	column.add_child(UI.label(words("Unknown size · fixed marker, shown as ‘?’", "未知大小 · 固定高度，以 ? 标记")))
	for line: Array in [[Palette.DIRECTORY, words("Directory", "目录")], [Palette.SOURCE, words("Source extension", "源码扩展名")],
		[Palette.DOCUMENT, words("Document extension", "文档扩展名")], [Palette.CONFIG, words("Configuration extension", "配置扩展名")],
		[Palette.MEDIA, words("Media extension", "媒体扩展名")], [Palette.OTHER, words("Other file", "其他文件")],
		[Palette.LINK, words("Symbolic link", "符号链接")], [Palette.EXTERNAL, words("Submodule", "子模块")]]:
		column.add_child(UI.label("■  " + String(line[1]), 13, line[0]))
	column.add_child(UI.line())
	for status: String in Palette.STATUS:
		column.add_child(UI.label("■  " + _status_label(status), 13, Palette.STATUS[status]))
	column.add_child(UI.label(words("White · selected     Dim · unchanged in comparison", "浅白 · 已选对象     暗色 · 比较中未变化的对象"), 13))
	column.add_child(UI.label(words("Double-click to open · Ctrl+click to toggle · Shift+drag to box", "双击打开 · Ctrl 单击增减选区 · Shift 拖动框选"), 12))
	column.add_child(UI.label(words("Drag to orbit · middle-drag to pan · wheel to zoom", "拖动旋转 · 中键平移 · 滚轮缩放"), 12))

func set_data(payload: Dictionary) -> void:
	var prior := data
	var same_dir: bool = not prior.is_empty() and prior.get("directory") == payload.get("directory")
	var same_page: bool = same_dir and prior.get("offset", 0) == payload.get("offset", 0)
	var animate: bool = not reduced_motion and same_page and not payload.get("comparison", false) and not prior.get("comparison", false) and payload.get("from", "") == prior.get("commit", "") and payload.get("commit", "") != prior.get("commit", "")
	data = payload
	if not same_page:
		selected.clear()
		active_key = ""
		old_side = false
		options.focus = "all"
	if not data.get("comparison", false):
		options.changed_only = false
	var before: bool = scene.pair
	scene.set_pair(data.get("comparison", false) and mode == "side")
	_render(animate)
	var district_key := Palette.key(data.get("directory", PackedByteArray()))
	if not same_dir and district_cameras.has(district_key):
		scene.camera.restore_state(district_cameras[district_key])
	elif not same_dir or before != scene.pair:
		if entering and not reduced_motion:
			# Map the parent's camera pivot and distance into the child's local
			# coordinate system, with a bounded approach for very small parcels.
			var anchor := Vector3(approach.get_center().x, 0.0, approach.get_center().z)
			var ratio := 96.0 / maxf(0.01, maxf(approach.size.x, approach.size.z))
			var before_range := scene.camera.distance
			var before_pivot := scene.camera.pivot
			scene.fit(false)
			var distance := scene.camera.distance
			var pivot := scene.camera.pivot
			scene.camera.focus(((before_pivot - anchor) * ratio).limit_length(65.0), clampf(before_range * ratio, distance, distance * 2.7), false)
			scene.camera.focus(pivot, distance)
		else:
			scene.fit(false)
	entering = false

func _render(animate := false) -> void:
	scene.display(data, options, selected, animate)
	# A revision change can delete the sole selected path.
	var available := {}
	for entry: Dictionary in data.get("entries", []):
		if animate or data.get("comparison", false) or not String(entry.get("id", "")).is_empty():
			available[Palette.key(entry.path)] = true
	for key: String in selected.keys():
		if not available.has(key):
			selected.erase(key)
	if selected.is_empty() and options.focus != "all":
		options.focus = "all"
		scene.display(data, options, selected, false)
	_update_ui()

func set_analysis(overlay: Dictionary) -> void:
	if scene.analysis == overlay:
		return
	if not scene.recolor(data, overlay) and not data.is_empty():
		_render()

func set_view_mode(value: String) -> void:
	mode = "side" if value == "side" else "overlay"
	mode_choice.select(1 if mode == "side" else 0)
	var before := scene.pair
	scene.set_pair(data.get("comparison", false) and mode == "side")
	_render()
	if before != scene.pair:
		scene.fit()

func set_appearance(settings: Dictionary) -> void:
	reduced_motion = settings.get("reduced_motion", false)
	scene.camera.motion_strength = 0.0 if reduced_motion else float(settings.get("animation", 0.8))
	scene.camera.inertia = settings.get("inertia", 0.65)
	scene.camera.sensitivity = settings.get("sensitivity", 1.0)
	scene.camera.zoom_speed = settings.get("zoom_speed", 1.0)
	scene.camera.speed_scale = settings.get("flight_speed", 1.0)
	scene.label_budget = clampi(int(settings.get("label_density", 10)), 0, 24)
	scene.queue_redraw()

func clear() -> void:
	data = {}
	selected = {}
	active_key = ""
	old_side = false
	district_cameras.clear()
	entering = false
	options = {"changed_only": false, "focus": "all", "query": "", "extension": "", "min_bytes": -1, "max_bytes": -1}
	for field: LineEdit in [path_input, extension, min_input, max_input]:
		field.clear()
	info.hide()
	legend.hide()
	filter_island.hide()
	scene.analysis = {}
	scene.clear()
	_update_ui()

func _picked(item: Dictionary, additive: bool, activate: bool) -> void:
	if not additive:
		selected.clear()
	if not item.is_empty():
		active_key = item.identity
		old_side = item.old
		if additive and selected.has(active_key):
			selected.erase(active_key)
		else:
			selected[active_key] = true
	if not selected.has(active_key):
		active_key = "" if selected.is_empty() else selected.keys().back()
	if activate and not item.is_empty():
		_activate(item)
	else:
		_render()

func _boxed(keys: Dictionary, additive: bool) -> void:
	if not additive:
		selected.clear()
	selected.merge(keys)
	if not selected.has(active_key):
		active_key = "" if selected.is_empty() else selected.keys()[0]
	_render()

func locate_path(path: PackedByteArray) -> bool:
	var key := Palette.key(path)
	for entry: Dictionary in data.get("entries", []):
		if entry.path == path or entry.get("old_path", PackedByteArray()) == path:
			key = Palette.key(entry.path)
			# A search result can be outside the current page filters or isolation.
			selected = {key: true}
			active_key = key
			old_side = String(entry.get("id", "")).is_empty() or entry.path != path
			options.focus = "all"
			options.changed_only = false
			for field: LineEdit in [path_input, extension, min_input, max_input]:
				field.clear()
			_filter()
			var item := _active()
			scene.focus(item)
			return not item.is_empty()
	return false

func _active() -> Dictionary:
	var fallback := {}
	for item: Dictionary in scene.blocks.items.values():
		if item.identity == active_key and selected.has(active_key):
			if item.old == old_side:
				return item
			fallback = item
	return fallback

func _open() -> void:
	_activate(_active())

func _activate(item: Dictionary) -> void:
	if item.is_empty():
		return
	if Palette.is_dir(item.kind):
		_remember_district()
		entering = true
		approach = item.current
		scene.focus(item)
		directory_requested.emit(item.path)
	elif item.kind != "submodule":
		preview_requested.emit(data.from if item.old else data.commit, item.path)

func _up() -> void:
	if not data.is_empty() and not data.directory.is_empty():
		_remember_district()
		directory_requested.emit(Palette.parent(data.directory))

func _remember_district() -> void:
	var key := Palette.key(data.directory)
	district_cameras.erase(key)
	if district_cameras.size() >= 128:
		district_cameras.erase(district_cameras.keys()[0])
	district_cameras[key] = scene.camera.capture_state()

func _page(direction: int) -> void:
	if not data.is_empty():
		var step: int = data.get("page_size", 1024)
		page_requested.emit(maxi(0, int(data.offset) + direction * step))

func _diff() -> void:
	var item := _active()
	if item.is_empty() or diff_button.disabled:
		return
	var entry: Dictionary = item.entry
	var baseline: String = data.get("from", "")
	if baseline.is_empty():
		baseline = data.get("parent", "")
	var before: PackedByteArray = entry.get("old_path", PackedByteArray())
	if before.is_empty() and entry.get("status", "") != "added":
		before = entry.path
	var after: PackedByteArray = entry.get("new_path", PackedByteArray() if String(entry.get("id", "")).is_empty() else entry.path)
	diff_requested.emit(baseline, data.commit, before, after)

func _pin() -> void:
	var item := _active()
	if not item.is_empty():
		research_requested.emit(data.from if item.old else data.commit, item.path)

func _lifecycle() -> void:
	var item := _active()
	if not item.is_empty() and not lifecycle_button.disabled:
		lifecycle_requested.emit(data.get("from" if item.old else "commit", ""), item.path)

func _inspect() -> void:
	var item := _active()
	if item.is_empty():
		return
	var e: Dictionary = item.entry
	var id: String = e.get("old_id" if item.old else "id", "")
	var bytes: int = e.get("old_size" if item.old else "size", -1)
	info.dialog_text = "%s\n%s · %s\n\n%s\n%s\n\n%s\n%s\n\n%s\n%s" % [
		Palette.display_path(item.path), item.kind, _bytes(bytes), words("Object ID", "对象 ID"), id,
		words("Commit", "提交"), data.from if item.old else data.commit,
		words("Raw path · Base64", "原始路径 · Base64"), Palette.key(item.path)]
	info.popup_centered()

func _update_ui() -> void:
	var initial := data.is_empty()
	var path: PackedByteArray = data.get("directory", PackedByteArray())
	district.text = "/" + str(data.directory_label) if data.has("directory_label") else Palette.display_path(path)
	district.tooltip_text = district.text
	up.disabled = path.is_empty()
	var offset: int = data.get("offset", 0)
	var count: int = data.get("entries", []).size()
	var total: int = data.get("total", 0)
	pages.text = "%d–%d / %d" % [offset + 1, offset + count, total] if total > count else ""
	pages.visible = total > count
	previous.visible = total > count
	next.visible = total > count
	previous.disabled = offset <= 0
	next.disabled = offset + count >= total
	mode_choice.visible = data.get("comparison", false)
	empty.visible = initial or scene.blocks.items.is_empty()
	empty.text = words("Choose a commit to enter Code World.", "选择一个提交进入代码世界。") if initial else words("No entries on this page match the view.", "当前目录页没有符合显示条件的对象。")
	var active := _active()
	inspect_button.disabled = active.is_empty()
	pin_button.disabled = active.is_empty()
	lifecycle_button.disabled = active.is_empty() or Palette.is_dir(active.get("kind", "")) or active.get("kind", "") == "submodule"
	open_button.disabled = active.is_empty() or active.get("kind", "") == "submodule"
	diff_button.disabled = active.is_empty() or Palette.is_dir(active.get("kind", "")) or (data.get("comparison", false) and active.get("status", "") == "unchanged")
	_caption({})
	selection_changed.emit(active)

func _caption(hover: Dictionary) -> void:
	if not is_instance_valid(detail):
		return
	var item := _active() if hover.is_empty() or not selected.is_empty() else hover
	if item.is_empty():
		caption.tooltip_text = ""
		var contents := contents_label(data.get("file_count", 0), data.get("directory_count", 0))
		if scene.pair:
			contents += "    " + words("Left", "左") + " " + String(data.get("from", "")).left(8) + "    " + words("Right", "右") + " " + String(data.get("commit", "")).left(8)
		caption.text = words("%d selected", "已选 %d 个对象") % selected.size() if not selected.is_empty() else contents
		detail.text = contents if not selected.is_empty() else ""
		detail.visible = not detail.text.is_empty()
		return
	var bytes: int = item.entry.get("old_size" if item.old else "size", -1)
	caption.text = item.label
	if selected.size() > 1:
		caption.text += "   ·   " + (words("%d selected", "已选 %d 个对象") % selected.size())
	caption.tooltip_text = Palette.display_path(item.path)
	var info_parts := PackedStringArray([String(item.kind), _bytes(bytes)])
	if data.get("comparison", false):
		info_parts.append(_status_label(item.status))
	if item.status == "renamed":
		info_parts.append("%s → %s" % [Palette.display_path(item.entry.old_path), Palette.display_path(item.entry.new_path)])
	if Palette.is_dir(item.kind) and int(item.entry.get("changes", 0)) > 0:
		info_parts.append(words("%d changed files", "%d 个变化文件") % int(item.entry.changes))
	info_parts.append(String(item.entry.get("old_id" if item.old else "id", "")).left(12))
	detail.text = "  ·  ".join(info_parts)
	detail.show()

static func _bytes(value: int) -> String:
	return "? " + words("bytes", "字节") if value < 0 else "%d B" % value

static func _status_label(value: String) -> String:
	match value:
		"added": return words("Added", "新增")
		"deleted": return words("Deleted", "删除")
		"modified": return words("Modified", "修改")
		"renamed": return words("Git rename", "Git 重命名")
		"type_changed": return words("Type changed", "类型变化")
	return words("Unchanged", "未变化")

func capture_state() -> Dictionary:
	return {"camera": scene.camera.capture_state(), "selected": selected.duplicate(), "active": active_key,
		"old_side": old_side, "mode": mode, "directory": data.get("directory", PackedByteArray()),
		"offset": data.get("offset", 0), "commit": data.get("commit", ""), "from": data.get("from", "")}

func restore_state(state: Dictionary) -> void:
	if state.is_empty():
		return
	selected = state.get("selected", {}).duplicate()
	active_key = state.get("active", "")
	old_side = state.get("old_side", false)
	set_view_mode(state.get("mode", "overlay"))
	scene.camera.restore_state(state.get("camera", {}))

func screen_position(path: PackedByteArray, old := false) -> Vector2:
	for item: Dictionary in scene.blocks.items.values():
		if item.path == path and (not scene.pair or item.old == old):
			var box: AABB = item.current
			return scene.camera.unproject_position(box.get_center() + Vector3.UP * box.size.y * 0.5)
	return Vector2.INF

func stats() -> Dictionary:
	var report := scene.stats()
	report.page_entries = data.get("entries", []).size()
	report.total_entries = data.get("total", 0)
	report.off_page = maxi(0, report.total_entries - report.page_entries)
	return report
