extends HBoxContainer

const UI = preload("res://scripts/ui.gd")
const CAPACITY := 64

var app
var places: Array[Dictionary] = []
var index := -1
var timer := Timer.new()
var restored_player := {}
var restored_comparison := {}
var restoring := false
var reason := ""
var back_button: Button
var next_button: Button
var recent := MenuButton.new()

func _ready() -> void:
	add_theme_constant_override("separation", 2)
	back_button = UI.icon_button("back", UI.t("Back"), func() -> void: travel(-1))
	next_button = UI.icon_button("forward", UI.t("Forward"), func() -> void: travel(1))
	add_child(back_button)
	add_child(next_button)
	recent.icon = UI.icon("chevron_down")
	recent.tooltip_text = UI.t("Exploration history")
	recent.accessibility_name = recent.tooltip_text
	recent.about_to_popup.connect(_menu)
	recent.get_popup().id_pressed.connect(func(id: int) -> void:
		if id == CAPACITY:
			reset()
			record(UI.t("Current position"))
		else:
			go(id))
	add_child(recent)
	timer.one_shot = true
	timer.timeout.connect(_flush)
	add_child(timer)
	_buttons()

func reset() -> void:
	timer.stop()
	restored_player = {}
	restored_comparison = {}
	places.clear()
	index = -1
	_buttons()

func changed(label: String, delay := 0.0) -> void:
	if restoring or app.session.is_empty() or app.selected.is_empty():
		return
	reason = label
	timer.start(maxf(delay, 0.001))

func _flush() -> void:
	timer.stop()
	record(reason)

func record(label: String) -> void:
	if restoring or app.session.is_empty() or app.selected.is_empty():
		return
	var state := capture()
	if index >= 0 and state == places[index].state:
		return
	places.resize(index + 1)
	if places.size() == CAPACITY:
		places.pop_front()
	places.append({"label": label, "state": state})
	index = places.size() - 1
	_buttons()

func _buttons() -> void:
	back_button.disabled = index <= 0
	next_button.disabled = index < 0 or index + 1 >= places.size()
	recent.disabled = index < 0

func _menu() -> void:
	if not timer.is_stopped():
		_flush()
	var popup := recent.get_popup()
	popup.clear()
	for i in range(places.size() - 1, -1, -1):
		var place := places[i]
		popup.add_radio_check_item("%s   %s · %s" % [place.label, UI.t(app.VIEWS[place.state.view]), place.state.selection.left(8)], i)
		popup.set_item_checked(popup.item_count - 1, i == index)
	popup.add_separator()
	popup.add_item(UI.t("Clear exploration history"), CAPACITY)

func travel(direction: int) -> void:
	if not timer.is_stopped():
		_flush()
	go(index + direction)

func go(target: int) -> void:
	if target < 0 or target >= places.size() or target == index:
		return
	index = target
	restore(places[target].state)
	_buttons()

func capture() -> Dictionary:
	var explorer = app.spatial
	var player = explorer.player
	var camera: Dictionary = explorer.world.camera.capture_state() if not explorer.layout_data.is_empty() else {}
	var timeline := {"basis": player.basis.selected, "cursor": player.cursor, "clock": player.clock, "window": player.slider.window,
		"loop_start": player.loop_start, "loop_end": player.loop_end, "looping": player.looping,
		"direction": player.direction, "rate": player.rate, "future": player.future}
	var slice = explorer.slices
	var parent := ""
	if app.inspector.commit_id == app.selected and app.inspector.parents.size() > 1 and app.inspector.compare_from != app.inspector.parents[0]:
		parent = app.inspector.compare_from
	return {"path": app.repo_path, "view": app.view, "selection": app.selected,
		"graph": Vector3(app.graph.offset.x, app.graph.offset.y, app.graph.zoom), "camera": camera,
		"layout": explorer.layout_choice.selected, "spacing": explorer.spacing, "real": explorer.real_spacing,
		"timeline": timeline if player.count_events() else {}, "slice": slice.capture(), "search": app.history.capture(),
		"highlight": app.selected_reference, "trace": app.tracing, "focus": app.capture_focus(),
		"code": app.code_world.capture() if app.view == app.CODE_VIEW else {},
		"historical": app.historical_tools.capture(),
		"compare": parent, "diff_from": app.diff.from_field.text, "diff_to": app.diff.to_field.text}

func restore(state: Dictionary) -> void:
	if state.is_empty() or state.path != app.repo_path or app.session.is_empty():
		return
	timer.stop()
	restoring = true
	var explorer = app.spatial
	var had_focus: bool = not app.capture_focus().is_empty()
	app.restore_focus({})
	app.history.restore(state.search)
	app._select(state.selection)
	app._show_view(state.view)
	if state.view == app.CODE_VIEW:
		app.code_world.restore(state.get("code", {}))
	app.historical_tools.restore(state.get("historical", {}))
	app.graph.offset = Vector2(state.graph.x, state.graph.y)
	app.graph.zoom = state.graph.z
	app.graph._changed()
	explorer.slices.restore(state.slice)
	if state.highlight != app.selected_reference or state.trace != app.tracing or (had_focus and not state.highlight.is_empty()):
		if state.highlight.is_empty():
			app.refs.clear_highlight.emit()
		elif state.trace:
			app._trace(state.highlight, false)
		else:
			app._highlight(state.highlight, false)
	app.restore_focus(state.focus)
	restored_comparison = {"id": state.selection, "from": state.compare}
	if app.inspector.commit_id == state.selection:
		restore_parent()
	if state.view == 4 and not state.diff_to.is_empty() and (app.diff.from_field.text != state.diff_from or app.diff.to_field.text != state.diff_to):
		app.diff.open(state.diff_from, state.diff_to)
	restored_player = {"camera": state.camera, "timeline": state.timeline}
	if explorer.layout_choice.selected != state.layout or explorer.real_spacing != state.real or explorer.spacing != state.spacing:
		explorer.request_layout(state.layout, state.real, state.spacing)
	if not explorer.loading:
		restore_space()
	restoring = false

func restore_parent() -> void:
	if restored_comparison.get("id", "") == app.inspector.commit_id and not restored_comparison.is_empty():
		var from: String = restored_comparison.from
		if from.is_empty() and not app.inspector.parents.is_empty():
			from = app.inspector.parents[0]
		app.inspector.choose_parent(from)
		restored_comparison = {}

func restore_space() -> void:
	if restored_player.is_empty():
		return
	var explorer = app.spatial
	var player = explorer.player
	var data := restored_player
	restored_player = {}
	var timeline: Dictionary = data.timeline
	if not timeline.is_empty() and player.count_events() > 0:
		player.pause()
		if player.basis.selected != timeline.basis:
			player._switch_basis(timeline.basis)
		player.direction = timeline.direction
		player.reverse.set_pressed_no_signal(timeline.direction < 0)
		player.rate = timeline.rate
		player.future = timeline.future
		player.loop_start = timeline.loop_start
		player.loop_end = timeline.loop_end
		player.looping = timeline.looping
		player.clock = timeline.clock
		player.seek(timeline.cursor, false)
		player.slider.set_window(timeline.window.x, timeline.window.y - timeline.window.x)
	if not data.camera.is_empty():
		explorer.world.camera.restore_state(data.camera)
		explorer.camera_choice.select(int(explorer.world.camera.flight_mode))
		explorer._update_guide()
