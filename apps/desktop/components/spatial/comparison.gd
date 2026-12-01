extends VBoxContainer

const UI = preload("res://scripts/ui.gd")
const PAGE_SIZE := 100
const MAX_LINKS := 200
const RELATION_TEXT := {
	"same": "Same commit",
	"from_parent": "Source is a direct parent of target",
	"to_parent": "Target is a direct parent of source",
	"from_ancestor": "Source is an ancestor of target",
	"to_ancestor": "Target is an ancestor of source",
	"diverged": "Diverged history · common ancestor",
	"no_common_ancestor": "No common ancestor in available history",
}

signal comparison_requested(from: String, to: String)
signal diff_requested(from: String, to: String, index: int)
signal path_diff_requested(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray)
signal cancel_requested

var from := ""
var to := ""
var data := {}
var badge: Label
var stats: Label
var association: Label
var page_status: Label
var directories: OptionButton
var swap: Button
var cancel: Button
var open_diff: Button
var open_path: Button
var link: Button
var previous: Button
var next: Button
var headings: Array[Label] = []
var metadata: Array[Label] = []
var lists: Array[ItemList] = []
var matches := PackedInt32Array()
var shown := PackedInt32Array()
var chosen := Vector2i(-1, -1)
var last_side := 0
var page := 0
var dir_keys: Array[PackedStringArray] = []
var links: Array[Dictionary] = []

func _ready() -> void:
	add_theme_constant_override("separation", 6)
	var bar := UI.row(6)
	var heading := UI.label(UI.t("Commit comparison"), 15)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(heading)
	swap = UI.button(UI.t("Swap"), func() -> void: compare(to, from))
	bar.add_child(swap)
	cancel = UI.button(UI.t("Cancel"), cancel_requested.emit)
	bar.add_child(cancel)
	open_diff = UI.button(UI.t("Open diff"), func() -> void: diff_requested.emit(from, to, -1))
	bar.add_child(open_diff)
	bar.add_child(UI.button(UI.t("Close"), reset))
	add_child(bar)
	badge = _label()
	add_child(badge)
	stats = _label()
	add_child(stats)
	var filter := UI.row(6)
	filter.add_child(UI.label(UI.t("Changed directories"), 12, UI.MUTED))
	directories = OptionButton.new()
	directories.fit_to_longest_item = false
	directories.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	directories.item_selected.connect(func(_index: int) -> void: _filter())
	filter.add_child(directories)
	previous = UI.button("‹", func() -> void: _show_page(page - 1))
	previous.tooltip_text = UI.t("Previous")
	filter.add_child(previous)
	page_status = _label()
	filter.add_child(page_status)
	next = UI.button("›", func() -> void: _show_page(page + 1))
	next.tooltip_text = UI.t("Next")
	filter.add_child(next)
	add_child(filter)
	var columns := UI.row(8)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in range(2):
		var column := UI.column(3)
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var title := _label()
		var details := _label()
		headings.append(title)
		metadata.append(details)
		column.add_child(title)
		column.add_child(details)
		var list := UI.list_box()
		list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		list.custom_minimum_size.y = 94
		list.allow_reselect = true
		list.item_selected.connect(_pick.bind(side))
		list.item_activated.connect(_activate_path)
		lists.append(list)
		column.add_child(list)
		columns.add_child(column)
	for side in range(2):
		lists[side].get_v_scroll_bar().value_changed.connect(_sync_scroll.bind(1 - side))
	add_child(columns)
	association = _label()
	add_child(association)
	var actions := UI.row(6)
	open_path = UI.button(UI.t("Open file diff"), func() -> void: _open_entry(chosen[last_side]))
	actions.add_child(open_path)
	link = UI.button(UI.t("Link selected paths"), _toggle_link)
	actions.add_child(link)
	add_child(actions)
	reset()

func compare(source: String, target: String) -> void:
	if source.is_empty() or target.is_empty():
		return
	if from == target and to == source and source != target:
		for item in links:
			var old_path: PackedByteArray = item.old
			item.old = item.new
			item.new = old_path
	elif from != source or to != target:
		links.clear()
	from = source
	to = target
	data = {}
	_clear_lists()
	_loading(true)
	badge.text = UI.t("Loading…")
	badge.tooltip_text = badge.text
	show()
	comparison_requested.emit(from, to)

func install(result: Dictionary) -> void:
	if from != result.from.id or to != result.to.id:
		return
	data = result
	for side in range(2):
		var commit: Dictionary = data.from if side == 0 else data.to
		var direction := UI.t("From") if side == 0 else UI.t("To")
		headings[side].text = "%s  %s  %s" % [direction, commit.id.left(12), commit.title]
		headings[side].tooltip_text = "%s\n%s" % [commit.id, commit.title]
		var utc := UI.date(commit.when)
		metadata[side].text = "%s  ·  %s  ·  %s %d" % [utc, commit.author, UI.t("Parents"), commit.parents]
		metadata[side].tooltip_text = metadata[side].text
	var time_delta: int = data.seconds
	var sign_text := "+" if time_delta > 0 else "−" if time_delta < 0 else ""
	var relation := UI.t(RELATION_TEXT.get(data.relation, ""))
	if data.shallow:
		relation += "  ·  " + UI.t("Shallow")
	badge.text = "%s  ·  %s%s" % [relation, sign_text, _duration(absi(time_delta))]
	badge.tooltip_text = badge.text
	stats.text = UI.t("%d files  ·  A %d  M %d  D %d  R %d  T %d  ◇ %d  ·  +%d / −%d lines") % [
		data.count, data.added, data.modified, data.deleted, data.renamed, data.type_changed, data.binary,
		data.lines_added, data.lines_deleted]
	stats.tooltip_text = UI.t("A added · M modified · D deleted · R Git rename · T type changed · ◇ binary")
	_build_directories()
	_loading(false)
	_filter()

func show_error(message: String) -> void:
	_loading(false)
	badge.text = message
	badge.tooltip_text = message

func reset() -> void:
	if cancel.visible:
		cancel_requested.emit()
	from = ""
	to = ""
	data = {}
	links.clear()
	_clear_lists()
	_loading(false)
	badge.text = UI.t("Select two commits to compare.")
	badge.tooltip_text = badge.text
	hide()

func _clear_lists() -> void:
	for side in range(2):
		headings[side].text = ""
		headings[side].tooltip_text = ""
		metadata[side].text = ""
		metadata[side].tooltip_text = ""
		lists[side].clear()
	stats.text = ""
	stats.tooltip_text = ""
	association.text = ""
	association.tooltip_text = ""
	page_status.text = ""
	directories.clear()
	dir_keys.clear()
	matches.clear()
	shown.clear()
	chosen = Vector2i(-1, -1)
	previous.disabled = true
	next.disabled = true

func _loading(busy: bool) -> void:
	swap.disabled = busy or from.is_empty() or from == to
	cancel.visible = busy
	open_diff.disabled = busy or data.is_empty()
	directories.disabled = busy or data.is_empty()
	_update_selection()

func _build_directories() -> void:
	var names := {}
	for change: Dictionary in data.changes:
		var keys := PackedStringArray()
		for side in ["old", "new"]:
			if not change.has(side):
				continue
			var path: PackedByteArray = change[side + "_bytes"]
			var cut := path.rfind(47)
			var key := Marshalls.raw_to_base64(path.slice(0, cut)) if cut >= 0 else "."
			var caption: String = change[side]
			names[key] = caption.substr(0, caption.rfind("/")) + "/" if cut >= 0 else UI.t("Repository root")
			if not keys.has(key):
				keys.append(key)
		dir_keys.append(keys)
	var ordered: Array = names.keys()
	ordered.sort_custom(func(a: String, b: String) -> bool: return names[a].naturalnocasecmp_to(names[b]) < 0)
	directories.add_item(UI.t("All directories"))
	for key: String in ordered:
		directories.add_item(names[key].left(160))
		directories.set_item_metadata(directories.item_count - 1, key)
	directories.select(0)

func _filter() -> void:
	matches.clear()
	var key: String = directories.get_selected_metadata() if directories.selected > 0 else ""
	for index in dir_keys.size():
		if key.is_empty() or dir_keys[index].has(key):
			matches.append(index)
	_show_page(0)

func _show_page(index: int) -> void:
	page = maxi(0, index)
	for list in lists:
		list.clear()
	var end := mini((page + 1) * PAGE_SIZE, matches.size())
	shown = matches.slice(page * PAGE_SIZE, end)
	for entry in shown:
		var change: Dictionary = data.changes[entry]
		_add_row(lists[0], change, "old")
		_add_row(lists[1], change, "new")
	for side in range(2):
		var selected_row := shown.find(chosen[side])
		if selected_row >= 0:
			lists[side].select(selected_row)
	previous.disabled = page == 0
	next.disabled = end == matches.size()
	page_status.text = "%d–%d / %d" % [page * PAGE_SIZE + 1, end, matches.size()] if end > 0 else "0"
	var available: int = data.changes.size()
	if data.count > available:
		page_status.text += "  ·  " + UI.t("Preview limited to %d files") % available
	_update_selection()

func _add_row(list: ItemList, change: Dictionary, side: String) -> void:
	var caption: String = change.get(side, "")
	var index := list.item_count
	if caption.is_empty():
		list.add_item("—", null, false)
		list.set_item_custom_fg_color(index, UI.QUIET)
		return
	var counts := UI.t("Binary file") if change.binary else "+%d / −%d" % [change.add, change.del]
	var description := "%s  %s" % [change.status, caption]
	list.add_item(description.left(220))
	list.set_item_tooltip(index, "%s\n%s" % [description, counts])

func _pick(index: int, side: int) -> void:
	chosen[side] = shown[index]
	last_side = side
	_update_selection()

func _update_selection() -> void:
	var selected := chosen[last_side]
	open_path.disabled = selected < 0
	link.disabled = chosen.x < 0 or chosen.y < 0
	association.text = ""
	var opposite := 1 - last_side
	for index in shown.size():
		for side in range(2):
			lists[side].set_item_custom_bg_color(index, Color.TRANSPARENT)
	if selected >= 0:
		var change: Dictionary = data.changes[selected]
		var corresponding_row := shown.find(selected)
		var corresponding_color := Color.TRANSPARENT
		if change.status == "R":
			association.text = UI.t("Git rename · %d%%") % change.similarity
			corresponding_color = Color(UI.BLUE, 0.22)
		elif change.has("old_bytes") and change.has("new_bytes") and change.old_bytes == change.new_bytes:
			association.text = UI.t("Same path")
			corresponding_color = Color(UI.GREEN, 0.22)
		if corresponding_row >= 0:
			lists[opposite].set_item_custom_bg_color(corresponding_row, corresponding_color)
		var linked_path := _linked_path(last_side, selected)
		if not linked_path.is_empty():
			if not association.text.is_empty():
				association.text += "  ·  "
			association.text += UI.t("Manual observation link")
			var other := "old_bytes" if opposite == 0 else "new_bytes"
			for index in shown.size():
				if data.changes[shown[index]].get(other) == linked_path:
					lists[opposite].set_item_custom_bg_color(index, Color(UI.ACCENT, 0.22))
					break
	association.tooltip_text = association.text
	var can_link := chosen.x >= 0 and chosen.y >= 0
	link.text = UI.t("Remove observation link") if _is_linked() else UI.t("Link selected paths")
	link.tooltip_text = "%s\n%s" % [data.changes[chosen.x].old, data.changes[chosen.y].new] if can_link else ""

func _linked_path(side: int, index: int) -> PackedByteArray:
	var source := "old" if side == 0 else "new"
	var other := "new" if side == 0 else "old"
	var path: PackedByteArray = data.changes[index][source + "_bytes"]
	for item in links:
		if item[source] == path:
			return item[other]
	return PackedByteArray()

func _is_linked() -> bool:
	return chosen.x >= 0 and chosen.y >= 0 and _linked_path(0, chosen.x) == data.changes[chosen.y].new_bytes

func _toggle_link() -> void:
	if chosen.x < 0 or chosen.y < 0:
		return
	var old_path: PackedByteArray = data.changes[chosen.x].old_bytes
	var new_path: PackedByteArray = data.changes[chosen.y].new_bytes
	var linked := _is_linked()
	for index in range(links.size() - 1, -1, -1):
		if links[index].old == old_path or links[index].new == new_path:
			links.remove_at(index)
	if not linked and links.size() < MAX_LINKS:
		links.append({"old": old_path, "new": new_path})
	_update_selection()

func _activate_path(index: int) -> void:
	if index >= 0 and index < shown.size():
		_open_entry(shown[index])

func _open_entry(index: int) -> void:
	if index >= 0:
		var change: Dictionary = data.changes[index]
		path_diff_requested.emit(from, to, change.get("old_bytes", PackedByteArray()), change.get("new_bytes", PackedByteArray()))

func _sync_scroll(value: float, side: int) -> void:
	var scrollbar := lists[side].get_v_scroll_bar()
	if scrollbar.value != value:
		scrollbar.set_value_no_signal(value)

func _duration(seconds: int) -> String:
	@warning_ignore("integer_division")
	var days := seconds / 86400
	@warning_ignore("integer_division")
	var hours := (seconds % 86400) / 3600
	@warning_ignore("integer_division")
	var minutes := (seconds % 3600) / 60
	return "%dd %02d:%02d:%02d" % [days, hours, minutes, seconds % 60]

func _label() -> Label:
	return UI.clip(UI.label("", 12, UI.MUTED))
