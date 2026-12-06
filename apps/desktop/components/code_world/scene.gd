extends SubViewportContainer

const Camera = preload("res://components/spatial/camera.gd")
const Blocks = preload("res://components/code_world/blocks.gd")
const Palette = preload("res://components/code_world/palette.gd")
const Ground = preload("res://components/code_world/district.gdshader")
const UI = preload("res://scripts/ui.gd")
const SIDE_OFFSET := 53.0

signal picked(item: Dictionary, additive: bool, activate: bool)
signal boxed(keys: Dictionary, additive: bool)
signal hovered(item: Dictionary)
signal transition_finished
signal up_requested

var camera: Camera
var blocks := Blocks.new()
var viewport: SubViewport
var grounds: Array[MeshInstance3D] = []
var _env: Environment
var _ground_materials: Array[ShaderMaterial] = []
var tool := "select"
var hover_item := {}
var selection := {}
var pair := false
var labels: Array[Dictionary] = []
var label_count := 0
var label_budget := 10
var pressed_at := Vector2.INF
var dragging := false
var boxing := false
var additive_box := false
var marquee := Rect2()
var animation: Tween
var analysis := {}
var color_dim := false
var font := UI.font()
var label_background: StyleBoxFlat

func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	custom_minimum_size = Vector2(50, 80)
	label_background = UI.box(Color(UI.FLOAT, 0.92), Color(UI.LINE_STRONG, 0.85), 5, 0)
	label_background.shadow_color = UI.SHADOW
	label_background.shadow_size = 6
	label_background.shadow_offset = Vector2(0, 2)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.gui_disable_input = true
	viewport.handle_input_locally = false
	add_child(viewport)
	var stage := Node3D.new()
	viewport.add_child(stage)
	var environment := WorldEnvironment.new()
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = UI.BG
	environment.environment = _env
	stage.add_child(environment)
	for i in 2:
		var plane := MeshInstance3D.new()
		var slab := PlaneMesh.new()
		slab.size = Vector2(99, 99)
		var material := ShaderMaterial.new()
		material.shader = Ground
		slab.material = material
		plane.mesh = slab
		plane.position.y = -0.07
		stage.add_child(plane)
		grounds.append(plane)
		_ground_materials.append(material)
	refresh_theme()
	blocks.initialize(stage)
	camera = Camera.new()
	stage.add_child(camera)
	camera.heading = 0.46
	camera.pitch = 0.79
	camera.moved.connect(queue_redraw)
	get_window().focus_exited.connect(_release)
	mouse_exited.connect(func() -> void: _hover({}))
	visibility_changed.connect(_sync_visibility)
	set_pair(false)
	_sync_visibility()

func refresh_theme() -> void:
	if _env != null:
		_env.background_color = UI.BG
	var base := UI.BG.lerp(UI.SURFACE, 0.55)
	var grid := UI.LINE_STRONG.lerp(UI.SURFACE, 0.30)
	for mat: ShaderMaterial in _ground_materials:
		mat.set_shader_parameter("base_color", Vector3(base.r, base.g, base.b))
		mat.set_shader_parameter("grid_color", Vector3(grid.r, grid.g, grid.b))
		mat.set_shader_parameter("border_color", Vector3(UI.ACCENT.r, UI.ACCENT.g, UI.ACCENT.b))
	label_background = UI.glass_box(0.92, 6, 0, 0)
	queue_redraw()

func set_pair(enabled: bool) -> void:
	pair = enabled
	grounds[0].position.x = -SIDE_OFFSET if pair else 0.0
	grounds[1].position.x = SIDE_OFFSET
	grounds[1].visible = pair
	var half_width := 103.0 if pair else 50.0
	camera.set_bounds(AABB(Vector3(-half_width, 0, -50), Vector3(half_width * 2, 10, 100)))

func _sync_visibility() -> void:
	if not viewport:
		return
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if is_visible_in_tree() else SubViewport.UPDATE_DISABLED
	if not is_visible_in_tree():
		_release()

func _release() -> void:
	camera.leave_flight_capture()
	pressed_at = Vector2.INF
	dragging = false
	boxing = false
	queue_redraw()

func clear() -> void:
	if animation:
		animation.kill()
	animation = null
	_release()
	camera.stop_follow()
	blocks.clear()
	selection.clear()
	labels.clear()
	_hover({})
	queue_redraw()

func display(data: Dictionary, options: Dictionary, selected: Dictionary, animate: bool) -> void:
	if animation:
		animation.kill()
	animation = null
	selection = selected
	color_dim = options.focus == "dim"
	_hover({})
	labels.clear()
	var records: Array[Dictionary] = []
	var compare: bool = data.get("comparison", false)
	var overlay := _scoped_analysis(data)
	var no_analysis := {}
	var colors: Dictionary = overlay.get("colors", {})
	var sides: Array = ["old", "new"] if pair else ["combined"]
	for entry: Dictionary in data.get("entries", []):
		var status: String = entry.get("status", "unchanged")
		var key := Palette.key(entry.path)
		if (options.changed_only and status == "unchanged") or (options.focus == "isolate" and not selection.has(key)):
			continue
		for side: String in sides:
			var removed: bool = String(entry.get("id", "")).is_empty()
			var old: bool = side == "old" or (side == "combined" and removed)
			if (side == "old" and not entry.get("old_here", true)) or (side == "new" and not entry.get("new_here", true)):
				continue
			if (side == "new" and removed) or (old and String(entry.get("old_id", "")).is_empty()):
				continue
			var gone: bool = not compare and removed
			if gone and not animate:
				continue
			var kind: String = entry.get("old_kind" if old else "kind", "blob")
			var actual_path: PackedByteArray = entry.get("old_path", entry.path) if old else entry.path
			if actual_path.is_empty():
				actual_path = entry.path
			var label: String = entry.get("old_label", "") if old else entry.get("label", "")
			if label.is_empty():
				label = entry.label if actual_path == entry.path else Palette.display_path(actual_path).get_file()
			if not _matches(entry, actual_path, label, old, options):
				continue
			var dimensions: Vector3 = entry.extent
			if old:
				dimensions.y = maxf(0.05, float(entry.get("old_height", dimensions.y)))
			var origin: Vector3 = entry.position
			if pair:
				origin.x += -SIDE_OFFSET if old else SIDE_OFFSET
			var box := AABB(origin - Vector3(dimensions.x, 0, dimensions.z) * 0.5, dimensions)
			var base_tint := Palette.color_for(kind, label)
			var change: Color = Palette.STATUS.get(status, base_tint)
			if compare:
				base_tint = change if status != "unchanged" else base_tint.darkened(0.42)
			var analysis_key := key if actual_path == entry.path else Palette.key(actual_path)
			if not old and overlay.get("filter", false) and not overlay.get("pending", false) and not colors.has(analysis_key):
				continue
			var tint := Blocks.tint(base_tint, analysis_key, no_analysis if old else overlay, selection.has(key), color_dim)
			var old_path: PackedByteArray = entry.get("old_path", entry.path)
			var old_key := Palette.key(old_path) if not old_path.is_empty() else key
			var record := {"key": side + key, "old_key": side + old_key, "identity": key, "entry": entry,
				"box": box, "tint": tint, "change_tint": change, "status": status, "old": old,
				"kind": kind, "label": label, "path": actual_path, "side": side, "gone": gone,
				"analysis_key": analysis_key, "base_tint": base_tint}
			records.append(record)
			if Palette.is_dir(kind) or records.size() <= 32:
				labels.append(record)
	labels.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var dir_a := Palette.is_dir(a.kind)
		var dir_b := Palette.is_dir(b.kind)
		if dir_a != dir_b:
			return dir_a
		return a.box.size.y > b.box.size.y)
	blocks.apply(records, animate)
	if animate and not blocks.animation.is_empty():
		animation = create_tween()
		animation.tween_method(_step_animation, 0.0, 1.0, 0.35).set_trans(Tween.TRANS_SINE)
		animation.tween_callback(transition_finished.emit)
	else:
		queue_redraw()

func _scoped_analysis(data: Dictionary) -> Dictionary:
	if analysis.get("enabled", false) and analysis.get("commit") == data.get("commit") and \
			analysis.get("directory") == data.get("directory") and analysis.get("offset") == data.get("offset"):
		return analysis
	return {}

func recolor(data: Dictionary, overlay: Dictionary) -> bool:
	var previous := _scoped_analysis(data)
	analysis = overlay
	var next := _scoped_analysis(data)
	if previous.get("filter", false) or next.get("filter", false):
		return false
	# The normal transition will repaint using the newly installed overlay.
	if not animation or not animation.is_running():
		blocks.recolor(next, selection, color_dim)
	return true

func _step_animation(weight: float) -> void:
	blocks.interpolate(weight)
	queue_redraw()

func _matches(entry: Dictionary, path: PackedByteArray, label: String, old: bool, options: Dictionary) -> bool:
	var display: String = entry.get("path_label", label) if path == entry.path else Palette.display_path(path)
	if not String(options.query).is_empty() and display.findn(options.query) < 0:
		return false
	if not String(options.extension).is_empty() and label.get_extension().to_lower() != options.extension:
		return false
	var bytes: int = entry.get("old_size" if old else "size", -1)
	return (options.min_bytes < 0 or bytes >= options.min_bytes) and (options.max_bytes < 0 or (bytes >= 0 and bytes <= options.max_bytes))

func fit(animate := true) -> void:
	camera.leave_flight_capture()
	if camera.flight_mode:
		camera.set_flight(false)
	var bounds: AABB = grounds[0].mesh.get_aabb()
	bounds.position += grounds[0].position
	if pair:
		var other := grounds[1].mesh.get_aabb()
		other.position += grounds[1].position
		bounds = bounds.merge(other)
	for cell: Dictionary in blocks.cells.values():
		bounds = bounds.merge(cell.bounds)
	var pivot := bounds.get_center()
	var aspect := maxf(0.1, size.x / maxf(size.y, 1))
	var tan_y := tan(deg_to_rad(camera.fov * 0.5))
	var tan_x := tan_y * aspect
	var axes := Basis.from_euler(Vector3(-camera.pitch, camera.heading, 0))
	var range_value := 12.0
	for i in 8:
		var p := axes.transposed() * (bounds.get_endpoint(i) - pivot)
		# Perspective is set by each corner's own depth, including the nearest one.
		range_value = maxf(range_value, p.z + maxf(absf(p.x) / tan_x, absf(p.y) / tan_y) * 1.09)
	camera.focus(pivot, range_value, animate)

func focus(item: Dictionary, animate := true) -> void:
	if item.is_empty():
		return
	var box: AABB = item.current
	camera.focus(box.get_center(), maxf(9, box.size.length() * 2.1), animate)

func _hover(item: Dictionary) -> void:
	if hover_item.get("key", "") == item.get("key", ""):
		return
	hover_item = item
	hovered.emit(item)
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if not camera:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			_release()
			accept_event()
		elif event.keycode == KEY_BACKSPACE:
			up_requested.emit()
			accept_event()
	elif event is InputEventMouseButton:
		_button(event)
	elif event is InputEventMouseMotion:
		_motion(event)

func _button(event: InputEventMouseButton) -> void:
	if event.pressed:
		grab_focus()
	match event.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			if event.pressed:
				var item := blocks.pick(camera, event.position)
				var anchor: Vector3 = item.current.get_center() if not item.is_empty() else Vector3.INF
				camera.zoom_by(0.85 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.85, anchor)
		MOUSE_BUTTON_RIGHT:
			if event.pressed and camera.flight_mode:
				camera.capture_flight()
		MOUSE_BUTTON_LEFT:
			if camera.captured:
				return
			if event.pressed:
				pressed_at = event.position
				additive_box = event.ctrl_pressed or event.meta_pressed
				boxing = tool == "box" or event.shift_pressed
				dragging = false
				marquee = Rect2(pressed_at, Vector2.ZERO)
				if event.double_click:
					pressed_at = Vector2.INF
					picked.emit(blocks.pick(camera, event.position), false, true)
			elif pressed_at.is_finite():
				if boxing and dragging:
					boxed.emit(blocks.box_keys(camera, marquee), additive_box)
				elif not dragging:
					picked.emit(blocks.pick(camera, event.position), event.ctrl_pressed or event.meta_pressed, false)
				pressed_at = Vector2.INF
				boxing = false
				dragging = false
				queue_redraw()
	accept_event()

func _motion(event: InputEventMouseMotion) -> void:
	if camera.captured:
		camera.look_by(event.relative)
	elif event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
		camera.pan_by(event.relative)
	elif event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		camera.look_by(event.relative)
	elif pressed_at.is_finite() and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		dragging = dragging or pressed_at.distance_to(event.position) > 4.0
		if dragging and boxing:
			marquee = Rect2(pressed_at, event.position - pressed_at).abs()
			queue_redraw()
		elif dragging:
			camera.look_by(event.relative)
	else:
		_hover(blocks.pick(camera, event.position))

func _draw() -> void:
	if not is_instance_valid(camera):
		return
	if boxing and dragging:
		draw_rect(marquee, Color(UI.BLUE, 0.14))
		draw_rect(marquee, UI.BLUE, false, 1)
	var used: Array[Rect2] = []
	if not hover_item.is_empty():
		_label(hover_item, used)
	for item: Dictionary in blocks.items.values():
		if selection.has(item.identity) and used.size() < label_budget:
			_label(item, used)
	for item: Dictionary in labels:
		if used.size() >= label_budget:
			break
		_label(item, used)
	label_count = used.size()

func _label(item: Dictionary, used: Array[Rect2]) -> void:
	var box: AABB = item.current
	var point := box.get_center() + Vector3.UP * box.size.y * 0.5
	if not camera.is_position_in_frustum(point):
		return
	var at := camera.unproject_position(point)
	var title := String(item.label).left(28)
	var width := minf(172, font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 22)
	var rect := Rect2(at - Vector2(width * 0.5, 30), Vector2(width, 20))
	if not Rect2(Vector2(6, 6), size - Vector2(12, 12)).encloses(rect):
		return
	for previous in used:
		if previous.grow(10).intersects(rect):
			return
	used.append(rect)
	var accent: Color = item.get("base_tint", UI.ACCENT)
	var pin_bottom := Vector2(clampf(at.x, rect.position.x + 6.0, rect.end.x - 6.0), rect.end.y)
	draw_line(at, pin_bottom, Color(accent, 0.55), 1.0, true)
	draw_circle(at, 2.2, accent, true, -1.0, true)
	draw_style_box(label_background, rect)
	draw_circle(rect.position + Vector2(8.5, 10.0), 3.0, accent, true, -1.0, true)
	draw_string(font, rect.position + Vector2(15, 14), title, HORIZONTAL_ALIGNMENT_LEFT, width - 20, 11, UI.TEXT)

func stats() -> Dictionary:
	var projected := 0
	var faces_visible := 0
	var directories := 0
	for item: Dictionary in blocks.items.values():
		var box: AABB = item.current
		var roof := box.get_center() + Vector3.UP * box.size.y * 0.5
		if not camera.is_position_in_frustum(roof):
			continue
		projected += 1
		var nearest := blocks.pick(camera, camera.unproject_position(roof))
		if nearest.get("key") == item.key:
			faces_visible += 1
			if Palette.is_dir(item.kind):
				directories += 1
	return {"drawn": blocks.items.size(), "projected": projected, "visible_roofs": faces_visible,
		"visible_files": faces_visible - directories, "visible_directories": directories,
		"batches": blocks.cells.size(), "aggregate_objects": 0, "labels": label_count,
		"transform_uploads": blocks.upload_count}
