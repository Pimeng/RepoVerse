extends Window
## Search all raw paths in a commit; display strings are never used as lookup keys.

const UI = preload("res://scripts/ui.gd")
signal requested(text: String, extension: String, minimum: int, maximum: int, offset: int)
signal located(hit: Dictionary)
signal dismissed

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

func _ready() -> void:
	title = UI.t("Find files in snapshot")
	transient = true
	exclusive = true
	var body := UI.column()
	var panel := UI.margin(body)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(panel)
	query = UI.field(UI.t("Path contains"))
	body.add_child(query)
	var filters := UI.row()
	for label in ["Extension", "Min bytes", "Max bytes"]:
		var edit := UI.field(UI.t(label))
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.custom_minimum_size.x = 95
		filters.add_child(edit)
	extension = filters.get_child(0)
	minimum = filters.get_child(1)
	maximum = filters.get_child(2)
	filters.add_child(UI.button(UI.t("Search"), run.bind(0), true))
	body.add_child(filters)
	for field: LineEdit in [query, extension, minimum, maximum]:
		field.text_submitted.connect(func(_s: String) -> void: run(0))
	list = UI.list_box()
	list.item_activated.connect(choose)
	body.add_child(list)
	var tools := UI.row()
	status = UI.clip(UI.label("", 13, UI.MUTED))
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(status)
	back = UI.button("‹", func() -> void: run(maxi(0, offset - page_size)))
	next = UI.button("›", func() -> void: run(offset + entries.size()))
	tools.add_child(back)
	tools.add_child(next)
	tools.add_child(UI.button(UI.t("Locate"), func() -> void:
		if not list.get_selected_items().is_empty(): choose(list.get_selected_items()[0])))
	body.add_child(tools)
	close_requested.connect(close)

var page_size := 64

func open(text: String) -> void:
	query.text = text
	popup_centered(Vector2i(540, 390))
	query.grab_focus()
	run(0)

func close() -> void:
	hide()
	dismissed.emit()

func run(at: int) -> void:
	for field: LineEdit in [minimum, maximum]:
		if not field.text.is_empty() and (not field.text.is_valid_int() or field.text.to_int() < 0):
			status.text = UI.t("Enter a nonnegative byte count.")
			return
	var lo := minimum.text.to_int() if not minimum.text.is_empty() else -1
	var hi := maximum.text.to_int() if not maximum.text.is_empty() else -1
	if hi >= 0 and hi < lo:
		status.text = UI.t("Maximum is below minimum.")
		return
	offset = at
	entries.clear()
	list.clear()
	back.disabled = true
	next.disabled = true
	status.text = UI.t("Searching…")
	requested.emit(query.text, extension.text, lo, hi, offset)

func install(data: Dictionary) -> void:
	entries = data.entries
	offset = data.offset
	list.clear()
	for entry: Dictionary in entries:
		list.add_item(entry.path_label)
	if offset == 0:
		page_size = maxi(1, entries.size())
	var total := int(data.total)
	status.text = "%d–%d / %d" % [offset + (0 if entries.is_empty() else 1), offset + entries.size(), total]
	back.disabled = offset == 0
	next.disabled = offset + entries.size() >= total

func choose(index: int) -> void:
	if index < 0 or index >= entries.size():
		return
	var hit: Dictionary = entries[index]
	close()
	located.emit(hit)

