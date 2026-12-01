extends MenuButton

const UI = preload("res://scripts/ui.gd")
enum Scope { COMMIT, REFERENCE, ANCESTORS, DESCENDANTS, REGION }
const NAMES := ["Selected commit", "History reachable from a reference…", "Ancestors of selection",
	"Descendants of selection", "Spatial group of selection"]
const EXIT := 10

signal changed

var app: Control
var scope := -1
var anchor := ""
var previous := {}

func _ready() -> void:
	_refresh_label()
	about_to_popup.connect(_populate)
	get_popup().id_pressed.connect(_choose)

func _refresh_label() -> void:
	text = UI.t("Focus mode")
	icon = UI.icon("chevron_down" if scope < 0 else "check")
	self_modulate = UI.TEXT if scope < 0 else UI.ACCENT
	tooltip_text = UI.t("Emphasize related commits in the loaded graph")
	if scope >= 0:
		tooltip_text += "\n" + UI.t(NAMES[scope]) + " · " + anchor.left(12)

func _populate() -> void:
	var menu := get_popup()
	menu.clear()
	for index in NAMES.size():
		menu.add_radio_check_item(UI.t(NAMES[index]), index)
		menu.set_item_checked(index, scope == index)
		var unavailable: bool = app.selected.is_empty()
		if index == Scope.REGION:
			unavailable = unavailable or app.spatial.layout_data.is_empty() or app.spatial.loading
		menu.set_item_disabled(index, unavailable)
	menu.add_separator()
	menu.add_item(UI.t("Leave focus and return"), EXIT)
	menu.set_item_disabled(menu.item_count - 1, scope < 0)

func _choose(index: int) -> void:
	if index == EXIT:
		leave()
	elif index == Scope.REFERENCE:
		_choose_reference()
	else:
		enter(index, app.selected)

func _choose_reference() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = UI.t("History reachable from a reference…")
	var choices := UI.list_box()
	choices.custom_minimum_size = Vector2(320, 260)
	for ref: Dictionary in app.refs.entries:
		if not ref.target.is_empty() and app.bridge.locate(ref.target).y >= 0:
			var index := choices.add_item(ref.full)
			choices.set_item_metadata(index, ref.target)
	dialog.add_child(choices)
	dialog.get_ok_button().disabled = true
	choices.item_selected.connect(func(_index: int) -> void: dialog.get_ok_button().disabled = false)
	var accept := func() -> void:
		var picked := choices.get_selected_items()
		if not picked.is_empty():
			enter(Scope.REFERENCE, choices.get_item_metadata(picked[0]))
		dialog.queue_free()
	dialog.confirmed.connect(accept)
	choices.item_activated.connect(func(_index: int) -> void: accept.call())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered()

func enter(kind: int, id: String) -> void:
	if kind < 0 or kind >= NAMES.size() or app.bridge.locate(id).y < 0:
		return
	if scope < 0:
		previous = app.capture_context()
	scope = kind
	anchor = id
	apply_scope()
	app._navigate(id)
	changed.emit()

func apply_scope() -> void:
	if scope < 0:
		return
	var row: int = app.bridge.locate(anchor).y
	if row < 0:
		return
	app.selected_reference = ""
	app.tracing = false
	app.bridge.cancel_query("highlight")
	app.jobs.erase("highlight")
	match scope:
		Scope.COMMIT:
			app._show_highlight(PackedInt32Array([row]))
		Scope.REGION:
			app._show_highlight(app.spatial.world.group_rows(row))
		Scope.REFERENCE, Scope.ANCESTORS:
			app._track("highlight", app.bridge.highlight(anchor), UI.t("Reachable history"))
		Scope.DESCENDANTS:
			app._track("highlight", app.bridge.descendants(anchor), UI.t("Descendants of selection"))
	_refresh_label()

func leave() -> void:
	if scope < 0:
		return
	var context := previous
	reset()
	app.restore_context(context)
	changed.emit()

func capture() -> Dictionary:
	if scope < 0:
		return {}
	return {"scope": scope, "anchor": anchor, "previous": previous}

func restore(value: Dictionary) -> void:
	reset()
	if not value.is_empty():
		scope = int(value.get("scope", -1))
		anchor = value.get("anchor", "")
		previous = value.get("previous", {})
		apply_scope()

func reset() -> void:
	if scope >= 0:
		app.bridge.cancel_query("highlight")
		app.jobs.erase("highlight")
		app._show_highlight(PackedInt32Array())
	scope = -1
	anchor = ""
	previous = {}
	_refresh_label()
