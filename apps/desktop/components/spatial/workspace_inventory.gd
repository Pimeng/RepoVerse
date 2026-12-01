extends VBoxContainer
## Pages saved objects so a large restored workspace can open immediately.

const UI = preload("res://scripts/ui.gd")
const PAGE_SIZE := 120
enum Availability {LOADED, OUTSIDE, UNKNOWN, CHECKING, UNAVAILABLE}

signal availability_requested(ids: PackedStringArray)
signal availability_canceled
signal activated(entry: Dictionary)

var list: ItemList
var previous: Button
var next: Button
var paging: Label
var status: Label
var entries: Array
var page := 0
var locate: Callable
var availability := {}
var pending := false

func _ready() -> void:
	list = UI.list_box()
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.item_activated.connect(func(index: int) -> void: activated.emit(_entry(index)))
	add_child(list)
	var controls := UI.row()
	previous = UI.button("‹", func() -> void: _show_page(page - 1))
	previous.tooltip_text = UI.t("Previous")
	controls.add_child(previous)
	paging = UI.label("", 12, UI.MUTED)
	controls.add_child(paging)
	next = UI.button("›", func() -> void: _show_page(page + 1))
	next.tooltip_text = UI.t("Next")
	controls.add_child(next)
	status = UI.clip(UI.label("", 12, UI.MUTED))
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	controls.add_child(status)
	add_child(controls)

func configure(items: Array, resolver: Callable) -> void:
	entries = items
	locate = resolver
	_show_page(0)

func _entry(index: int) -> Dictionary:
	var item: Variant = entries[page * PAGE_SIZE + index]
	return {"id": item, "label": item} if item is String else item

func _required(entry: Dictionary) -> PackedStringArray:
	var ids := PackedStringArray([entry.id])
	var base: String = entry.get("base", "")
	if not base.is_empty():
		ids.append(base)
	return ids

func _show_page(index: int) -> void:
	if pending:
		availability_canceled.emit()
	pending = false
	page = index
	list.clear()
	availability.clear()
	var start := page * PAGE_SIZE
	var count := mini(PAGE_SIZE, entries.size() - start)
	previous.disabled = page == 0
	next.disabled = start + count >= entries.size()
	paging.text = "%d–%d / %d" % [start + 1, start + count, entries.size()] if count else "0"
	status.text = ""
	status.tooltip_text = ""
	var candidates := PackedStringArray()
	for row in count:
		var entry := _entry(row)
		for id in _required(entry):
			if availability.has(id):
				continue
			availability[id] = Availability.LOADED if locate.call(id) else Availability.CHECKING
			if availability[id] == Availability.CHECKING:
				candidates.append(id)
		list.add_item("")
	_update_rows()
	if not candidates.is_empty():
		pending = true
		status.text = UI.t("Checking object availability…")
		availability_requested.emit(candidates)

func install(result: Dictionary) -> void:
	if not pending:
		return
	pending = false
	for id: String in availability:
		if availability[id] != Availability.CHECKING:
			continue
		if locate.call(id):
			availability[id] = Availability.LOADED
		elif result.has(id):
			availability[id] = Availability.OUTSIDE if result[id] else Availability.UNAVAILABLE
		else:
			availability[id] = Availability.UNKNOWN
	status.text = ""
	_update_rows()

func show_problem(message: String) -> void:
	if not pending:
		return
	install({})
	status.text = message
	status.tooltip_text = message

func _update_rows() -> void:
	for row in list.item_count:
		var entry := _entry(row)
		var state: int = Availability.LOADED
		for id in _required(entry):
			state = maxi(state, availability[id])
		var label: String = entry.label
		match state:
			Availability.OUTSIDE: label = UI.t("Outside current graph") + "  ·  " + label
			Availability.UNKNOWN: label = UI.t("Availability unknown") + "  ·  " + label
			Availability.CHECKING: label = UI.t("Checking…") + "  ·  " + label
			Availability.UNAVAILABLE: label = UI.t("Object unavailable in Git") + "  ·  " + label
		var details: String = entry.get("details", entry.id)
		list.set_item_text(row, label)
		list.set_item_tooltip(row, label + "\n" + details)
		list.set_item_custom_fg_color(row, UI.RED if state == Availability.UNAVAILABLE else UI.TEXT)
		list.set_item_disabled(row, state >= Availability.CHECKING)
