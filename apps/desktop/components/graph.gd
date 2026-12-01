extends Control

const UI = preload("res://scripts/ui.gd")
const ROW := 39.0
const LANE := 25.0
const INSET := Vector2(29.0, 27.0)
const MAP_SIZE := Vector2(108, 133)

signal commit_picked(id: String)
signal camera_changed(offset: Vector2, zoom: float)
signal first_paint(duration_us: int)

var bridge: RepositoryBridge
var count := 0
var lanes := 0
var marks := PackedVector2Array()
var map_texture: ImageTexture
var zoom := 1.0
var offset := Vector2.ZERO
var selected := -1
var hovered := -1
var drag := false
var dragged := false
var press := Vector2.ZERO
var label_hits: Dictionary[int, Array] = {}
var marked := PackedByteArray()
var slice_mask := PackedByteArray()
var slice_marks := PackedVector2Array()
var hide_filtered := false
var window := {}
var window_key := Vector3i(-1, -1, -1)
var font: Font
var mono: Font
var ref_badge := UI.box(UI.RAISED, UI.LINE, 4, 0)
var map_frame := UI.box(UI.SURFACE, UI.LINE, 5, 0)
var paint_pending := false

func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	clip_contents = true
	font = UI.font()
	mono = UI.font(true)
	resized.connect(func() -> void: label_hits.clear(); queue_redraw())
	mouse_exited.connect(func() -> void:
		hovered = -1
		queue_redraw())

func set_snapshot(data: Dictionary, keep_camera: bool) -> void:
	label_hits.clear()
	drag = false
	count = data.get("count", 0)
	lanes = data.get("lanes", 0)
	marks = bridge.graph_marks() if count > 0 else PackedVector2Array()
	slice_mask.clear()
	slice_marks.clear()
	_prepare_map()
	window_key = Vector3i(-1, -1, -1)
	window.clear()
	if not keep_camera:
		selected = -1
		marked.clear()
		offset = Vector2.ZERO
		zoom = 1.0
	paint_pending = count > 0
	queue_redraw()

func select_row(row: int) -> void:
	selected = row
	queue_redraw()

func highlight(rows: PackedInt32Array) -> void:
	marked.clear()
	if not rows.is_empty():
		marked.resize(count)
		for row in rows:
			if row >= 0 and row < count:
				marked[row] = 1
	queue_redraw()

func set_slice(mask: PackedByteArray, hide: bool, overview := PackedVector2Array()) -> void:
	slice_mask = mask
	slice_marks = overview
	hide_filtered = hide
	_prepare_map()
	queue_redraw()

func _excluded(row: int) -> bool:
	return row >= 0 and row < slice_mask.size() and slice_mask[row] == 0

func locate(position: Vector2i) -> void:
	if position.y < 0:
		return
	zoom = maxf(zoom, 0.88)
	offset.y = clampf((float(position.y) * ROW) - size.y / zoom * 0.33, 0, count * ROW)
	offset.x = maxf(0.0, float(position.x) * LANE - size.x / zoom * 0.33)
	_changed()

func fit() -> void:
	zoom = minf(1.0, minf((size.y - 40.0) / maxf(count * ROW, 1.0),
		(size.x - 65.0) / maxf(lanes * LANE, 1.0)))
	zoom = maxf(0.000001, zoom)
	offset = Vector2.ZERO
	_changed()

func reset_camera() -> void:
	zoom = 1.0
	offset = Vector2.ZERO
	_changed()

func _changed() -> void:
	label_hits.clear()
	offset.x = clampf(offset.x, -INSET.x / zoom * 0.4, maxf(0.0, lanes * LANE - size.x * 0.2))
	offset.y = clampf(offset.y, -INSET.y / zoom * 0.5, maxf(0.0, count * ROW - size.y / zoom * 0.18))
	camera_changed.emit(offset, zoom)
	queue_redraw()

func _point(lane: float, row: float) -> Vector2:
	return INSET + (Vector2(lane * LANE, row * ROW) - offset) * zoom

func _map_rect() -> Rect2:
	return Rect2(size - MAP_SIZE - Vector2(14, 14), MAP_SIZE)

func _map_visible() -> bool:
	return count >= 18 and size.x >= 350 and size.y >= 200

func _draw() -> void:
	label_hits.clear()
	if font == null:
		return
	var start := Time.get_ticks_usec()
	draw_rect(Rect2(Vector2.ZERO, size), UI.BG)
	if count == 0:
		return
	if zoom < 0.085:
		_draw_overview()
	else:
		_draw_detail()
	_draw_map()
	if paint_pending:
		paint_pending = false
		first_paint.emit.call_deferred(Time.get_ticks_usec() - start)

func _draw_overview() -> void:
	if slice_mask.is_empty():
		_paint_marks(marks, false)
	else:
		if not hide_filtered:
			_paint_marks(marks, true)
		_paint_marks(slice_marks, false)

func _paint_marks(visible_marks: PackedVector2Array, dim: bool) -> void:
	for mark in visible_marks:
		var point := _point(mark.x, mark.y)
		if Rect2(-Vector2.ONE * 5.0, size + Vector2.ONE * 10.0).has_point(point):
			var color: Color = UI.LANES[int(mark.x) % UI.LANES.size()]
			draw_rect(Rect2(point, Vector2(clampf(LANE * zoom, 2.0, 7.0), 2.0)), color.darkened(0.76 if dim else 0.18))

func _draw_detail() -> void:
	var first := maxi(0, int(floor(offset.y / ROW)) - 1)
	var last := mini(count, maxi(first, int(ceil((offset.y + size.y / zoom) / ROW)) + 1))
	var detail := zoom >= 0.72
	var key := Vector3i(first, last, int(detail))
	if key != window_key:
		window = bridge.graph_window(first, last, detail)
		window_key = key
	var nodes: PackedInt32Array = window.get("nodes", PackedInt32Array())
	var edges: PackedInt32Array = window.get("edges", PackedInt32Array())
	var labels: Array = window.get("labels", [])
	var narrow_edge := minf(150.0, size.x * 0.30)
	var last_lane_x := 0.0
	for i in range(1, nodes.size(), 2):
		last_lane_x = maxf(last_lane_x, _point(nodes[i], 0).x)
	var plot_width := clampf(last_lane_x + 24.0, narrow_edge, size.x * 0.45)
	if detail:
		for row in range(first, last):
			var y := _point(0, row).y
			if row == selected or row == hovered:
				draw_rect(Rect2(1.0, y - ROW * zoom * 0.46, size.x - 2.0, ROW * zoom * 0.92),
					UI.SURFACE.lerp(UI.ACCENT, 0.11) if row == selected else UI.SURFACE)
				if row == selected:
					draw_rect(Rect2(0, y - ROW * zoom * 0.34, 3, ROW * zoom * 0.68), UI.ACCENT)
			else:
				draw_line(Vector2(0.0, y + ROW * zoom * 0.5), Vector2(size.x, y + ROW * zoom * 0.5),
					Color(UI.LINE, 0.36))
		draw_line(Vector2(plot_width, 0), Vector2(plot_width, size.y), UI.LINE)
	var polylines := {}
	for i in range(0, edges.size(), 5):
		var boundary := edges[i + 4] == 1
		var excluded := _excluded(edges[i]) or (not boundary and _excluded(edges[i + 2]))
		if hide_filtered and excluded:
			continue
		var source := _point(edges[i + 1], edges[i])
		var target := _point(edges[i + 3], edges[i + 2])
		if maxf(source.x, target.x) < -6.0 or minf(source.x, target.x) > size.x + 6.0:
			continue
		var active := not excluded and (edges[i] == selected or (not boundary and edges[i + 2] == selected) or edges[i] == hovered)
		var dim := excluded or (not marked.is_empty() and not _marked(edges[i]))
		var color: Color = UI.LANES[edges[i + 3] % UI.LANES.size()]
		if boundary:
			draw_dashed_line(source, source.lerp(target, 0.45), UI.QUIET.darkened(0.5) if dim else UI.QUIET, 1.4, 4.0, true, true)
			continue
		var elbow := Vector2(target.x, minf(source.y + ROW * zoom * 0.74, target.y))
		# Multiline batches share lane colors and emphasis. Godot receives no per-commit nodes.
		var style := Vector2i(edges[i + 3] % UI.LANES.size(), 2 if active else (0 if dim else 1))
		if not polylines.has(style):
			polylines[style] = Array([], TYPE_VECTOR2, "", null)
		var points: Array[Vector2] = polylines[style]
		points.append(source)
		points.append(elbow)
		points.append(elbow)
		points.append(target)
		if active and target.y >= 0.0 and target.y <= size.y:
			draw_colored_polygon(PackedVector2Array([target + Vector2(-3, -9), target + Vector2(3, -9), target + Vector2(0, -5)]), color)
	for style: Vector2i in polylines:
		var color: Color = UI.LANES[style.x]
		color.a = [0.16, 0.72, 1.0][style.y]
		draw_multiline(PackedVector2Array(polylines[style]), color,
			2.6 if style.y == 2 else clampf(zoom * 1.65, 1.0, 2.2), true)
	for i in range(0, nodes.size(), 2):
		var row := nodes[i]
		var excluded := _excluded(row)
		if hide_filtered and excluded:
			continue
		var lane := nodes[i + 1]
		var point := _point(lane, row)
		if point.x < -12.0 or point.x > size.x + 12.0:
			continue
		var color: Color = UI.LANES[lane % UI.LANES.size()]
		if excluded or (not marked.is_empty() and not _marked(row)):
			color.a = 0.25
		var radius := clampf(zoom * 4.7, 1.4, 7.0)
		draw_circle(point, radius + 1.6, UI.BG, true, -1.0, true)
		draw_circle(point, radius, color, true, -1.0, true)
		if row == selected or row == hovered:
			draw_arc(point, radius + 4.2, 0.0, TAU, 28, UI.TEXT if row == selected else color, 1.3, true)
	if zoom > 0.34:
		_draw_labels(labels, plot_width, detail)

func _draw_labels(labels: Array, left: float, detail: bool) -> void:
	var text_x := left + 14.0
	for item: Dictionary in labels:
		var excluded := _excluded(item.row)
		if excluded and hide_filtered:
			continue
		var tint := 0.34 if excluded else 1.0
		var y := _point(0, item.row).y
		if y < -8.0 or y > size.y + 8.0:
			continue
		var refs: PackedStringArray = item.get("refs", PackedStringArray())
		var tag_x := text_x
		var regions: Array[Rect2] = []
		for ref in refs:
			var short := ref.left(23)
			var width := minf(font.get_string_size(short, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 13.0, 155.0)
			var badge := Rect2(tag_x, y - 10.0, width, 20.0)
			regions.append(badge)
			draw_style_box(ref_badge, badge)
			draw_string(font, Vector2(tag_x + 6.0, y + 4.0), short, HORIZONTAL_ALIGNMENT_LEFT, width - 8.0, 11, Color(UI.ACCENT, tint))
			tag_x += width + 5.0
			if tag_x > size.x - 105:
				break
		if not detail:
			if not regions.is_empty():
				label_hits[int(item.row)] = regions
			continue
		var title: String = item.get("title", "")
		if title.is_empty():
			title = UI.t("Commit")
		var show_date := zoom >= 0.95 and size.x > 665.0
		var date_width := 100.0 if show_date else 20.0
		var room := size.x - tag_x - date_width - 12.0
		if room > 30.0:
			regions.append(Rect2(tag_x, y - 11.0, room, 19.0))
			draw_string(font, Vector2(tag_x, y + 4.5), title, HORIZONTAL_ALIGNMENT_LEFT, room, 14, Color(UI.TEXT, tint))
		if zoom >= 1.16 and ROW * zoom > 42.0 and room > 75.0:
			regions.append(Rect2(tag_x, y + 8.0, room, 14.0))
			draw_string(font, Vector2(tag_x, y + 19.0), item.get("author", ""), HORIZONTAL_ALIGNMENT_LEFT, room, 11, Color(UI.MUTED, tint))
		if show_date:
			regions.append(Rect2(size.x - 98.0, y - 9.0, 90.0, 16.0))
			var when := UI.date(item.get("when", 0)).left(10)
			draw_string(mono, Vector2(size.x - 98.0, y + 4.0), when, HORIZONTAL_ALIGNMENT_LEFT, 90.0, 11, Color(UI.QUIET, tint))
		if not regions.is_empty():
			label_hits[int(item.row)] = regions

func _draw_map() -> void:
	if not _map_visible():
		return
	var rect := _map_rect()
	draw_style_box(map_frame, rect)
	var inner := rect.grow(-10.0)
	if map_texture != null:
		draw_texture_rect(map_texture, inner, false)
	var top := clampf(offset.y / (count * ROW), 0, 1)
	var bottom := clampf((offset.y + size.y / zoom) / (count * ROW), 0, 1)
	var viewport := Rect2(inner.position + Vector2(0, inner.size.y * top),
		Vector2(inner.size.x, maxf(3.0, inner.size.y * (bottom - top))))
	draw_rect(viewport, Color(0.48, 0.67, 0.92, 0.18))
	draw_rect(viewport, UI.BLUE, false, 1.0)

func _prepare_map() -> void:
	map_texture = null
	if count < 18 or DisplayServer.get_name() == "headless":
		return
	var dimensions := Vector2i(MAP_SIZE) - Vector2i(20, 20)
	var pixels := Image.create_empty(dimensions.x, dimensions.y, false, Image.FORMAT_RGBA8)
	var map_scale := Vector2(dimensions) / Vector2(maxi(lanes, 4), maxi(count, 1))
	var batches := [[marks, 0.22]]
	if not slice_mask.is_empty():
		batches = [] if hide_filtered else [[marks, 0.76]]
		batches.append([slice_marks, 0.22])
	for batch: Array in batches:
		for mark: Vector2 in batch[0]:
			var point := Vector2i(mark * map_scale)
			var color: Color = UI.LANES[int(mark.x) % UI.LANES.size()].darkened(batch[1])
			pixels.fill_rect(Rect2i(point, Vector2i(clampi(int(map_scale.x), 1, 8), 1)), color)
	map_texture = ImageTexture.create_from_image(pixels)

func _marked(row: int) -> bool:
	return row >= 0 and row < marked.size() and marked[row] == 1

func _hit(point: Vector2) -> int:
	if zoom < 0.085 or not Rect2(Vector2.ZERO, size).has_point(point) or (_map_visible() and _map_rect().has_point(point)):
		return -1
	var row := int(round(((point.y - INSET.y) / zoom + offset.y) / ROW))
	# At medium zoom adjacent badges can overlap. The last painted row is on top.
	for candidate in range(row + 1, row - 2, -1):
		if label_hits.has(candidate) and not (hide_filtered and _excluded(candidate)):
			for region: Rect2 in label_hits[candidate]:
				if region.has_point(point):
					return candidate
	if hide_filtered and _excluded(row):
		return -1
	var nodes: PackedInt32Array = window.get("nodes", PackedInt32Array())
	for i in range(0, nodes.size(), 2):
		if nodes[i] == row and point.distance_to(_point(nodes[i + 1], row)) <= clampf(zoom * 10.0, 5.0, 16.0):
			return row
	return -1

func _gui_input(event: InputEvent) -> void:
	if count == 0:
		return
	if event is InputEventMouseButton:
		var point: Vector2 = event.position
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and event.pressed:
			var old := zoom
			var bump := 1.18 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.18
			if old < 0.02 and bump > 1.0:
				bump = 1.5
			zoom = clampf(old * pow(bump, maxf(event.factor, 1.0)), 0.000001, 2.35)
			offset += (point - INSET) * (1.0 / old - 1.0 / zoom)
			_changed()
			accept_event()
		elif event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
			if event.pressed:
				grab_focus()
				drag = false
				dragged = false
				if _map_visible() and _map_rect().has_point(point):
					var map := _map_rect().grow(-10.0)
					offset.y = (point.y - map.position.y) / map.size.y * count * ROW - size.y / zoom * 0.5
					_changed()
				else:
					press = point
					drag = true
			elif drag:
				drag = false
				if not dragged and point.distance_to(press) < 5 and event.button_index == MOUSE_BUTTON_LEFT:
					var hit := _hit(point)
					if hit >= 0:
						commit_picked.emit(bridge.graph_id(hit))
			accept_event()
	elif event is InputEventMouseMotion:
		if drag:
			if not dragged and event.position.distance_to(press) < 5:
				return
			offset -= (event.relative if dragged else event.position - press) / zoom
			dragged = true
			_changed()
		else:
			var hit := _hit(event.position)
			if hit != hovered:
				hovered = hit
				queue_redraw()
	elif event is InputEventKey and event.pressed and event.keycode in [KEY_UP, KEY_DOWN, KEY_HOME]:
		var step := -1 if event.keycode == KEY_UP else 1
		var next := 0 if event.keycode == KEY_HOME else clampi(selected + step, 0, count - 1)
		if hide_filtered:
			while next >= 0 and next < count and _excluded(next):
				next += step
			if next < 0 or next >= count:
				return
		var id := bridge.graph_id(next)
		locate(bridge.locate(id))
		commit_picked.emit(id)
		accept_event()
