extends PanelContainer

const UI = preload("res://scripts/ui.gd")
const ChangeMap = preload("res://components/spatial/change_map.gd")
const CHANGE_COLORS := {"A": UI.GREEN, "M": UI.TEXT, "D": UI.RED, "R": UI.ACCENT, "T": UI.BLUE}
const CHANGE_NAMES := {"A": "Added", "M": "Modified", "D": "Deleted", "R": "Renamed", "T": "Type changed"}

signal controls_requested(from: String, to: String)
signal locate_requested(id: String)
signal compare_requested(from: String, to: String, index: int)
signal diff_path_requested(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray)
signal browse_requested(id: String, path: PackedByteArray)
signal page_requested(from: String, to: String, directory: PackedByteArray, offset: int)
signal query_canceled
signal change_pinned(commit_id: String, from: String, path: PackedByteArray)
signal changes_extracted(commit_id: String, from: String)

var expanded := false
var selected := ""
var commit := {}
var base := ""
var subject: Label
var sections: OptionButton
var details: VBoxContainer
var related: ItemList
var changes_area: VBoxContainer
var parents: OptionButton
var full_base: LineEdit
var file_tree: Tree
var change_map: ChangeMap
var map_directory: TreeItem
var anchor := Vector2.ZERO
var empty_hint: Label
var stats: Label
var preview: Button
var open_diff: Button
var stop: Button
var menu: PopupMenu
var change_index := -1
var file_path := PackedByteArray()
var revision := ""
var chosen_change := {}
var choosing_base := false
var loaded := {}
var pending := {}
var isolated: TreeItem
var saved := {}
var focused_path := PackedByteArray()
var keep_open_offscreen := false

func _ready() -> void:
	add_theme_stylebox_override("panel", UI.box(Color(UI.FLOAT, 0.97), UI.LINE_STRONG, UI.CARD_RADIUS, 10))
	custom_minimum_size = Vector2(276, 0)
	var body := UI.column(5)
	add_child(body)
	var heading := UI.row()
	subject = UI.clip(UI.label("", 14))
	subject.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(subject)
	var close := UI.icon_button("close", UI.t("Close spatial inspection"), toggle)
	heading.add_child(close)
	body.add_child(heading)
	sections = OptionButton.new()
	for label: String in ["Changes", "Metadata", "Related commits", "Change map"]:
		sections.add_item(UI.t(label))
	sections.item_selected.connect(_show_section)
	body.add_child(sections)

	details = UI.column(8)
	body.add_child(details)
	related = UI.list_box()
	related.size_flags_vertical = Control.SIZE_EXPAND_FILL
	related.item_activated.connect(func(index: int) -> void:
		locate_requested.emit(related.get_item_metadata(index)))
	body.add_child(related)

	changes_area = UI.column(4)
	body.add_child(changes_area)
	changes_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var selectors := UI.row(5)
	parents = OptionButton.new()
	parents.fit_to_longest_item = false
	parents.custom_minimum_size.x = 112
	parents.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parents.item_selected.connect(_choose_parent)
	selectors.add_child(parents)
	stop = UI.button(UI.t("Cancel"), _cancel)
	selectors.add_child(stop)
	changes_area.add_child(selectors)
	full_base = UI.field("")
	full_base.editable = false
	full_base.add_theme_font_override("font", UI.font(true))
	full_base.add_theme_font_size_override("font_size", 11)
	changes_area.add_child(full_base)
	stats = UI.clip(UI.label("", 11, UI.MUTED))
	changes_area.add_child(stats)
	var legend := UI.clip(UI.label("A / M / D / R / T / ◇", 11, UI.MUTED))
	legend.tooltip_text = "  ·  ".join(PackedStringArray([
		"A " + UI.t("Added"), "M " + UI.t("Modified"), "D " + UI.t("Deleted"),
		"R " + UI.t("Renamed"), "T " + UI.t("Type changed"), "◇ " + UI.t("Binary file")]))
	var legend_row := UI.row(5)
	legend_row.add_child(legend)
	legend_row.add_child(UI.spring())
	var spacing := HSlider.new()
	spacing.min_value = 0.0
	spacing.max_value = 12.0
	spacing.step = 1.0
	spacing.value = 3.0
	spacing.custom_minimum_size.x = 64
	spacing.tooltip_text = UI.t("Expand the change hierarchy")
	spacing.value_changed.connect(func(value: float) -> void:
		file_tree.add_theme_constant_override("v_separation", int(value))
		change_map.change_spacing(value))
	legend_row.add_child(spacing)
	changes_area.add_child(legend_row)
	file_tree = Tree.new()
	file_tree.hide_root = true
	file_tree.custom_minimum_size.y = 112
	file_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	file_tree.item_selected.connect(_choose_file)
	file_tree.item_activated.connect(_activate_item)
	file_tree.item_collapsed.connect(_expand_directory)
	file_tree.gui_input.connect(_file_input)
	changes_area.add_child(file_tree)
	change_map = ChangeMap.new()
	change_map.picked.connect(_pick_map_item)
	change_map.up_requested.connect(func() -> void:
		if is_instance_valid(map_directory):
			map_directory = map_directory.get_parent()
			_clear_file()
			_update_map())
	changes_area.add_child(change_map)
	empty_hint = UI.wrap(UI.label("", 12, UI.MUTED))
	changes_area.add_child(empty_hint)
	var actions := UI.row(5)
	preview = UI.button(UI.t("Browse files"), _browse)
	actions.add_child(preview)
	open_diff = UI.button(UI.t("Open diff"), _open_patch)
	actions.add_child(open_diff)
	var tools := MenuButton.new()
	tools.text = "⋯"
	tools.tooltip_text = UI.t("Change actions")
	menu = tools.get_popup()
	tools.about_to_popup.connect(_build_menu)
	menu.id_pressed.connect(_menu_action)
	actions.add_child(tools)
	changes_area.add_child(actions)
	reset()

func reset() -> void:
	expanded = false
	hide()
	set_selection("")

func toggle() -> void:
	if selected.is_empty():
		return
	expanded = not expanded
	visible = expanded
	if expanded:
		_rebuild()
		_load_root()
	else:
		_cancel(false)
		keep_open_offscreen = false

func set_selection(id: String) -> void:
	if id == selected and not id.is_empty():
		return
	_cancel(false)
	selected = id
	commit = {}
	base = ""
	saved.clear()
	focused_path = PackedByteArray()
	keep_open_offscreen = false
	choosing_base = false
	_clear_tree()
	if expanded:
		_rebuild()

func use_commit(data: Dictionary) -> void:
	if data.id != selected:
		return
	commit = data
	var ids: PackedStringArray = data.parents
	choosing_base = ids.size() > 1
	base = ids[0] if ids.size() == 1 else ""
	if not saved.is_empty():
		_restore_saved()
	elif expanded:
		_rebuild()
		_load_root()

func restore_comparison(from: String, path := PackedByteArray()) -> void:
	if selected.is_empty():
		return
	saved = {"from": from, "path": path}
	expanded = true
	keep_open_offscreen = true
	sections.select(0)
	if commit.is_empty():
		show()
		_rebuild()
	else:
		_restore_saved()

func _restore_saved() -> void:
	_cancel(false)
	var ids: PackedStringArray = commit.parents
	if saved.from in ids or ids.is_empty() and saved.from.is_empty():
		base = saved.from
		choosing_base = false
		focused_path = saved.path
	else:
		base = ids[0] if ids.size() == 1 else ""
		choosing_base = ids.size() > 1
		focused_path = PackedByteArray()
	saved.clear()
	_clear_tree()
	show()
	_rebuild()

func use_page(data: Dictionary) -> void:
	if pending.is_empty() or data.to != selected or data.from != base or data.directory != pending.path or data.offset != pending.offset:
		return
	var parent: TreeItem = pending.parent
	pending.clear()
	stop.hide()
	if not is_instance_valid(parent):
		return
	var focus: bool = data.offset < 0
	var key := "" if focus or data.directory.is_empty() else Marshalls.raw_to_base64(data.directory)
	loaded[key] = true
	_remove_page_prompt(parent)
	for record: Dictionary in data.entries:
		var item := file_tree.create_item(parent)
		if record.get("directory", false):
			item.set_text(0, record.name + "/")
			item.set_tooltip_text(0, UI.t("%d changed files") % record.files)
			item.set_custom_color(0, UI.BLUE)
			item.set_metadata(0, {"directory": true, "path": record.path})
			_add_page_prompt(item, record.path, 0)
			item.collapsed = true
		else:
			_make_change(item, record)
			if focus:
				item.select(0)
				_choose_file()
	var next: int = data.offset + data.entries.size()
	if focus:
		_add_full_tree_prompt()
	elif next < int(data.child_count):
		_add_page_prompt(parent, data.directory, next)
	stats.text = UI.t("%d files  +%d  −%d  ◇ %d") % [data.count, data.added, data.deleted, data.binary]
	stats.tooltip_text = stats.text
	_show_hint(UI.t("No changes") if data.count == 0 or (focus and data.entries.is_empty()) else "")
	if data.retained < data.count:
		_show_hint(UI.t("Showing %d of %d changed files within the inspection limit.") % [data.retained, data.count])
	if is_instance_valid(isolated):
		_show_branch(isolated)
	else:
		_update_map()

func show_error(message: String) -> void:
	if pending.is_empty():
		return
	var focus: bool = pending.offset < 0
	pending.clear()
	stop.hide()
	if focus:
		_add_full_tree_prompt()
	_show_hint(message)
	_update_map()

func place(point: Vector2, area: Vector2) -> void:
	var offscreen := not Rect2(Vector2.ZERO, area).has_point(point)
	if not expanded or selected.is_empty() or offscreen and not keep_open_offscreen:
		hide()
		return
	show()
	var width := minf(326.0, area.x - 20.0)
	var height := minf(380.0, area.y - 18.0)
	var left := point.x + 22.0 if point.x + width + 26 < area.x else point.x - width - 22.0
	position = Vector2(clampf(left, 8.0, maxf(8.0, area.x - width - 8.0)),
		clampf(point.y - height * 0.35, 8.0, maxf(8.0, area.y - height - 8.0)))
	if offscreen:
		position = Vector2(maxf(8.0, area.x - width - 8.0), 8.0)
	size = Vector2(maxf(276.0, width), maxf(250.0, height))
	var next := Vector2.ZERO if offscreen else point - position
	if anchor != next:
		anchor = next
		queue_redraw()

func _draw() -> void:
	if anchor == Vector2.ZERO or Rect2(Vector2.ZERO, size).has_point(anchor):
		return
	var side := Vector2(0.0 if anchor.x < size.x * 0.5 else size.x, clampf(anchor.y, 20.0, size.y - 20.0))
	draw_line(anchor, side, Color("#7593bc"), 1.25, true)

func _rebuild() -> void:
	subject.text = UI.t("Reading commit…") if commit.is_empty() else String(commit.message).get_slice("\n", 0)
	subject.tooltip_text = subject.text
	parents.clear()
	var ids: PackedStringArray = commit.get("parents", PackedStringArray())
	if ids.size() > 1:
		parents.add_item(UI.t("Choose parent…"))
		parents.set_item_metadata(0, "")
	elif ids.is_empty():
		parents.add_item(UI.t("Empty tree"))
		parents.set_item_metadata(0, "")
	for index in ids.size():
		parents.add_item("%s %d  %s" % [UI.t("Parents"), index + 1, ids[index].left(10)])
		parents.set_item_metadata(parents.item_count - 1, ids[index])
	for index in parents.item_count:
		if parents.get_item_metadata(index) == base:
			parents.select(index)
			break
	parents.disabled = ids.size() < 2
	_show_base()
	UI.clear(details)
	related.clear()
	if not commit.is_empty():
		var full := UI.field("")
		full.editable = false
		full.text = selected
		full.tooltip_text = selected
		details.add_child(full)
		for person: Array in [[UI.t("Author"), commit.author, commit.author_date],
				[UI.t("Committer"), commit.committer, commit.committer_date]]:
			var label := UI.clip(UI.label("%s  %s" % [person[0], person[1]], 12, UI.MUTED))
			label.tooltip_text = person[1]
			details.add_child(label)
			details.add_child(UI.label(UI.date(person[2].time, person[2].offset), 11, UI.QUIET))
		var refs: String = "  ·  ".join(commit.get("refs", PackedStringArray()))
		if not refs.is_empty():
			var ref_line := UI.clip(UI.label(refs, 11, UI.ACCENT))
			ref_line.tooltip_text = refs
			details.add_child(ref_line)
	for side: Array in [["Parents", ids], ["Children", commit.get("children", PackedStringArray())]]:
		for id: String in side[1]:
			related.add_item("%s  %s" % [UI.t(side[0]), id.left(12)])
			related.set_item_metadata(related.item_count - 1, id)
			related.set_item_tooltip(related.item_count - 1, id)
	_show_section(sections.selected)
	_update_actions()

func _show_section(index: int) -> void:
	changes_area.visible = index == 0 or index == 3
	file_tree.visible = index == 0
	change_map.visible = index == 3
	details.visible = index == 1
	related.visible = index == 2
	_load_root()
	_update_map()

func _show_base() -> void:
	full_base.visible = not base.is_empty()
	full_base.text = base
	full_base.tooltip_text = base
	if choosing_base:
		_show_hint(UI.t("Choose one parent to see changes relative to that commit."))

func _choose_parent(index: int) -> void:
	_cancel(false)
	base = parents.get_item_metadata(index)
	choosing_base = base.is_empty()
	focused_path = PackedByteArray()
	_clear_tree()
	_show_base()
	if not choosing_base:
		controls_requested.emit(base, selected)
		_load_root()

func _clear_tree() -> void:
	file_tree.clear()
	file_tree.create_item()
	map_directory = null
	isolated = null
	loaded.clear()
	stats.text = ""
	_show_hint("")
	_clear_file()
	_update_map()

func _load_root() -> void:
	if expanded and not commit.is_empty() and not choosing_base and (sections.selected == 0 or sections.selected == 3) and not loaded.has(""):
		var root := file_tree.get_root()
		if not focused_path.is_empty():
			if empty_hint.text.is_empty():
				_request_page(root, focused_path, -1)
			return
		if root.get_child_count() == 0:
			_add_page_prompt(root, PackedByteArray(), 0)
		if _entry(root.get_first_child()).get("page", -1) == 0 and empty_hint.text.is_empty():
			_request_page(root, PackedByteArray(), 0)

func _request_page(parent: TreeItem, path: PackedByteArray, offset: int) -> void:
	if not pending.is_empty():
		return
	pending = {"parent": parent, "path": path, "offset": offset}
	_show_hint(UI.t("Loading…"))
	stop.show()
	page_requested.emit(base, selected, path, offset)
	_update_map()

func _expand_directory(item: TreeItem) -> void:
	var record := _entry(item)
	if not record.get("directory", false):
		return
	if item.collapsed:
		var current := file_tree.get_selected()
		while is_instance_valid(current):
			if current.get_parent() == item:
				item.select(0)
				_choose_file()
				return
			current = current.get_parent()
	else:
		var path: PackedByteArray = record.path
		if not loaded.has(Marshalls.raw_to_base64(path)):
			_request_page(item, path, 0)

func _add_page_prompt(parent: TreeItem, path: PackedByteArray, offset: int) -> void:
	var item := file_tree.create_item(parent)
	item.set_text(0, UI.t("Load changes") if offset == 0 else UI.t("Load more"))
	item.set_custom_color(0, UI.ACCENT)
	item.set_metadata(0, {"page": offset, "path": path})

func _add_full_tree_prompt() -> void:
	var item := file_tree.create_item(file_tree.get_root())
	item.set_text(0, UI.t("Show all changes"))
	item.set_custom_color(0, UI.ACCENT)
	item.set_metadata(0, {"all": true})

func _remove_page_prompt(parent: TreeItem) -> void:
	if parent.get_child_count() == 0:
		return
	var last := parent.get_child(parent.get_child_count() - 1)
	if _entry(last).has("page"):
		last.free()

func _make_change(item: TreeItem, record: Dictionary) -> void:
	var status: String = record.status
	var amount := " ◇" if record.binary else "  +%d −%d" % [record.add, record.del]
	item.set_text(0, "%s   %s%s" % [status, record.name, amount])
	var names: String = record.get("new", record.get("old", ""))
	if status == "R":
		names = record.old + " → " + record.new
	item.set_tooltip_text(0, "%s  ·  %s%s" % [names, UI.t(CHANGE_NAMES[status]), amount])
	item.set_custom_color(0, CHANGE_COLORS[status])
	item.set_metadata(0, record)

func _show_hint(message: String) -> void:
	empty_hint.text = message
	empty_hint.visible = not message.is_empty()

func _cancel(show_message := true) -> void:
	if pending.is_empty():
		stop.hide()
		return
	pending.clear()
	stop.hide()
	query_canceled.emit()
	_show_hint(UI.t("Canceled") if show_message else "")

static func split_path(path: PackedByteArray) -> Array[PackedByteArray]:
	var parts: Array[PackedByteArray] = []
	var start := 0
	for i in path.size():
		if path[i] == 47:
			parts.append(path.slice(start, i))
			start = i + 1
	if start < path.size():
		parts.append(path.slice(start))
	return parts

func _entry(item: TreeItem) -> Dictionary:
	if not is_instance_valid(item):
		return {}
	var record: Variant = item.get_metadata(0)
	return record if record is Dictionary else {}

func _clear_file() -> void:
	change_index = -1
	file_path = PackedByteArray()
	revision = selected
	chosen_change = {}
	_update_actions()

func _choose_file() -> void:
	_clear_file()
	var entry := _entry(file_tree.get_selected())
	if entry.has("index"):
		chosen_change = entry
		change_index = entry.index
		file_path = entry.path
		revision = base if entry.status == "D" else selected
	_update_actions()

func _update_actions() -> void:
	preview.disabled = revision.is_empty()
	open_diff.disabled = commit.is_empty() or choosing_base

func _update_map() -> void:
	if not change_map.visible:
		return
	var directory := map_directory if is_instance_valid(map_directory) else file_tree.get_root()
	var root := file_tree.get_root()
	var parent_visible := is_instance_valid(directory) and directory != root
	var heading := directory.get_text(0) if parent_visible else UI.t("Changes")
	change_map.install(directory, heading, file_tree.get_selected(), parent_visible)

func _pick_map_item(item: TreeItem, activate: bool) -> void:
	item.select(0)
	_choose_file()
	var record := _entry(item)
	if record.get("directory", false):
		map_directory = item
		item.collapsed = false
		_expand_directory(item)
	elif activate or record.has("page") or record.get("all", false):
		_activate_item()
	_update_map()

func _activate_item() -> void:
	var item := file_tree.get_selected()
	var record := _entry(item)
	if record.get("all", false):
		focused_path = PackedByteArray()
		_clear_tree()
		_load_root()
	elif record.has("page"):
		_request_page(item.get_parent(), record.path, record.page)
	elif record.get("directory", false):
		item.collapsed = not item.collapsed
	elif record.has("index"):
		_open_patch()

func _browse() -> void:
	if not revision.is_empty():
		browse_requested.emit(revision, file_path)

func _open_patch() -> void:
	if not open_diff.disabled:
		if chosen_change.is_empty():
			compare_requested.emit(base, selected, -1)
		else:
			diff_path_requested.emit(base, selected, chosen_change.get("old_bytes", PackedByteArray()),
				chosen_change.get("new_bytes", PackedByteArray()))

func _build_menu() -> void:
	menu.clear()
	var record := _entry(file_tree.get_selected())
	if record.has("index"):
		menu.add_item(UI.t("Browse files"), 1)
		menu.add_item(UI.t("Open diff"), 2)
		menu.add_item(UI.t("Pin change to workspace"), 3)
	elif record.get("directory", false):
		menu.add_item(UI.t("Toggle directory"), 4)
	if record.has("index") or record.get("directory", false):
		menu.add_item(UI.t("Hide unrelated changes"), 5)
	if is_instance_valid(isolated):
		menu.add_item(UI.t("Restore changes"), 6)
	if not chosen_change.is_empty() or not commit.is_empty() and not choosing_base:
		menu.add_item(UI.t("Add changes to workspace"), 7)

func _menu_action(id: int) -> void:
	match id:
		1: _browse()
		2: _open_patch()
		3: change_pinned.emit(selected, base, file_path)
		4: _activate_item()
		5:
			_restore_changes()
			isolated = file_tree.get_selected()
			_show_branch(isolated)
		6: _restore_changes()
		7: changes_extracted.emit(selected, base)

func _restore_changes() -> void:
	if is_instance_valid(isolated):
		_show_branch(null)
	isolated = null

func _show_branch(focus: TreeItem) -> void:
	var branch := {}
	if is_instance_valid(focus):
		var ancestor := focus.get_parent()
		while is_instance_valid(ancestor):
			branch[ancestor] = true
			ancestor = ancestor.get_parent()
		var descendants: Array[TreeItem] = [focus]
		while not descendants.is_empty():
			var current: TreeItem = descendants.pop_back()
			branch[current] = true
			descendants.append_array(current.get_children())
	var remaining: Array[TreeItem] = [file_tree.get_root()]
	while not remaining.is_empty():
		var item: TreeItem = remaining.pop_back()
		item.visible = not is_instance_valid(focus) or branch.has(item)
		remaining.append_array(item.get_children())
	_update_map()

func _file_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		var item := file_tree.get_item_at_position(event.position)
		if not is_instance_valid(item):
			return
		item.select(0)
		_choose_file()
		_build_menu()
		if menu.item_count > 0:
			menu.position = Vector2i(get_global_transform_with_canvas() * get_local_mouse_position())
			if not get_window().gui_embed_subwindows:
				menu.position += get_window().position
			menu.popup()
			file_tree.accept_event()
