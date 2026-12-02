extends VBoxContainer

const UI = preload("res://scripts/ui.gd")
const AnalysisText = preload("res://components/analysis_ui.gd")
const PreviewSplit = preload("res://components/preview_split.gd")
signal compare_requested(from: String, to: String)
signal compare_path_requested(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray)
signal return_requested
signal lifecycle_requested(revision: String, path: PackedByteArray)

var from_field: LineEdit
var to_field: LineEdit
var list: ItemList
var editor: CodeEdit
var status: Label
var copy_patch: Button
var toggle: Button
var raw := ""
var raw_mode := false
var entries: Array = []
var focused_old := PackedByteArray()
var focused_new := PackedByteArray()
var return_to_space: Button
var lifecycle: Button
var pair_focus := false
var resolved_from := ""
var resolved_to := ""

func _ready() -> void:
	add_theme_constant_override("separation", 10)
	var controls := UI.row()
	from_field = UI.field(UI.t("From"))
	to_field = UI.field(UI.t("To"))
	for field in [from_field, to_field]:
		field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field.text_submitted.connect(func(_value: String) -> void: submit())
		var label := UI.label(UI.t("From" if field == from_field else "To"), 12, UI.MUTED)
		controls.add_child(label)
		field.add_theme_font_override("font", UI.font(true))
		controls.add_child(field)
	controls.add_child(UI.icon_button("compare", UI.t("Compare"), submit))
	return_to_space = UI.button(UI.t("Return to 3D"), func() -> void: return_requested.emit())
	return_to_space.icon = UI.icon("back")
	controls.add_child(return_to_space)
	add_child(controls)
	var split := PreviewSplit.new()
	list = UI.list_box()
	list.custom_minimum_size.x = 178
	list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	list.item_selected.connect(_select)
	split.add_child(list)
	var view := UI.column(7)
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var tools := UI.row()
	status = UI.clip(UI.label(UI.t("Compare"), 12, UI.MUTED))
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(status)
	toggle = UI.button(UI.t("View patch"), _toggle_patch)
	toggle.theme_type_variation = &"QuietButton"
	copy_patch = UI.icon_button("copy", UI.t("Copy shown patch"), func() -> void: DisplayServer.clipboard_set(raw))
	tools.add_child(toggle)
	tools.add_child(copy_patch)
	lifecycle = UI.icon_button("history", AnalysisText.t("File lifecycle"), _open_lifecycle)
	tools.add_child(lifecycle)
	view.add_child(tools)
	editor = CodeEdit.new()
	editor.editable = false
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor.add_gutter(0)
	editor.set_gutter_width(0, 48)
	editor.set_gutter_name(0, "old")
	editor.add_gutter(1)
	editor.set_gutter_width(1, 48)
	editor.set_gutter_name(1, "new")
	view.add_child(editor)
	split.add_child(view)
	add_child(split)
	reset()

func reset() -> void:
	_clear_path()
	from_field.clear()
	to_field.clear()
	from_field.placeholder_text = UI.t("From")
	to_field.placeholder_text = UI.t("To")
	set_problem(UI.t("Commit hash or reference"))

func open(from: String, to: String) -> void:
	from_field.text = from
	to_field.text = to
	from_field.placeholder_text = UI.t("Empty tree") if from.is_empty() else UI.t("From")
	submit()

func open_path(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray, allow_unpaired := false) -> void:
	from_field.text = from
	to_field.text = to
	from_field.placeholder_text = UI.t("Empty tree") if from.is_empty() else UI.t("From")
	focused_old = old_path
	focused_new = new_path
	pair_focus = allow_unpaired
	return_to_space.show()
	set_problem(UI.t("Loading…"))
	compare_path_requested.emit(from, to, old_path, new_path)

func submit() -> void:
	_clear_path()
	if to_field.text.strip_edges().is_empty():
		set_problem(UI.t("Commit hash or reference"))
		return
	set_problem(UI.t("Loading…"))
	compare_requested.emit(from_field.text.strip_edges(), to_field.text.strip_edges())

func set_problem(text: String) -> void:
	status.text = text
	status.tooltip_text = text
	list.clear()
	editor.text = ""
	raw = ""
	entries = []
	copy_patch.disabled = true
	toggle.disabled = true
	lifecycle.disabled = true

func show_diff(data: Dictionary) -> void:
	resolved_from = data.get("from", from_field.text)
	resolved_to = data.get("to", to_field.text)
	entries = data.changes
	list.clear()
	for entry: Dictionary in entries:
		var path: String = entry.get("new", entry.get("old", ""))
		var line := "%s  %s" % [entry.status, path]
		if entry.status == "R":
			line = "%s  %s → %s" % [entry.status, entry.get("old", ""), path]
		if entry.binary:
			line += "  ·  " + UI.t("Binary file")
		var index := list.item_count
		list.add_item(line)
		list.set_item_tooltip(index, line)
		if entry.status == "A" or entry.status == "D":
			list.set_item_custom_fg_color(index, UI.GREEN if entry.status == "A" else UI.RED)
	status.text = ("%d   +%d   −%d" % [data.count, data.added, data.deleted]) if data.count else UI.t("No changes")
	raw = data.get("patch", "")
	if data.get("patch_limited", false):
		status.text += "  ·  " + UI.t("Preview exceeds 512 KiB.")
	status.tooltip_text = status.text
	copy_patch.disabled = raw.is_empty()
	toggle.disabled = raw.is_empty()
	raw_mode = false
	toggle.text = UI.t("View patch")
	_draw_patch()
	if not focused_old.is_empty() or not focused_new.is_empty():
		_focus_path()

func _clear_path() -> void:
	focused_old = PackedByteArray()
	focused_new = PackedByteArray()
	pair_focus = false
	return_to_space.hide()

func _focus_path() -> void:
	for index in entries.size():
		var entry: Dictionary = entries[index]
		if entry.get("old_bytes", PackedByteArray()) == focused_old and entry.get("new_bytes", PackedByteArray()) == focused_new:
			focus_change(index)
			if entry.has("line") or raw.is_empty():
				return
			break
	if pair_focus and not raw.is_empty():
		for i in entries.size():
			if entries[i].get("new_bytes") == focused_new or entries[i].get("old_bytes") == focused_old:
				focus_change(i)
				return
	editor.text = ""
	status.text = UI.t("The requested path is outside the diff preview.")
	status.tooltip_text = status.text

func _toggle_patch() -> void:
	raw_mode = not raw_mode
	toggle.text = UI.t("Unified") if raw_mode else UI.t("View patch")
	_draw_patch()

func _draw_patch() -> void:
	editor.text = raw
	editor.set_gutter_draw(0, not raw_mode)
	editor.set_gutter_draw(1, not raw_mode)
	var old := -1
	var new := -1
	var old_remaining := 0
	var new_remaining := 0
	var parser := RegEx.new()
	parser.compile("^@@ -([0-9]+)(?:,([0-9]+))? \\+([0-9]+)(?:,([0-9]+))? @@")
	for i in editor.get_line_count():
		var line := editor.get_line(i)
		editor.set_line_background_color(i, Color.TRANSPARENT)
		if raw_mode:
			continue
		if line.begins_with("@@"):
			var range_match := parser.search(line)
			if range_match != null:
				old = range_match.get_string(1).to_int()
				var old_count := range_match.get_string(2)
				new = range_match.get_string(3).to_int()
				var new_count := range_match.get_string(4)
				old_remaining = 1 if old_count.is_empty() else old_count.to_int()
				new_remaining = 1 if new_count.is_empty() else new_count.to_int()
				editor.set_line_background_color(i, Color("#253653"))
		elif old_remaining > 0 or new_remaining > 0:
			if line.begins_with("+") and new_remaining > 0:
				editor.set_line_background_color(i, Color("#1c3a35"))
				_number(i, 1, new)
				new += 1
				new_remaining -= 1
			elif line.begins_with("-") and old_remaining > 0:
				editor.set_line_background_color(i, Color("#432b3a"))
				_number(i, 0, old)
				old += 1
				old_remaining -= 1
			elif line.begins_with(" ") and old_remaining > 0 and new_remaining > 0:
				_number(i, 0, old)
				_number(i, 1, new)
				old += 1
				new += 1
				old_remaining -= 1
				new_remaining -= 1

func _number(line: int, gutter: int, value: int) -> void:
	editor.set_line_gutter_text(line, gutter, str(value))
	editor.set_line_gutter_item_color(line, gutter, UI.QUIET)

func focus_change(index: int) -> void:
	if index >= 0 and index < entries.size():
		list.select(index)
		list.ensure_current_is_visible()
		_select(index)

func _select(index: int) -> void:
	var entry: Dictionary = entries[index]
	var before: PackedByteArray = entry.get("old_bytes", PackedByteArray())
	var after: PackedByteArray = entry.get("new_bytes", PackedByteArray())
	lifecycle.disabled = after.is_empty() and (before.is_empty() or resolved_from.is_empty())
	status.text = UI.t("Binary file") if entry.binary else "%s   +%d   −%d" % [entry.status, entry.add, entry.del]
	status.tooltip_text = list.get_item_tooltip(index)
	if entry.has("line"):
		editor.set_caret_line(entry.line)
		editor.set_line_as_first_visible(entry.line)

func _open_lifecycle() -> void:
	var selected := list.get_selected_items()
	if selected.is_empty():
		return
	var entry: Dictionary = entries[selected[0]]
	var after: PackedByteArray = entry.get("new_bytes", PackedByteArray())
	var before: PackedByteArray = entry.get("old_bytes", PackedByteArray())
	if not after.is_empty():
		lifecycle_requested.emit(resolved_to, after)
	elif not before.is_empty() and not resolved_from.is_empty():
		lifecycle_requested.emit(resolved_from, before)
