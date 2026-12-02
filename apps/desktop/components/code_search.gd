extends Window
## Search all raw paths in a commit; display strings are never used as lookup keys.

const UI = preload("res://scripts/ui.gd")
const AnalysisText = preload("res://components/analysis_ui.gd")
signal requested(text: String, extension: String, minimum: int, maximum: int, offset: int)
signal located(hit: Dictionary)
signal dismissed
signal lifecycle_requested(commit: String, path: PackedByteArray)

var query: LineEdit
var extension: LineEdit
var minimum: LineEdit
var maximum: LineEdit
var list: ItemList
var status: Label
var back: Button
var next: Button
var offset := 0
var entries: Array = []
var notice: Label
var locate_button: Button
var lifecycle: Button
var snapshot := ""

func _init() -> void:
	# Plain Window nodes start visible; the search surface belongs to its explicit command.
	visible = false

func _ready() -> void:
	title = UI.t("Find files in snapshot")
	transient = true
	exclusive = true
	var body := UI.column()
	var panel := UI.panel(UI.margin(body, 18, 16, 18, 16))
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(panel)
	var command := UI.row()
	query = UI.search_field(UI.t("Path contains"))
	query.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	command.add_child(query)
	command.add_child(UI.button(UI.t("Search"), run.bind(0), true))
	body.add_child(command)
	var filters := UI.row()
	for label in ["Extension", "Min bytes", "Max bytes"]:
		var edit := UI.field(UI.t(label))
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.custom_minimum_size.x = 62
		edit.tooltip_text = UI.t(label)
		filters.add_child(edit)
	extension = filters.get_child(0)
	minimum = filters.get_child(1)
	maximum = filters.get_child(2)
	body.add_child(filters)
	for field: LineEdit in [query, extension, minimum, maximum]:
		field.text_submitted.connect(func(_s: String) -> void: run(0))
	list = UI.list_box()
	list.item_activated.connect(choose)
	list.item_selected.connect(func(_i: int) -> void:
		locate_button.disabled = false
		lifecycle.disabled = false)
	var results := Control.new()
	results.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(results)
	results.add_child(list)
	list.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	notice = UI.wrap(UI.label("", 14, UI.MUTED))
	notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	notice.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	results.add_child(notice)
	notice.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var tools := UI.row()
	status = UI.clip(UI.label("", 13, UI.MUTED))
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(status)
	back = UI.icon_button("back", UI.t("Previous"), func() -> void: run(maxi(0, offset - page_size)))
	next = UI.icon_button("forward", UI.t("Next"), func() -> void: run(offset + entries.size()))
	tools.add_child(back)
	tools.add_child(next)
	locate_button = UI.button(UI.t("Locate"), func() -> void:
		if not list.get_selected_items().is_empty(): choose(list.get_selected_items()[0]))
	tools.add_child(locate_button)
	lifecycle = UI.icon_button("history", AnalysisText.t("File lifecycle"), _open_lifecycle)
	lifecycle.disabled = true
	tools.add_child(lifecycle)
	body.add_child(tools)
	close_requested.connect(close)
	window_input.connect(func(event: InputEvent) -> void:
		if event.is_action_pressed("ui_cancel"):
			set_input_as_handled()
			close())

var page_size := 64

func open(text: String) -> void:
	query.text = text
	popup_centered_clamped(Vector2i(560, 420))
	query.grab_focus()
	run(0)

func close() -> void:
	hide()
	dismissed.emit()

func run(at: int) -> void:
	for field: LineEdit in [minimum, maximum]:
		if not field.text.is_empty() and (not field.text.is_valid_int() or field.text.to_int() < 0):
			show_problem(UI.t("Enter a nonnegative byte count."))
			return
	var lo := minimum.text.to_int() if not minimum.text.is_empty() else -1
	var hi := maximum.text.to_int() if not maximum.text.is_empty() else -1
	if hi >= 0 and hi < lo:
		show_problem(UI.t("Maximum is below minimum."))
		return
	offset = at
	entries.clear()
	list.clear()
	back.disabled = true
	next.disabled = true
	locate_button.disabled = true
	lifecycle.disabled = true
	status.text = ""
	notice.text = UI.t("Searching…")
	notice.show()
	notice.add_theme_color_override("font_color", UI.MUTED)
	requested.emit(query.text, extension.text, lo, hi, offset)

func install(data: Dictionary) -> void:
	snapshot = data.commit
	entries = data.entries
	offset = data.offset
	list.clear()
	for entry: Dictionary in entries:
		list.add_item(entry.path_label, UI.icon("file"))
		list.set_item_tooltip(list.item_count - 1, entry.path_label)
	notice.visible = entries.is_empty()
	notice.text = UI.t("No matching files")
	notice.add_theme_color_override("font_color", UI.MUTED)
	if offset == 0:
		page_size = maxi(1, entries.size())
	var total := int(data.total)
	status.text = "%d–%d / %d" % [offset + (0 if entries.is_empty() else 1), offset + entries.size(), total]
	back.disabled = offset == 0
	next.disabled = offset + entries.size() >= total

func show_problem(message: String) -> void:
	status.text = message
	status.tooltip_text = message
	notice.hide()

func choose(index: int) -> void:
	if index < 0 or index >= entries.size():
		return
	var hit: Dictionary = entries[index]
	close()
	located.emit(hit)

func _open_lifecycle() -> void:
	var selection := list.get_selected_items()
	if not selection.is_empty() and selection[0] < entries.size():
		var hit: Dictionary = entries[selection[0]]
		close()
		lifecycle_requested.emit(snapshot, hit.path)

