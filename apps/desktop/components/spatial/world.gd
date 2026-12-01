extends SubViewportContainer

signal commit_picked(row: int, focus: bool, additive: bool)
signal hover_changed(row: int)
signal camera_taken_over
signal flight_capture_changed(active: bool)
signal activity_changed(active: bool)
signal aggregate_focused(count: int)
signal aggregate_inspected(description: String)
signal layout_ready(stats: Dictionary)
signal workspace_box(rect: Rect2, mode: String)
signal workspace_select(row: int, mode: String, focus: bool)
signal workspace_context(hit: Dictionary, point: Vector2)
signal workspace_inspect(row: int)
signal workspace_grab(row: int)
signal workspace_preview(delta: Vector3)
signal workspace_drop(delta: Vector3, canceled: bool)

const UI = preload("res://scripts/ui.gd")
const Camera = preload("res://components/spatial/camera.gd")
const Labels = preload("res://components/spatial/world_labels.gd")
const Picking = preload("res://components/spatial/picking.gd")
const Overlay = preload("res://components/spatial/workspace_overlay.gd")
const WorkspaceInput = preload("res://components/spatial/workspace_input.gd")
const Batches = preload("res://components/spatial/mesh_batches.gd")
const NodeShader = preload("res://components/spatial/nodes.gdshader")
const EdgeShader = preload("res://components/spatial/edges.gdshader")
const TEXTURE_WIDTH := 1024
const MAX_DETAIL_ROWS := 13000
const MAX_CACHED_CHUNKS := 132
const MAX_CROSSING_BATCHES := 10
const MAX_REF_MARKERS := 256
const BACKGROUND := Color("#0e1421")
const NO_POINT := Vector2(-1, -1)

var describe_row: Callable
var spatial_candidates: Callable
var workspace_edges: Callable
var edits := Overlay.new()
var edit_input := WorkspaceInput.new()
var viewport: SubViewport
var camera: Camera
var positions := PackedVector3Array()
var _chunks: Array = []
var _chunk_for_row := PackedInt32Array()
var _color_keys: Array[PackedInt32Array] = []
var _flags := PackedByteArray()
var _ref_rows := PackedInt32Array()
var _priority_rows := PackedInt32Array()
var _bounds := AABB()
var _node_material: ShaderMaterial
var _edge_material: ShaderMaterial
var _edge_near := -1.0
var _quad: QuadMesh
var _stage: Node3D
var _wired: Node3D
var _detail := {}
var _detail_visible := {}
var _crossing := {}
var _crossing_wanted := {}
var _pending_crossing := PackedInt32Array()
var _aggregate: MultiMeshInstance3D
var _priority: MultiMeshInstance3D
var _overview_rows := PackedInt32Array()
var _overview_ids := PackedInt32Array()
var _overview_lookup := {}
var _calendar: Dictionary = {}
var _cycle_point := NO_POINT
var _cycle_hit := {}
var _label_count := 0
var _coarse: Array[Dictionary] = []
var _representatives := PackedInt32Array()
var _pending := PackedInt32Array()
var _dirty := false
var _active := false
var _layout_started := 0
var _built_ms := 0.0
var _next_update := 0
var _labels := {}
var _label_font: Font
var _density := 6
var _node_size := 1.0
var _hover := -1
var _hover_group := -1
var _next_pick := 0
var _hover_point := NO_POINT
var _selected := -1
var _selection_phase := 1.0
var _pin_rows := PackedInt32Array()
var _mask := PackedByteArray()
var _marked := PackedInt32Array()
var _highlight_tween: Tween
var _highlight_amount := 0.0
var _hide_filter := false
var _ranks := PackedInt32Array()
var _cursor := -1
var _future_mode := 1
var _phase := 1.0
var _motion := 1.0
var _effects := true
var _follow_row := -1
var _last_follow := 0
var _following := false
var _drag_button := MOUSE_BUTTON_NONE
var _drag_anchor := Vector3.INF
var _press := Vector2.ZERO
var _dragging := false
var _double := false

func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(viewport)
	_stage = Node3D.new()
	viewport.add_child(_stage)
	_wired = Node3D.new()
	_stage.add_child(_wired)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = BACKGROUND
	_stage.add_child(environment)
	camera = Camera.new()
	_stage.add_child(camera)
	camera.moved.connect(_camera_moved)
	camera.manual_motion.connect(_manual_camera)
	camera.flight_capture_changed.connect(_flight_changed)
	camera.activity_changed.connect(func(_running: bool) -> void: _update_active())
	_quad = QuadMesh.new()
	_quad.size = Vector2.ONE
	_node_material = ShaderMaterial.new()
	_node_material.shader = NodeShader
	_edge_material = ShaderMaterial.new()
	_edge_material.shader = EdgeShader
	edits.initialize(self)
	_label_font = UI.font()
	_set_parameter("canvas_tone", BACKGROUND)
	_upload_masks()
	_upload_ranks()
	visibility_changed.connect(_sync_visibility)
	resized.connect(_resize_projection)
	mouse_exited.connect(_clear_hover)
	get_window().focus_exited.connect(_window_focus_lost)
	get_viewport().gui_focus_changed.connect(func(control: Control) -> void:
		if control is LineEdit or control is TextEdit:
			release_flight())
	_sync_visibility()
	_resize_projection()

func set_layout(data: Dictionary, preserve_camera := false) -> void:
	var start := Time.get_ticks_usec()
	edit_input.cancel(self)
	edits.clear(self)
	_clear_batches()
	positions = data.get("position", PackedVector3Array())
	_calendar = data.get("timeline", {}).get("committer", {})
	_cycle_hit.clear()
	_cycle_point = NO_POINT
	_chunks = data.get("chunks", [])
	_index_blocks()
	_bounds = data.get("bounds", AABB())
	_flags = data.get("markers", PackedByteArray())
	_ref_rows = data.get("references", PackedInt32Array())
	_color_keys.assign([data.get("lanes", PackedInt32Array()), data.get("authors", PackedInt32Array()),
		data.get("periods", PackedInt32Array()), data.get("regions", PackedInt32Array())])
	if _flags.size() != positions.size():
		_flags.resize(positions.size())
	if _mask.size() != positions.size():
		_mask = PackedByteArray()
	if _ranks.size() != positions.size():
		_ranks = PackedInt32Array()
		_cursor = -1
	_chunk_for_row.resize(positions.size())
	_chunk_for_row.fill(-1)
	for index in _chunks.size():
		for row: int in _chunks[index].rows:
			_chunk_for_row[row] = index
	_labels.clear()
	_clear_hover()
	_refresh_representatives()
	_upload_masks()
	_upload_ranks()
	camera.set_bounds(_bounds)
	if not preserve_camera:
		camera.fit(true)
	_layout_started = start if not positions.is_empty() else 0
	_built_ms = 0.0
	_next_update = 0
	_camera_moved()

func clear() -> void:
	if _highlight_tween:
		_highlight_tween.kill()
	_set_highlight_amount(0.0)
	release_flight()
	camera.stop_follow()
	_following = false
	_follow_row = -1
	_last_follow = 0
	_selected = -1
	_pin_rows.clear()
	_marked.clear()
	_mask.clear()
	_ranks.clear()
	_cursor = -1
	_set_hover(-1)
	_node_material.set_shader_parameter("selected_row", -1)
	edits.node_parameter("selected_row", -1)
	_update_markers()
	set_layout({})

func select_row(row: int) -> void:
	if _selected == row:
		return
	_selected = row
	_selection_phase = 0.0 if _effects and _motion > 0.0 and row >= 0 else 1.0
	_node_material.set_shader_parameter("selected_row", row)
	_node_material.set_shader_parameter("selection_phase", _selection_phase)
	edits.node_parameter("selected_row", row)
	edits.node_parameter("selection_phase", _selection_phase)
	_camera_moved()

func set_commit_markers(rows: PackedInt32Array) -> void:
	_pin_rows = rows.slice(0, 8)
	_update_markers()
	_camera_moved()

func group_rows(row: int) -> PackedInt32Array:
	if row < 0 or row >= _chunk_for_row.size() or _chunk_for_row[row] < 0:
		return PackedInt32Array()
	return _chunks[_chunk_for_row[row]].rows

func highlight(rows: PackedInt32Array) -> void:
	if rows.is_empty() and _marked.is_empty():
		return
	if _highlight_tween:
		_highlight_tween.kill()
	var target := 0.0 if rows.is_empty() else 1.0
	if not rows.is_empty():
		_marked = rows
		_upload_masks()
	if _motion <= 0.0 or not is_visible_in_tree() or is_equal_approx(_highlight_amount, target):
		_finish_highlight(target)
		return
	_highlight_tween = create_tween()
	_highlight_tween.tween_method(_set_highlight_amount, _highlight_amount, target, UI.TRANSITION * _motion)
	_highlight_tween.tween_callback(_finish_highlight.bind(target))

func _set_highlight_amount(value: float) -> void:
	_highlight_amount = value
	_set_parameter("highlight_amount", value)

func _finish_highlight(target: float) -> void:
	_set_highlight_amount(target)
	if target == 0.0:
		_marked = PackedInt32Array()
		_upload_masks()

func set_filter(mask: PackedByteArray, hide: bool) -> void:
	_mask = mask
	_hide_filter = hide
	_refresh_representatives()
	_set_parameter("hide_filtered", hide)
	_upload_masks()
	_camera_moved()

func set_time(cursor: int, ranks: PackedInt32Array, future_mode: int) -> void:
	# The timeline reuses the same packed array between seeks. Only a basis
	# change replaces the rank texture. Every seek updates a handful of uniforms.
	if not is_same(_ranks, ranks):
		_ranks = ranks
		_refresh_representatives()
		_upload_ranks()
		_camera_moved()
	if future_mode != _future_mode:
		_future_mode = clampi(future_mode, 0, 2)
		_set_parameter("future_mode", _future_mode)
	if _cursor != cursor:
		_cursor = cursor
		_set_parameter("cursor", _cursor)
		_set_parameter("playback_on", _is_timeline_partial())
		_phase = 0.0 if _effects and _motion > 0.0 and _is_timeline_partial() else 1.0
		_set_parameter("phase", _phase)
		if not _is_row_visible(_hover):
			_set_hover(-1)
		queue_redraw()
	_update_active()

func set_activity(row: int, enabled: bool) -> void:
	_follow_row = row
	if not enabled and _following:
		camera.stop_follow()
	_following = enabled and not camera.flight_mode
	_update_active()

func set_appearance(options: Dictionary) -> void:
	_node_size = clampf(options.get("node_size", _node_size), 0.5, 2.3)
	_node_material.set_shader_parameter("node_scale", _node_size)
	_node_material.set_shader_parameter("color_mode", clampi(options.get("color_mode", 0), 0, 3))
	_edge_material.set_shader_parameter("edge_width", clampf(options.get("line_width", 1.1), 0.7, 4.0))
	edits.node_parameter("node_scale", _node_size)
	edits.node_parameter("color_mode", clampi(options.get("color_mode", 0), 0, 3))
	edits.edge_parameter("edge_width", clampf(options.get("line_width", 1.1), 0.7, 4.0))
	_density = clampi(options.get("label_density", _density), 0, 14)
	_effects = options.get("effects", true)
	_motion = 0.0 if options.get("reduced_motion", false) else clampf(options.get("animation", 1.0), 0.0, 1.0)
	camera.motion_strength = _motion
	camera.zoom_speed = clampf(options.get("zoom_speed", 1.0), 0.2, 3.0)
	camera.inertia = clampf(options.get("inertia", 0.65), 0.0, 1.0)
	camera.sensitivity = clampf(options.get("sensitivity", 1.0), 0.15, 4.0)
	camera.speed_scale = clampf(options.get("flight_speed", camera.speed_scale), 0.08, 128.0)
	_set_parameter("effects", _effects)
	_camera_moved()

func set_camera_mode(free: bool) -> void:
	camera.set_flight(free)

func focus_row(row: int) -> void:
	if row < 0 or row >= positions.size():
		return
	_manual_camera()
	camera.focus(position_for_row(row), 14.0)

func fit() -> void:
	camera.fit()

func reset_camera() -> void:
	camera.fit(true)

func release_flight() -> bool:
	return is_instance_valid(camera) and camera.leave_flight_capture()

func _window_focus_lost() -> void:
	edit_input.cancel(self)
	release_flight()
	_drag_button = MOUSE_BUTTON_NONE
	_dragging = false
	_clear_hover()

func _flight_changed(active: bool) -> void:
	_clear_hover()
	queue_redraw()
	flight_capture_changed.emit(active)

func position_for_row(row: int) -> Vector3:
	return positions[row] + edits.offset(row) if row >= 0 and row < positions.size() else Vector3.ZERO

func screen_position_for_row(row: int) -> Vector2:
	if row < 0 or row >= positions.size():
		return NO_POINT
	return _project(position_for_row(row))

func pick_row(point: Vector2) -> int:
	var picked := _pick(point)
	return picked.row if picked.has("row") else -1

func box_rows(box: Rect2, limit: int) -> PackedInt32Array:
	return Picking.box_rows(self, box, limit) if box.has_area() else PackedInt32Array()

func apply_workspace(entries: Dictionary, fallback: int, restricted: bool) -> void:
	var changed := edits.internal != restricted
	edits.update(self, entries, fallback, restricted)
	_wired.visible = not restricted
	if changed:
		_camera_moved()
	queue_redraw()

func render_stats() -> Dictionary:
	var submitted := 0 if edits.internal else _priority_rows.size()
	var edges := edits.route_count
	var visible_priority := {}
	var visible_rows := 0
	var visible_edges := 0
	submitted += edits.rows.size()
	for row in edits.rows:
		if _is_row_visible(row) and screen_position_for_row(row) != NO_POINT:
			visible_priority[row] = true
	for edge in edits.edge_rows:
		if _is_row_visible(int(edge.x)) and (edge.y < 0 or _is_row_visible(int(edge.y))):
			visible_edges += 1
	for row in _priority_rows:
		if (edits.flags(row) & Overlay.DETACHED) == 0 and _is_row_visible(row) and screen_position_for_row(row) != NO_POINT:
			visible_priority[row] = true
	var detail := {} if edits.internal else _detail_visible
	for index in detail:
		if not _detail.has(index):
			continue
		var rows: PackedInt32Array = _detail[index].rows
		var ends: PackedVector2Array = _chunks[index].edge_rows
		submitted += rows.size()
		edges += ends.size()
		for row in rows:
			if not visible_priority.has(row) and _is_row_visible(row) and _project(positions[row]) != NO_POINT:
				visible_rows += 1
		for edge in ends:
			if _base_edge_visible(edge):
				visible_edges += 1
	for index in ({} if edits.internal else _crossing_wanted):
		if not _crossing.has(index) and not _detail.has(index):
			continue
		var ends: PackedVector2Array = _chunks[index].edge_rows
		edges += ends.size()
		for edge in ends:
			if _base_edge_visible(edge):
				visible_edges += 1
	var visible_groups := 0
	for i in (0 if edits.internal else _overview_rows.size()):
		if _is_row_visible(_overview_rows[i]) and _project(_chunks[_overview_ids[i]].center) != NO_POINT:
			visible_groups += 1
	return {"total": positions.size(), "submitted_nodes": submitted, "visible_nodes": visible_rows + visible_priority.size(),
		"labels": _label_count, "submitted_edges": edges, "visible_edge_candidates": visible_edges, "aggregates": visible_groups,
		"submitted_aggregates": 0 if edits.internal else _overview_rows.size(), "cached_chunks": _detail.size(),
		"crossing_batches": _crossing_wanted.size() - _pending_crossing.size(),
		"build_ms": _built_ms, "video_mem_bytes": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"draw_calls": viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)}

func _base_edge_visible(edge: Vector2) -> bool:
	var child := int(edge.x)
	var parent := int(edge.y)
	return _is_row_visible(child) and (edits.flags(child) & Overlay.DETACHED) == 0 and (
		parent < 0 or (_is_row_visible(parent) and (edits.flags(parent) & Overlay.DETACHED) == 0))

func _set_parameter(key: StringName, value: Variant) -> void:
	_node_material.set_shader_parameter(key, value)
	_edge_material.set_shader_parameter(key, value)
	edits.parameter(key, value)

func _upload_masks() -> void:
	var height := maxi(1, ceili(float(positions.size()) / TEXTURE_WIDTH))
	var bytes := PackedByteArray()
	bytes.resize(TEXTURE_WIDTH * height * 2)
	if not _mask.is_empty():
		for row in mini(_mask.size(), positions.size()):
			bytes[row * 2] = 0 if _mask[row] != 0 else 255
	for row in _marked:
		if row >= 0 and row < positions.size():
			bytes[row * 2 + 1] = 255
	var image := Image.create_from_data(TEXTURE_WIDTH, height, false, Image.FORMAT_RG8, bytes)
	_set_parameter("row_flags", ImageTexture.create_from_image(image))
	_set_parameter("highlight_active", not _marked.is_empty())

func _upload_ranks() -> void:
	var height := maxi(1, ceili(float(_ranks.size()) / TEXTURE_WIDTH))
	var bytes := _ranks.to_byte_array()
	bytes.resize(TEXTURE_WIDTH * height * 4)
	var image := Image.create_from_data(TEXTURE_WIDTH, height, false, Image.FORMAT_RGBA8, bytes)
	_set_parameter("event_ranks", ImageTexture.create_from_image(image))
	_set_parameter("cursor", _cursor)
	_set_parameter("playback_on", _is_timeline_partial())

func _is_timeline_partial() -> bool:
	return _cursor >= 0 and _cursor < _ranks.size()

func _update_markers() -> void:
	var m := PackedInt32Array([-1, -1, -1, -1, -1, -1, -1, -1])
	for i in _pin_rows.size():
		m[i] = _pin_rows[i]
	var a := Vector4i(m[0], m[1], m[2], m[3])
	var b := Vector4i(m[4], m[5], m[6], m[7])
	_node_material.set_shader_parameter("marked_a", a)
	_node_material.set_shader_parameter("marked_b", b)
	edits.node_parameter("marked_a", a)
	edits.node_parameter("marked_b", b)

func _clear_batches() -> void:
	for child in _wired.get_children():
		_wired.remove_child(child)
		child.queue_free()
	_detail.clear()
	_detail_visible.clear()
	_crossing.clear()
	_crossing_wanted.clear()
	_pending_crossing.clear()
	_aggregate = null
	_priority = null
	_priority_rows.clear()
	_overview_ids.clear()
	_overview_lookup.clear()
	_label_count = 0
	_overview_rows.clear()
	_pending.clear()

func _is_row_visible(row: int) -> bool:
	if row < 0 or row >= positions.size():
		return false
	if (edits.flags(row) & Overlay.HIDDEN) != 0:
		return false
	if _hide_filter and row < _mask.size() and _mask[row] == 0:
		return false
	return _cursor < 0 or _future_mode != 0 or row >= _ranks.size() or _ranks[row] < _cursor

func _project(point: Vector3) -> Vector2:
	var depth := (camera.position - point).dot(camera.basis.z)
	if depth < camera.near or depth > camera.far:
		return NO_POINT
	var projected := camera.unproject_position(point)
	return projected if Rect2(Vector2.ZERO, size).has_point(projected) else NO_POINT

func _camera_moved() -> void:
	if camera.near != _edge_near:
		_edge_near = camera.near
		_edge_material.set_shader_parameter("clip_near", _edge_near)
		edits.edge_parameter("clip_near", _edge_near)
	_dirty = true
	queue_redraw()
	_update_active()

func _resize_projection() -> void:
	_node_material.set_shader_parameter("target_pixels", size.max(Vector2.ONE))
	edits.node_parameter("target_pixels", size.max(Vector2.ONE))
	_camera_moved()

func _manual_camera() -> void:
	if _following:
		_following = false
		camera_taken_over.emit()
	_update_active()

func _sync_visibility() -> void:
	var active := is_visible_in_tree()
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if active else SubViewport.UPDATE_DISABLED
	if not active:
		edit_input.cancel(self)
		release_flight()
		camera.stop_follow()
		_clear_hover()
	_update_active()

func _update_active() -> void:
	if not is_instance_valid(camera):
		return
	var active := is_visible_in_tree() and (_dirty or not _pending.is_empty() or not _pending_crossing.is_empty()
		or _phase < 1.0 or _selection_phase < 1.0 or _follow_row >= 0 and _following or _hover_point != NO_POINT)
	set_process(active)
	active = active or is_visible_in_tree() and camera.is_processing()
	if active != _active:
		_active = active
		activity_changed.emit(active)

func _process(delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _dirty and now >= _next_update:
		_next_update = now + 36
		_dirty = false
		_update_lod()
	if not _pending.is_empty():
		_load_pending()
	elif not _pending_crossing.is_empty():
		_load_crossing()
	if _layout_started != 0 and _pending.is_empty() and _pending_crossing.is_empty() and not _dirty:
		_built_ms = (Time.get_ticks_usec() - _layout_started) / 1000.0
		_layout_started = 0
		layout_ready.emit(render_stats())
	if _phase < 1.0:
		_phase = minf(1.0, _phase + delta / lerpf(0.02, 0.19, _motion))
		_set_parameter("phase", _phase)
	if _selection_phase < 1.0:
		_selection_phase = minf(1.0, _selection_phase + delta / lerpf(0.02, 0.16, _motion))
		_node_material.set_shader_parameter("selection_phase", _selection_phase)
		edits.node_parameter("selection_phase", _selection_phase)
	if _hover_point != NO_POINT and now >= _next_pick:
		_update_hover(now, _hover_point)
	if _following and _follow_row >= 0 and _follow_row < positions.size() and now - _last_follow > 340:
		var point := position_for_row(_follow_row)
		var index := _chunk_for_row[_follow_row]
		var extent: float = _chunks[index].bounds.size.length() if index >= 0 else 36.0
		var range := clampf(extent * 0.13, 14.0, 72.0)
		_last_follow = now
		_follow_row = -1
		if point.distance_squared_to(camera.pivot) > range * range * 0.008:
			camera.follow(point, range)
	_update_active()

func _update_lod() -> void:
	if edits.internal:
		_pending.clear()
		_pending_crossing.clear()
		return
	if _chunks.is_empty():
		return
	_build_priority()
	var frustum := camera.get_frustum()
	var focal := size.y / maxf(0.01, 2.0 * tan(deg_to_rad(camera.fov * 0.5)))
	var forward := -camera.transform.basis.z
	var nearby: Array[Vector2] = []
	var groups := PackedInt32Array()
	for index in _visible_blocks(frustum, focal):
		var chunk: Dictionary = _chunks[index]
		var bounds: AABB = chunk.bounds
		var depth := maxf(1.0, camera.position.distance_to(bounds.get_center()))
		var margin := maxf(1.0, depth * 14.0 / maxf(1.0, focal))
		if not _in_frustum(bounds, frustum, margin):
			continue
		var extent := bounds.size
		var projected := Vector3(extent.x * sqrt(maxf(0.0, 1.0 - forward.x * forward.x)),
			extent.y * sqrt(maxf(0.0, 1.0 - forward.y * forward.y)),
			extent.z * sqrt(maxf(0.0, 1.0 - forward.z * forward.z)))
		var span := projected.length() * focal / depth
		var cutoff := 3.2 if _detail_visible.has(index) else 4.3
		if positions.size() > 150 and chunk.rows.size() > 7 and span < float(chunk.rows.size()) * cutoff:
			groups.append(index)
		else:
			nearby.append(Vector2(depth, index))
	nearby.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		return a.x < b.x or is_equal_approx(a.x, b.x) and a.y < b.y)
	var visible := {}
	var pending := PackedInt32Array()
	var used := 0
	for item in nearby:
		var index := int(item.y)
		var count: int = _chunks[index].rows.size()
		if used + count > MAX_DETAIL_ROWS or visible.size() >= MAX_CACHED_CHUNKS:
			groups.append(index)
			continue
		used += count
		visible[index] = true
		if not _detail.has(index):
			pending.append(index)
	_update_crossing(visible, frustum, focal)
	for index: int in _detail:
		var wanted := visible.has(index)
		var batch: Dictionary = _detail[index]
		batch.nodes.visible = wanted
		batch.edges.visible = wanted or _crossing_wanted.has(index)
		if batch.edges.visible:
			batch.last = Time.get_ticks_msec()
	_detail_visible = visible
	_pending = pending
	groups.sort()
	_build_overview(groups)

# Rust emits spatially adjacent leaf chunks consecutively. Cull whole runs
# before evaluating their individual screen-space LOD or crossing-edge budget.
func _index_blocks() -> void:
	_coarse.clear()
	for start in range(0, _chunks.size(), 32):
		var end := mini(start + 32, _chunks.size())
		var bounds: AABB = _chunks[start].bounds
		var edges: AABB = _chunks[start].get("edge_bounds", bounds)
		for i in range(start + 1, end):
			bounds = bounds.merge(_chunks[i].bounds)
			edges = edges.merge(_chunks[i].get("edge_bounds", _chunks[i].bounds))
		_coarse.append({"start": start, "end": end, "bounds": bounds, "edges": edges})

func _visible_blocks(planes: Array[Plane], focal: float, crossing := false) -> PackedInt32Array:
	var result := PackedInt32Array()
	for block in _coarse:
		var bounds: AABB = block.edges if crossing else block.bounds
		var depth := camera.position.distance_to(bounds.get_center()) + bounds.size.length() * 0.5
		var margin := 2.0 if crossing else maxf(1.0, depth * 14.0 / maxf(1.0, focal))
		if crossing and (bounds.position - camera.pivot).max(camera.pivot - bounds.end).max(Vector3.ZERO).length() >= camera.distance * 1.7:
			continue
		if _in_frustum(bounds, planes, margin):
			for i in range(block.start, block.end):
				result.append(i)
	return result

func _update_crossing(detail: Dictionary, planes: Array[Plane], focal: float) -> void:
	# Source nodes can be behind the camera when a real long edge crosses
	# the foreground. Reserve a small separate budget for those edge batches.
	var choices: Array[Vector2] = []
	if camera.distance < _bounds.size.length() * 0.55:
		for index in _visible_blocks(planes, focal, true):
			var chunk: Dictionary = _chunks[index]
			if detail.has(index) or chunk.edge_rows.is_empty() or not chunk.has("edge_bounds"):
				continue
			var bounds: AABB = chunk.edge_bounds
			var gap := (bounds.position - camera.pivot).max(camera.pivot - bounds.end).max(Vector3.ZERO).length()
			if gap < camera.distance * 1.7 and bounds.size.length() * focal > camera.distance * 22.0 and _in_frustum(bounds, planes, 2.0):
				choices.append(Vector2(gap, index))
	choices.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		return a.x < b.x or is_equal_approx(a.x, b.x) and a.y < b.y)
	_crossing_wanted.clear()
	_pending_crossing.clear()
	for i in mini(MAX_CROSSING_BATCHES, choices.size()):
		var index := int(choices[i].y)
		_crossing_wanted[index] = true
		if not _crossing.has(index) and not _detail.has(index):
			_pending_crossing.append(index)
	for index: int in _crossing.keys():
		if not _crossing_wanted.has(index) and not detail.has(index):
			_remove_batch(_crossing[index])
			_crossing.erase(index)

func _in_frustum(bounds: AABB, planes: Array[Plane], margin: float) -> bool:
	var center := bounds.get_center()
	var half := bounds.size * 0.5
	for plane in planes:
		var radius := plane.normal.abs().dot(half)
		if plane.distance_to(center) > radius + margin:
			return false
	return true

func _load_pending() -> void:
	var start := Time.get_ticks_usec()
	var count := 0
	while count < _pending.size():
		var index := _pending[count]
		var chunk: Dictionary = _chunks[index]
		var nodes := Batches.nodes(_quad, _node_material, chunk.bounds, chunk.rows, positions, _color_keys, _flags)
		var edges: MeshInstance3D
		if _crossing.has(index):
			edges = _crossing[index]
			_crossing.erase(index)
		else:
			edges = Batches.edges(_edge_material, chunk.edge_rows, chunk.edge_points)
			_wired.add_child(edges)
		_wired.add_child(nodes)
		_detail[index] = {"nodes": nodes, "edges": edges, "rows": chunk.rows, "last": Time.get_ticks_msec()}
		count += 1
		if Time.get_ticks_usec() - start > 2400:
			break
	_pending = _pending.slice(count)
	_trim_cache()

func _load_crossing() -> void:
	var index := _pending_crossing[0]
	_pending_crossing = _pending_crossing.slice(1)
	var chunk: Dictionary = _chunks[index]
	var edges := Batches.edges(_edge_material, chunk.edge_rows, chunk.edge_points)
	_wired.add_child(edges)
	_crossing[index] = edges

func _trim_cache() -> void:
	if _detail.size() <= MAX_CACHED_CHUNKS:
		return
	var unused: Array[Vector2] = []
	for index: int in _detail:
		if not _detail_visible.has(index):
			unused.append(Vector2(_detail[index].last, index))
	unused.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	for i in mini(unused.size(), _detail.size() - MAX_CACHED_CHUNKS):
		var index := int(unused[i].y)
		_remove_batch(_detail[index].nodes)
		if _crossing_wanted.has(index):
			_crossing[index] = _detail[index].edges
		else:
			_remove_batch(_detail[index].edges)
		_detail.erase(index)

func _build_overview(groups: PackedInt32Array) -> void:
	var representatives := PackedInt32Array()
	var retained := PackedInt32Array()
	var centers := PackedVector3Array()
	for index in groups:
		var chunk: Dictionary = _chunks[index]
		var row := _representatives[index]
		if row >= 0:
			representatives.append(row)
			retained.append(index)
			centers.append(chunk.center)
	if retained == _overview_ids and representatives == _overview_rows:
		return
	_remove_batch(_aggregate)
	_aggregate = null
	_overview_ids = retained
	_overview_lookup.clear()
	for i in retained.size():
		_overview_lookup[retained[i]] = representatives[i]
	_overview_rows = representatives
	if not representatives.is_empty():
		_aggregate = Batches.nodes(_quad, _node_material, _bounds, representatives, positions, _color_keys, _flags, centers)
		_wired.add_child(_aggregate)

func _refresh_representatives() -> void:
	_representatives.resize(_chunks.size())
	for index in _chunks.size():
		_representatives[index] = _representative(_chunks[index].rows)

func _representative(rows: PackedInt32Array) -> int:
	if rows.is_empty():
		return -1
	if _ranks.is_empty() and (_mask.is_empty() or not _hide_filter):
		return rows[0]
	var earlier := -1
	var rank := 2147483647
	for row in rows:
		if _hide_filter and row < _mask.size() and _mask[row] == 0:
			continue
		var candidate := _ranks[row] if row < _ranks.size() else row
		if candidate < rank:
			earlier = row
			rank = candidate
	return earlier

func _build_priority() -> void:
	var rows := PackedInt32Array()
	if _selected >= 0 and _selected < positions.size():
		rows.append(_selected)
	for row in _pin_rows:
		if row >= 0 and row < positions.size() and not rows.has(row):
			rows.append(row)
	for row in _ref_rows:
		if rows.size() >= MAX_REF_MARKERS:
			break
		if row >= 0 and row < positions.size() and not rows.has(row) and _project(positions[row]) != NO_POINT:
			rows.append(row)
	if rows == _priority_rows:
		return
	_remove_batch(_priority)
	_priority = null
	_priority_rows = rows
	if not rows.is_empty():
		_priority = Batches.nodes(_quad, _node_material, _bounds, rows, positions, _color_keys, _flags)
		_wired.add_child(_priority)

func _remove_batch(batch: Node3D) -> void:
	if is_instance_valid(batch):
		_wired.remove_child(batch)
		batch.queue_free()

func _pick(point: Vector2, cycle := false, current_only := false) -> Dictionary:
	var hits := Picking.hits(self, point, current_only)
	if hits.is_empty():
		return {}
	if cycle and _cycle_point.distance_squared_to(point) < 16.0:
		for i in hits.size():
			var key := "row" if hits[i].has("row") else "chunk"
			if _cycle_hit.get(key, -1) == hits[i].id:
				return hits[(i + 1) % hits.size()]
	return hits[0]

func _zoom_anchor(point: Vector2) -> Vector3:
	var hit := _pick(point)
	if hit.has("row"):
		return position_for_row(hit.row)
	if hit.has("chunk"):
		return _chunks[hit.chunk].center
	return camera.project_position(point, camera.distance)

func _expand_chunk(index: int) -> void:
	var chunk: Dictionary = _chunks[index]
	var bounds: AABB = chunk.bounds
	var proximity := clampf(bounds.size.length() * 0.22, 4.0, maxf(4.0, camera.distance * 0.46))
	_manual_camera()
	camera.focus(chunk.center, proximity)
	aggregate_focused.emit(chunk.rows.size())
	var text := UI.t("Spatial group · %d commits") % chunk.rows.size()
	if _calendar.has("ranks") and not chunk.rows.is_empty():
		var first := 9223372036854775807
		var last := -9223372036854775807
		for row: int in chunk.rows:
			var stamp: int = _calendar.times[_calendar.ranks[row]]
			first = mini(first, stamp)
			last = maxi(last, stamp)
		text += " · %s – %s UTC" % [_group_date(first), _group_date(last)]
	aggregate_inspected.emit(text)

func _group_date(timestamp: int) -> String:
	if timestamp < -62135596800 or timestamp > 253402300799:
		return "%d s" % timestamp
	return Time.get_date_string_from_unix_time(timestamp)

func _set_hover(row: int) -> void:
	if _hover == row:
		return
	_hover = row
	_node_material.set_shader_parameter("hovered_row", row)
	edits.node_parameter("hovered_row", row)
	hover_changed.emit(row)
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if not is_instance_valid(camera) or positions.is_empty() or camera.captured:
		return
	if event is InputEventMouseButton:
		if edit_input.button(self, event):
			accept_event()
		else:
			_pointer_button(event)
	elif event is InputEventMouseMotion:
		if edit_input.motion(self, event):
			accept_event()
		else:
			_pointer_motion(event)
	elif event is InputEventKey and event.pressed and not event.echo and not event.ctrl_pressed and not event.meta_pressed:
		if event.keycode == KEY_F:
			focus_row(_selected)
			accept_event()
		elif event.keycode == KEY_HOME:
			fit()
			accept_event()
		elif event.keycode == KEY_ENTER and camera.capture_flight():
			accept_event()

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and edit_input.cancel(self):
		get_viewport().set_input_as_handled()
		return
	if not is_instance_valid(camera) or not camera.captured:
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		release_flight()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		camera.look_by(event.relative)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			camera.zoom_by(0.8)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			camera.zoom_by(1.25)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_pick_at(size * 0.5, event)
		get_viewport().set_input_as_handled()

func _pointer_button(event: InputEventMouseButton) -> void:
	var button := event.button_index
	if event.pressed and (button == MOUSE_BUTTON_WHEEL_UP or button == MOUSE_BUTTON_WHEEL_DOWN):
		camera.zoom_by(0.80 if button == MOUSE_BUTTON_WHEEL_UP else 1.25, _zoom_anchor(event.position))
		accept_event()
		return
	if button not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		return
	if event.pressed:
		grab_focus()
		if camera.flight_mode and button == MOUSE_BUTTON_RIGHT:
			camera.capture_flight()
			accept_event()
			return
		_drag_button = button
		_press = event.position
		_dragging = false
		_double = event.double_click
	elif button == _drag_button:
		_drag_button = MOUSE_BUTTON_NONE
		if button == MOUSE_BUTTON_LEFT and not _dragging:
			_pick_at(event.position, event, _double)
		elif button == MOUSE_BUTTON_RIGHT and not _dragging:
			workspace_context.emit(_pick(event.position), event.position)
		_dragging = false
	accept_event()

func _pick_at(point: Vector2, event: InputEventMouseButton, focus := false, current_only := false) -> void:
	var result := _pick(point, event.alt_pressed, current_only)
	_cycle_point = point
	_cycle_hit = result
	if result.has("row"):
		var control := event.ctrl_pressed or event.meta_pressed
		if current_only and edit_input.tool == WorkspaceInput.SELECT and event.shift_pressed:
			workspace_select.emit(result.row, "remove" if control else "add", focus or event.double_click)
		else:
			commit_picked.emit(result.row, focus or event.double_click, control)
	elif result.has("chunk"):
		_expand_chunk(result.chunk)

func _pointer_motion(event: InputEventMouseMotion) -> void:
	if _drag_button != MOUSE_BUTTON_NONE and event.button_mask != 0:
		if not _dragging:
			_dragging = event.position.distance_squared_to(_press) > 18.0
			if _dragging:
				_drag_anchor = Vector3.INF
				var hit := _pick(_press)
				if hit.has("row"):
					_drag_anchor = position_for_row(hit.row)
				elif hit.has("chunk"):
					_drag_anchor = _chunks[hit.chunk].center
				elif _is_row_visible(_selected) and screen_position_for_row(_selected) != NO_POINT:
					_drag_anchor = position_for_row(_selected)
		if _dragging:
			_clear_hover()
			if _drag_button == MOUSE_BUTTON_MIDDLE or event.shift_pressed:
				camera.pan_by(event.relative)
			else:
				camera.look_by(event.relative, _drag_anchor)
		accept_event()
		return
	_drag_button = MOUSE_BUTTON_NONE
	var now := Time.get_ticks_msec()
	if now >= _next_pick:
		_update_hover(now, event.position)
	else:
		_hover_point = event.position
		_update_active()

func _update_hover(now: int, point: Vector2) -> void:
	_hover_point = NO_POINT
	_next_pick = now + 27
	var result := _pick(point)
	_set_hover(result.get("row", -1))
	_set_hover_group(result.get("chunk", -1))

func _clear_hover() -> void:
	_hover_point = NO_POINT
	_set_hover(-1)
	_set_hover_group(-1)

func _set_hover_group(index: int) -> void:
	if _hover_group != index:
		_hover_group = index
		queue_redraw()

func _draw() -> void:
	Labels.paint(self)
