extends Control

const UI = preload("res://scripts/ui.gd")
const World = preload("res://components/spatial/world.gd")
const Player = preload("res://components/spatial/player.gd")
const Slices = preload("res://components/spatial/slice_panel.gd")
const Local = preload("res://components/spatial/local_inspection.gd")
const Workspace = preload("res://components/spatial/workspace_model.gd")
const Workbench = preload("res://components/spatial/workbench.gd")
const Comparison = preload("res://components/spatial/comparison.gd")
const Overlay = preload("res://components/spatial/workspace_overlay.gd")
const COLORS := [Color("#38bdf8"), Color("#818cf8"), Color("#34d399"), Color("#c084fc"),
	Color("#22d3ee"), Color("#f472b6"), Color("#fbbf24")]

signal layout_requested(kind: int, real: bool, spacing: float)
signal slice_requested(criteria: Dictionary)
signal slice_changed(mask: PackedByteArray, hide: bool, overview: PackedVector2Array)
signal commit_picked(id: String)
signal locate_requested(id: String)
signal trace_requested(id: String)
signal compare_requested(from: String, to: String, index: int)
signal changes_requested(from: String, to: String)
signal browse_requested(id: String, path: PackedByteArray)
signal cinema_changed(enabled: bool)
signal spatial_ready(stats: Dictionary)
signal activity_changed(active: bool)
signal place_changed(label: String)
signal appearance_changed
signal related_requested(revision: String, direction: String)

var bridge: RepositoryBridge
var world: World
var player: Player
var slices: Slices
var local: Local
var workspace := Workspace.new()
var workbench: Workbench
var comparison: Comparison
var persist_workspace := true
var workspace_identity := ""
var pending_observation := {}
var workspace_drag_ids: Array = []
var workspace_drag_set := {}
var spread_positions := {}
var spread_pending := false
var workspace_source_rows := {}
var layout_data := {}
var session := {}
var first_layout := true
var selected := ""
var selected_row := -1
var focus_pending := -1
var compare_rows := PackedInt32Array()
var pins := PackedInt32Array()
var highlighted := PackedInt32Array()
var mask := PackedByteArray()
var slice_overview := PackedVector2Array()
var loading := false
var enabled := false
var cinematic := false
var layout_choice: OptionButton
var follow: CheckButton
var guide: Label
var message: Label
var settings: PopupMenu
var camera_choice: OptionButton
var dock_panel: PanelContainer
var compare_panel: PanelContainer
const DEFAULTS := {"color_mode": -1, "node_size": 1.0, "line_width": 1.15, "label_density": 7,
	"animation": 0.8, "sensitivity": 1.0, "effects": true, "reduced_motion": false, "flight_speed": 1.0,
	"zoom_speed": 1.0, "inertia": 0.65, "show_guide": true}
var options := DEFAULTS.duplicate()
var real_spacing := false
var spacing := 1.0
var overlay_moving := false

func _ready() -> void:
	clip_contents = true
	# Full-bleed 3D universe canvas fills 100% of the window edge-to-edge.
	world = World.new()
	world.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(world)
	world.describe_row = func(row: int) -> Dictionary: return bridge.graph_summary(row)
	world.spatial_candidates = func(origin: Vector3, ray: Vector3, far: float, margin: float, cone: float) -> PackedInt32Array:
		return bridge.spatial_candidates(origin, ray, far, margin, cone)
	world.workspace_edges = func(rows: PackedInt32Array, internal: bool) -> Dictionary:
		return bridge.workspace_edges(rows, internal)
	world.commit_picked.connect(_pick)
	world.workspace_box.connect(func(rect: Rect2, mode: String) -> void:
		workspace.select(ids_for_rows(world.box_rows(rect, Workspace.MAX_IDS)), mode))
	world.workspace_select.connect(func(row: int, mode: String, focus: bool) -> void:
		workspace.select([_workspace_id(row)], mode)
		if focus:
			focus_commit(row))
	world.workspace_context.connect(func(hit: Dictionary, point: Vector2) -> void: workbench.popup(hit, point))
	world.workspace_inspect.connect(inspect_row)
	world.workspace_grab.connect(_begin_workspace_drag)
	world.workspace_preview.connect(func(delta: Vector3) -> void:
		world.edits.set_drag(world, delta)
		_position_local())
	world.workspace_drop.connect(_end_workspace_drag)
	workspace.changed.connect(_workspace_changed)
	world.camera_taken_over.connect(func() -> void: follow.button_pressed = false)
	world.aggregate_focused.connect(func(count: int) -> void: message.text = UI.t("Expanded group of %d commits") % count)
	world.aggregate_inspected.connect(func(description: String) -> void: message.text = description)
	world.activity_changed.connect(func(active: bool) -> void:
		overlay_moving = active
		activity_changed.emit(active or player.playing))
	world.camera.moved.connect(_position_local)
	world.layout_ready.connect(func(stats: Dictionary) -> void: spatial_ready.emit(stats))
	world.resized.connect(_position_local)

	# Floating HUD guide pill positioned cleanly below top-left locate/focus pill.
	var top := UI.column(4)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 14
	top.offset_top = 108
	top.offset_right = -340
	guide = UI.label("", 11, UI.MUTED)
	guide.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	guide.add_theme_stylebox_override("normal", UI.glass_box(0.76, 8, 10, 4))
	guide.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(guide)
	message = UI.clip(UI.label("", 12, UI.ACCENT))
	message.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(message)
	add_child(top)

	local = Local.new()
	add_child(local)
	local.controls_requested.connect(changes_requested.emit)
	local.locate_requested.connect(locate_requested.emit)
	local.compare_requested.connect(compare_requested.emit)
	local.browse_requested.connect(browse_requested.emit)
	local.change_pinned.connect(func(id: String, base: String, raw: PackedByteArray) -> void:
		if workspace.pin_change(id, base, raw):
			message.text = UI.t("File change pinned to the current workspace."))
	local.changes_extracted.connect(_extract_changes)

	comparison = Comparison.new()
	compare_panel = UI.island(UI.margin(comparison, 14, 12, 14, 12), 14, 0, 0, 0.94)
	add_child(compare_panel)
	compare_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	compare_panel.offset_left = 16
	compare_panel.offset_top = 64
	compare_panel.offset_right = -340
	compare_panel.offset_bottom = -56
	compare_panel.hide()
	comparison.visibility_changed.connect(func() -> void: compare_panel.visible = comparison.visible)

	# Sculptural floating bottom glass command & timeline dock.
	var dock_body := UI.column(6)
	var toolbar := HFlowContainer.new()
	toolbar.add_theme_constant_override("h_separation", 4)
	toolbar.add_theme_constant_override("v_separation", 4)
	var modes := UI.row(3)
	modes.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toolbar.add_child(modes)
	layout_choice = OptionButton.new()
	for label in ["Temporal River", "Branch Tree", "Galaxy"]:
		layout_choice.add_item(UI.t(label))
	layout_choice.item_selected.connect(func(index: int) -> void: request_layout(index, real_spacing, spacing))
	modes.add_child(layout_choice)
	camera_choice = OptionButton.new()
	camera_choice.add_item(UI.t("Orbit"))
	camera_choice.add_item(UI.t("Free flight"))
	camera_choice.item_selected.connect(func(index: int) -> void:
		follow.button_pressed = false
		world.set_camera_mode(index == 1)
		_update_guide())
	modes.add_child(camera_choice)
	modes.add_child(UI.icon_button("focus", UI.t("Focus selected commit"), focus_selected))
	modes.add_child(UI.icon_button("fit", UI.t("Fit view"), fit_workspace))
	modes.add_child(UI.icon_button("reset", UI.t("Reset camera"), func() -> void: world.reset_camera()))
	var sep := UI.margin(VSeparator.new(), 2, 5, 2, 5)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toolbar.add_child(sep)
	workbench = Workbench.new()
	workbench.explorer = self
	workbench.model = workspace
	workbench.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	workbench.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toolbar.add_child(workbench)
	var end_tools := UI.row(2)
	end_tools.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	end_tools.add_child(UI.icon_button("inspect", UI.t("Inspect selected commit in space"), func() -> void: local.toggle(); _position_local()))
	end_tools.add_child(UI.icon_button("filters", UI.t("History slice and activity"), func() -> void: slices.open_panel()))
	var more := MenuButton.new()
	more.icon = UI.icon("more")
	more.tooltip_text = UI.t("Explorer settings")
	more.custom_minimum_size = Vector2(UI.BUTTON_HEIGHT, UI.BUTTON_HEIGHT)
	settings = more.get_popup()
	more.about_to_popup.connect(_fill_settings)
	settings.id_pressed.connect(_action)
	end_tools.add_child(more)
	toolbar.add_child(end_tools)
	dock_body.add_child(toolbar)
	dock_body.add_child(UI.line())

	follow = CheckButton.new()
	follow.text = UI.t("Auto camera")
	follow.toggled.connect(func(active: bool) -> void: world.set_activity(player.current_row(), active))
	player = Player.new()
	player.camera_toggle = follow
	dock_body.add_child(player)
	player.resolve_row = func(id: String) -> int: return bridge.locate(id).y
	player.playing_changed.connect(func(active: bool) -> void: activity_changed.emit(active or overlay_moving))
	player.changed.connect(func(cursor: int, ranks: PackedInt32Array, future: int, row: int) -> void:
		world.set_time(cursor, ranks, future)
		world.set_activity(row, follow.button_pressed))

	dock_panel = UI.island(dock_body, 14, 12, 8, 0.88)
	dock_panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	dock_panel.offset_left = 14
	dock_panel.offset_right = -340
	dock_panel.offset_bottom = -52
	dock_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(dock_panel)

	slices = Slices.new()
	add_child(slices)
	slices.viewport_counts = world.render_stats
	slices.requested.connect(slice_requested.emit)
	slices.display_changed.connect(func(hide: bool) -> void:
		world.set_filter(mask, hide)
		slices.refresh_viewport_count()
		slice_changed.emit(mask, hide, slice_overview))
	_apply_appearance()
	_update_guide()

func set_floating_insets(right_margin: float) -> void:
	var right_edge := -right_margin
	if is_instance_valid(dock_panel):
		dock_panel.offset_right = right_edge
	if is_instance_valid(compare_panel):
		compare_panel.offset_right = right_edge

func refresh_theme() -> void:
	if is_instance_valid(world):
		world.refresh_theme()
	if is_instance_valid(player) and is_instance_valid(player.slider):
		player.slider.queue_redraw()
	if is_instance_valid(guide):
		guide.add_theme_stylebox_override("normal", UI.glass_box(0.76, 8, 10, 4))
	if is_instance_valid(message):
		message.add_theme_color_override("font_color", UI.ACCENT)

func activate(active: bool) -> void:
	enabled = active
	if not active:
		workbench.finish_spread(false)
		world.edit_input.cancel(world)
		world.release_flight()
		player.pause()
		follow.button_pressed = false
		set_cinema(false)
	elif layout_data.is_empty() and not loading and session.get("count", 0) > 0:
		request_layout(layout_choice.selected, real_spacing, spacing)

func set_snapshot(snapshot: Dictionary, continued: bool) -> void:
	session = snapshot
	if not continued:
		player.set_search_rows(PackedInt32Array())
		player.set_filter_extent({})
		player.set_selection(-1)
		player.install({}, [], 0)
		slices.reset(snapshot.get("refs", []))
		focus_pending = -1
		selected_row = -1
		selected = ""
		pins.clear()
		compare_rows.clear()
		highlighted.clear()
		mask.clear()
		slice_overview.clear()
		world.clear()
		local.reset()
		comparison.reset()
		workspace_source_rows.clear()
		_clear_workspace_projection()
		workspace_identity = ""
		var git_directory: PackedByteArray = snapshot.get("git_directory_key", PackedByteArray())
		if persist_workspace and not git_directory.is_empty():
			workspace_identity = "%s\n%s" % [Marshalls.raw_to_base64(git_directory), snapshot.format]
		workspace.load_repository(workspace_identity)
		pending_observation = workspace.observation()
		_apply_saved_layout(pending_observation)
		follow.button_pressed = false
		first_layout = true
	else:
		mask.clear()
		slice_overview.clear()
		world.set_filter(mask, slices.hide_filtered)
		if slices.has_criteria():
			slice_requested.emit(slices.criteria)
	loading = false
	layout_data = {}
	message.text = ""
	if enabled and session.get("count", 0) > 0:
		request_layout(layout_choice.selected, real_spacing, spacing)

func request_layout(kind: int, real: bool, new_spacing: float) -> void:
	workbench.finish_spread(false)
	world.edit_input.cancel(world)
	layout_choice.select(kind)
	real_spacing = real
	spacing = new_spacing
	_apply_appearance()
	_update_guide()
	if session.get("count", 0) == 0:
		return
	loading = true
	message.text = UI.t("Building spatial layout…")
	layout_requested.emit(kind, real, spacing)

func install_layout(data: Dictionary) -> void:
	loading = false
	layout_data = data
	var old_point := world.position_for_row(selected_row)
	var can_transition := selected_row >= 0 and selected_row < world.positions.size()
	world.set_layout(data, not first_layout)
	var key := "%d/%d/%.3f" % [layout_choice.selected, int(real_spacing and layout_choice.selected == 0), spacing]
	workspace.set_layout(key)
	_update_workspace_visuals()
	if first_layout:
		if selected_row >= 0 and world.positions.size() > 150:
			world.focus_row(selected_row)
		first_layout = false
	elif can_transition and old_point != world.position_for_row(selected_row):
		world.focus_row(selected_row)
	world.select_row(selected_row)
	world.highlight(highlighted)
	world.set_filter(mask, slices.hide_filtered)
	_update_markers()
	# A layout change keeps the row mapping and its playback clock, loop and window.
	if player.count_events() != world.positions.size():
		player.install(data.timeline, session.get("refs", []), session.get("missing", 0))
	else:
		player._emit_cursor()
	if focus_pending >= 0:
		world.focus_row(focus_pending)
		focus_pending = -1
	message.text = ""
	_apply_saved_observation()
	_position_local()

func layout_error(text: String) -> void:
	loading = false
	message.text = text

func set_selection(id: String, row: int) -> void:
	var former := selected
	if id != selected:
		local.set_selection(id)
	selected = id
	selected_row = row
	if not id.is_empty() and workspace.is_visible(id) and (workspace.selection.is_empty() or (
			workspace.selection.size() == 1 and workspace.selection.has(former) and not workspace.selection.has(id))):
		workspace.select([id])
	player.set_selection(row)
	world.select_row(row if workspace.is_visible(id) and workspace.selection.has(id) else -1)
	_position_local()

func highlight(rows: PackedInt32Array) -> void:
	highlighted = rows
	world.highlight(rows)

func focus_commit(row: int) -> void:
	if row < 0:
		return
	if layout_data.is_empty():
		focus_pending = row
	else:
		world.focus_row(row)
	place_changed.emit(UI.t("Focus selected commit"))

func focus_selected() -> void:
	focus_commit(selected_row)

func _pick(row: int, focus: bool, additive: bool) -> void:
	var id := _workspace_id(row)
	workspace.select([id], "toggle" if additive else "replace")
	if not additive:
		commit_picked.emit(id)
	if focus:
		focus_commit(row)

func _update_markers() -> void:
	var rows := compare_rows.duplicate()
	for row: int in pins:
		if not rows.has(row):
			rows.append(row)
	world.set_commit_markers(rows)

func set_cinema(active: bool) -> void:
	if cinematic != active:
		cinematic = active
		cinema_changed.emit(active)

func install_slice(data: Dictionary) -> void:
	mask = data.mask
	slice_overview = data.overview_marks
	world.set_filter(mask, slices.hide_filtered)
	player.set_filter_extent(data if not mask.is_empty() else {})
	slice_changed.emit(mask, slices.hide_filtered, slice_overview)
	slices.show_stats(data)

func _position_local() -> void:
	if not is_instance_valid(local) or not local.expanded:
		return
	var point := world.screen_position_for_row(selected_row)
	local.place(point, world.size)

func _update_guide() -> void:
	if not is_instance_valid(guide):
		return
	var arrangement: String = ["Parent-first time axis and topology lanes", "Topological depth and radial first-parent tracks",
		"Author regions sized by commit count"][layout_choice.selected]
	if layout_choice.selected == 0 and real_spacing:
		arrangement = "Original committer time spacing. Clock order can cross parent edges."
	var input := "Drag to orbit · middle-drag to pan · wheel to zoom"
	if camera_choice.selected == 1:
		input = "Right-click to capture · WASD / Q E · Shift faster / Alt slower · Esc releases"
	if is_instance_valid(workbench):
		match world.edit_input.tool:
			1: input = "Click or box-select · Ctrl toggles · Shift adds · middle-drag pans"
			2: input = "Drag commits · Shift moves precisely · Esc cancels · middle-drag pans"
			3: input = "Click a commit to inspect · right-click for actions"
	var color: String = ["Topology lanes", "Author identities", "Committer periods", "Layout regions"][_color_mode()]
	guide.text = UI.t(input)
	layout_choice.tooltip_text = "%s\n%s" % [UI.t(arrangement), UI.t(color)]
	guide.tooltip_text = "%s\n%s\n%s\n%s" % [UI.t(arrangement), UI.t(input),
		UI.t("Color") + " · " + UI.t(color), UI.t("HEAD, branch and tag markers identify current reference targets.")]
	guide.tooltip_text += "\n" + UI.t("Alt-click to cycle overlapping commits.")

func _fill_settings() -> void:
	settings.clear()
	settings.add_item(UI.t("Pin or unpin selected commit"), 1)
	settings.set_item_disabled(settings.item_count - 1, selected_row < 0)
	settings.add_item(UI.t("Compare selected pair"), 2)
	settings.set_item_disabled(settings.item_count - 1, compare_rows.size() != 2)
	settings.add_item(UI.t("Trace ancestry"), 3)
	settings.set_item_disabled(settings.item_count - 1, selected_row < 0)
	settings.add_check_item(UI.t("Cinema view"), 4)
	settings.set_item_checked(settings.item_count - 1, cinematic)
	settings.add_separator()
	settings.add_check_item(UI.t("Real time spacing (River)"), 5)
	settings.set_item_checked(settings.item_count - 1, real_spacing)
	settings.set_item_disabled(settings.item_count - 1, layout_choice.selected != 0)
	settings.add_separator(UI.t("Color"))
	settings.add_radio_check_item(UI.t("Layout default"), 14)
	settings.set_item_checked(settings.item_count - 1, options.color_mode == -1)
	for i in 4:
		settings.add_radio_check_item(UI.t(["Topology lanes", "Author identities", "Committer periods", "Layout regions"][i]), 10 + i)
		settings.set_item_checked(settings.item_count - 1, options.color_mode == i)
	settings.add_item(UI.t("Display and camera settings…"), 20)
	settings.add_item(UI.t("Layout and color legend…"), 21)

func _action(id: int) -> void:
	match id:
		1:
			workspace.set_pins([selected], not workspace.is_pinned(selected))
		2:
			if compare_rows.size() == 2:
				compare_requested.emit(bridge.graph_id(compare_rows[0]), bridge.graph_id(compare_rows[1]), -1)
		3: trace_requested.emit(selected)
		4: set_cinema(not cinematic)
		5: request_layout(layout_choice.selected, not real_spacing, spacing)
		20: _appearance_dialog()
		21: _legend_dialog()
		_:
			if id >= 10 and id <= 14:
				options.color_mode = id - 10 if id < 14 else -1
				_apply_appearance()
				_update_guide()

func _color_mode() -> int:
	var mode: int = options.color_mode
	return mode if mode >= 0 else (0 if layout_choice.selected == 0 else 3)

func _apply_appearance() -> void:
	var applied := options.duplicate()
	applied.color_mode = _color_mode()
	world.set_appearance(applied)
	guide.visible = options.show_guide
	appearance_changed.emit()

func ids_for_rows(rows: PackedInt32Array) -> Array:
	var ids: Array = []
	for row in rows:
		var id := _workspace_id(row)
		if not id.is_empty():
			ids.append(id)
	return ids

func _workspace_id(row: int) -> String:
	if not is_instance_valid(bridge) or row < 0:
		return ""
	var id := bridge.graph_id(row)
	if not id.is_empty() and workspace_source_rows.size() < 80000:
		workspace_source_rows[id] = row
	return id

func _resolve_workspace_row(id: String) -> int:
	if workspace_source_rows.has(id):
		return workspace_source_rows[id]
	if not is_instance_valid(bridge):
		return -1
	var row := bridge.locate(id).y
	if row >= 0 and workspace_source_rows.size() < 80000:
		workspace_source_rows[id] = row
	return row

func _workspace_changed(_ids: Array, _redraw_all: bool) -> void:
	workbench.refresh()
	_update_workspace_visuals()

func _update_workspace_visuals() -> void:
	if world.positions.is_empty() or not is_instance_valid(bridge):
		return
	var fallback := workspace.default_visibility()
	var internal := fallback == Overlay.HIDDEN
	var research := not workspace.active_name.is_empty()
	var colors := {}
	for group: Dictionary in workspace.groups.values():
		var tint: Color = group.color
		var code := (roundi(tint.r * 255.0) << 16) | (roundi(tint.g * 255.0) << 8) | roundi(tint.b * 255.0)
		for id: String in group.ids:
			colors[id] = code
	var entries := {}
	var selection_rows := PackedInt32Array()
	pins.clear()
	for id: String in workspace.render_ids():
		var row := _resolve_workspace_row(id)
		if row < 0 or row >= world.positions.size():
			continue
		var visible_now := workspace.is_visible(id)
		var flags := (Overlay.DIMMED if workspace.is_dimmed(id) else 0) if visible_now else Overlay.HIDDEN
		if workspace.selection.has(id):
			if workspace.selection.size() > 1:
				flags |= Overlay.SELECTED
			if selection_rows.size() <= 2:
				selection_rows.append(row)
		if workspace.is_pinned(id) or workspace.markers.has(id):
			flags |= Overlay.PINNED
			if pins.size() < 6:
				pins.append(row)
		var point: Vector3 = spread_positions.get(id, workspace.offset(id))
		if research and workspace.members.has(id):
			point += _workbench_point(id) - world.positions[row]
		if workspace_drag_set.has(id):
			flags |= Overlay.DRAGGED
		if visible_now and (internal or not point.is_zero_approx() or (flags & Overlay.DRAGGED) != 0):
			flags |= Overlay.DETACHED
		var color: int = colors.get(id, 0)
		if flags != fallback or color != 0:
			entries[row] = [flags, point, color]
	compare_rows = selection_rows if workspace.selection.size() == 2 else PackedInt32Array()
	world.apply_workspace(entries, fallback, internal)
	world.select_row(selected_row if workspace.is_visible(selected) and workspace.selection.has(selected) else -1)
	if world._pin_rows != pins:
		world.set_commit_markers(pins)
	if world.edits.limited:
		message.text = UI.t("Only the first 32,768 affected parent links are drawn.")

func _workbench_point(id: String) -> Vector3:
	var slot := workspace.member_slot(id)
	# A square spiral gives each new member a distinct local position without
	# shifting existing members or changing the canonical session row.
	if slot <= 0:
		return Vector3.ZERO
	var ring := ceili((sqrt(float(slot + 1)) - 1.0) * 0.5)
	var run := ring * 2
	var side := (slot - (run - 1) * (run - 1)) / run
	var along := (slot - (run - 1) * (run - 1)) % run - ring
	var p := [Vector2i(ring, along), Vector2i(-along, ring), Vector2i(-ring, -along), Vector2i(along, -ring)][side] as Vector2i
	return Vector3(p.x * 2.0, p.y * 1.5, float((p.x + p.y) % 3) * 0.9)

func _begin_workspace_drag(row: int) -> void:
	var id := _workspace_id(row)
	if not workspace.selection.has(id):
		_pick(row, false, false)
	workspace_drag_ids = []
	workspace_drag_set = {}
	for item: String in workspace.selection:
		if not workspace.is_pinned(item) and workspace.is_visible(item):
			workspace_drag_ids.append(item)
			workspace_drag_set[item] = true
	_update_workspace_visuals()

func _end_workspace_drag(delta: Vector3, canceled: bool) -> void:
	var ids := workspace_drag_ids
	workspace_drag_ids = []
	workspace_drag_set = {}
	world.edits.set_drag(world, Vector3.ZERO)
	if canceled or not workspace.move(ids, delta):
		_update_workspace_visuals()

func selected_positions() -> Dictionary:
	var points := {}
	for id: String in workspace.selection:
		var row := _resolve_workspace_row(id)
		if row >= 0 and row < world.positions.size() and workspace.is_visible(id):
			points[id] = world.position_for_row(row)
	return points

func preview_spread(offsets: Dictionary) -> void:
	spread_positions = offsets
	if not spread_pending:
		spread_pending = true
		_update_spread.call_deferred()

func _update_spread() -> void:
	spread_pending = false
	_update_workspace_visuals()
	_position_local()

func inspect_row(row: int) -> void:
	var id := _workspace_id(row)
	if id != selected:
		commit_picked.emit(id)
	if not local.expanded:
		local.toggle()
	_position_local()

func install_related(data: Dictionary) -> void:
	workspace.select(data.ids)
	message.text = UI.t("Selection limited to 10,000 loaded commits.") if data.limited else ""

func select_time_range(first: String, last: String) -> void:
	var pattern := RegEx.create_from_string("^\\d{4}-\\d{2}-\\d{2}$")
	if pattern.search(first) == null or pattern.search(last) == null or first > last:
		message.text = UI.t("Use two ordered dates in YYYY-MM-DD format.")
		return
	var order: Dictionary = layout_data.get("timeline", {}).get("committer", {})
	if order.is_empty():
		return
	var times: PackedInt64Array = order.times
	var start := times.bsearch(Time.get_unix_time_from_datetime_string(first + "T00:00:00"))
	var stop := times.bsearch(Time.get_unix_time_from_datetime_string(last + "T23:59:59"), false)
	var rows: PackedInt32Array = order.rows.slice(start, mini(stop, start + Workspace.MAX_IDS))
	workspace.select(ids_for_rows(rows))
	message.text = UI.t("Selection limited to 10,000 loaded commits.") if stop - start > Workspace.MAX_IDS else ""

func _clear_workspace_projection() -> void:
	workspace_drag_ids = []
	workspace_drag_set = {}
	spread_positions = {}

func change_workspace(name: String, close_current := false) -> void:
	if name == workspace.active_name and not close_current:
		return
	remember_workspace()
	_clear_workspace_projection()
	if (workspace.close_workspace() if close_current else workspace.switch_workspace(name)):
		workspace_switched()

func workspace_switched() -> void:
	workbench.finish_spread(false)
	workbench.close_inventory()
	world.edit_input.cancel(world)
	_clear_workspace_projection()
	world.release_flight()
	follow.button_pressed = false
	comparison.reset()
	workbench.compare_from = ""
	bridge.cancel_query("related")
	_update_workspace_visuals()
	pending_observation = workspace.observation()
	var obs := pending_observation
	if obs.is_empty():
		fit_workspace()
	else:
		_apply_saved_layout(obs)
		if not loading:
			_apply_saved_observation()
	var chosen: Array = workspace.selection.keys()
	if chosen.is_empty():
		chosen = workspace.members.keys()
	if not chosen.is_empty():
		commit_picked.emit(chosen[0])

func fit_workspace() -> void:
	if workspace.active_name.is_empty():
		world.fit()
		return
	var center := Vector3.ZERO
	var points: Array[Vector3] = []
	for row in world.edits.rows:
		var p := world.position_for_row(row)
		center += p
		points.append(p)
	center /= maxf(1.0, points.size())
	var extent := 6.0
	for point in points:
		extent = maxf(extent, point.distance_to(center))
	world.camera.focus(center, extent * 2.4, false)

func remember_workspace() -> void:
	if not layout_data.is_empty():
		workspace.set_observation({"layout": layout_choice.selected, "real": real_spacing, "spacing": spacing,
			"camera": world.camera.capture_state(), "slice": slices.capture(), "cursor": player.cursor,
			"basis": player.basis.selected})

func save_workspace() -> void:
	remember_workspace()
	var result := workspace.save_repository()
	message.text = UI.t("Exploration saved locally.") if result == OK else UI.t("Could not save exploration (%d).") % result

func restore_workspace() -> void:
	if workspace_identity.is_empty():
		return
	_clear_workspace_projection()
	var result := workspace.load_repository(workspace_identity, true)
	if result == OK:
		workspace_switched()
		message.text = UI.t("Saved exploration restored.")
	else:
		message.text = UI.t("Could not restore exploration (%d).") % result

func _apply_saved_layout(state: Dictionary) -> void:
	if state.is_empty():
		return
	var kind_value: Variant = state.get("layout")
	var real_value: Variant = state.get("real")
	var spacing_value: Variant = state.get("spacing")
	var kind := clampi(kind_value, 0, 2) if kind_value is int else layout_choice.selected
	var real: bool = real_value if real_value is bool else real_spacing
	var saved_spacing := clampf(spacing_value, 0.35, 3.0) if spacing_value is float and is_finite(spacing_value) else spacing
	if not layout_data.is_empty() and (layout_choice.selected != kind or real_spacing != real or spacing != saved_spacing):
		request_layout(kind, real, saved_spacing)
	else:
		layout_choice.select(kind)
		real_spacing = real
		spacing = saved_spacing

func _apply_saved_observation() -> void:
	var state := pending_observation
	pending_observation = {}
	if state.is_empty():
		return
	var camera_state: Variant = state.get("camera")
	if (camera_state is Dictionary and camera_state.get("pivot") is Vector3 and camera_state.get("distance") is float
			and camera_state.get("heading") is float and camera_state.get("pitch") is float and camera_state.get("flight") is bool):
		world.camera.restore_state(camera_state)
		camera_choice.select(int(world.camera.flight_mode))
	if state.get("slice") is Dictionary and state.slice.get("criteria") is Dictionary and state.slice.get("hide") is bool:
		slices.restore(state.slice)
	if player.count_events() > 0:
		var basis: Variant = state.get("basis")
		var clock := clampi(basis, 0, 2) if basis is int else player.basis.selected
		player.pause()
		if player.basis.selected != clock:
			player._switch_basis(clock)
		if state.get("cursor") is int:
			player.seek(state.cursor, false)

func _extract_changes(id: String, base: String) -> void:
	if workspace.active_name.is_empty():
		workbench.extract([id], true, {"id": id, "base": base})
		return
	workspace.add_change_structure(id, base)
	workspace.add_members([id])
	message.text = UI.t("Change structure added to the workspace.")

func open_change_structure(id: String, base: String, path := PackedByteArray()) -> void:
	commit_picked.emit(id)
	local.restore_comparison(base, path)
	_position_local()

func _legend_dialog() -> void:
	var dialog := AcceptDialog.new()
	dialog.title = UI.t("Layout and color legend")
	var body := UI.column(5)
	body.custom_minimum_size.x = 400
	dialog.add_child(body)
	for text: String in guide.tooltip_text.split("\n"):
		body.add_child(UI.wrap(UI.label(text, 13, UI.MUTED)))
	body.add_child(UI.wrap(UI.label(UI.t("Lines show recorded parent links. Dashed lines end at unavailable parents."), 13, UI.MUTED)))
	body.add_child(UI.wrap(UI.label(UI.t("Coral ring · HEAD    Green ring · Branch    Gold diamond · Tag"), 13, UI.MUTED)))
	body.add_child(UI.wrap(UI.label(UI.t("The seven colors repeat across groups."), 12, UI.QUIET)))
	if layout_choice.selected == 2 and not layout_data.is_empty():
		body.add_child(UI.line())
		body.add_child(UI.label(UI.t("Largest author regions (%d total)") % layout_data.region_count, 13))
		for entry: Dictionary in layout_data.legend_groups:
			var row := UI.row()
			var summary := bridge.graph_summary(entry.row)
			var mode := _color_mode()
			if mode == 1 or mode == 3:
				var index: int = entry.region if mode == 3 else layout_data.authors[entry.row]
				row.add_child(UI.label("●", 13, COLORS[posmod(index, COLORS.size())]))
			var name := UI.clip(UI.label("%s  ·  %d" % [summary.get("author", ""), entry.count], 13))
			name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(name)
			row.add_child(UI.button(UI.t("Locate"), func() -> void:
				dialog.queue_free()
				locate_requested.emit(summary.id)))
			body.add_child(row)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered()

func _appearance_dialog() -> void:
	var dialog := AcceptDialog.new()
	dialog.title = UI.t("Display and camera settings")
	var fields := UI.column(5)
	fields.custom_minimum_size.x = 348
	dialog.add_child(fields)
	for field: Array in [
		["Node size", "node_size", 0.5, 2.3, 0.05], ["Edge width", "line_width", 0.7, 4.0, 0.05],
		["Label density", "label_density", 0.0, 14.0, 1.0], ["Layout spacing", "spacing", 0.35, 3.0, 0.05],
		["Animation strength", "animation", 0.0, 1.0, 0.05], ["Camera sensitivity", "sensitivity", 0.15, 4.0, 0.05],
		["Flight speed", "flight_speed", 0.1, 8.0, 0.1], ["Zoom speed", "zoom_speed", 0.2, 3.0, 0.05],
		["Camera inertia", "inertia", 0.0, 1.0, 0.05],
	]:
		var setting := UI.row()
		setting.add_child(UI.label(UI.t(field[0]), 13))
		setting.add_child(UI.spring())
		var spin := SpinBox.new()
		spin.min_value = field[2]
		spin.max_value = field[3]
		spin.step = field[4]
		spin.value = spacing if field[1] == "spacing" else options[field[1]]
		spin.value_changed.connect(func(value: float) -> void:
			if field[1] == "spacing":
				request_layout(layout_choice.selected, real_spacing, value)
			else:
				options[field[1]] = int(value) if field[1] == "label_density" else value
				_apply_appearance())
		setting.add_child(spin)
		fields.add_child(setting)
	for pair: Array in [["Motion effects", "effects"], ["Reduced motion", "reduced_motion"], ["Show control guide", "show_guide"]]:
		var choice := CheckButton.new()
		choice.text = UI.t(pair[0])
		choice.set_pressed_no_signal(options[pair[1]])
		choice.toggled.connect(func(active: bool) -> void:
			options[pair[1]] = active
			_apply_appearance())
		fields.add_child(choice)
	fields.add_child(UI.button(UI.t("Restore defaults"), func() -> void:
		options = DEFAULTS.duplicate()
		_apply_appearance()
		if spacing != 1.0:
			request_layout(layout_choice.selected, real_spacing, 1.0)
		dialog.queue_free()))
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered()
