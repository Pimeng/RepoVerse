extends RefCounted

const UI = preload("res://scripts/ui.gd")

static func apply_theme(world: Variant) -> void:
	if world._env != null:
		world._env.background_color = UI.BG
	world._set_parameter("canvas_tone", UI.BG)
	world._set_parameter("accent_color", Vector3(UI.ACCENT.r, UI.ACCENT.g, UI.ACCENT.b))
	if world._node_material != null:
		var alt := Vector3(UI.ACCENT_ALT.r, UI.ACCENT_ALT.g, UI.ACCENT_ALT.b)
		world._node_material.set_shader_parameter("alt_color", alt)
		world.edits.node_parameter("alt_color", alt)
	if world._edge_material != null:
		var muted_edge := UI.ACCENT.lerp(UI.MUTED, 0.58)
		var edge_vec := Vector3(muted_edge.r, muted_edge.g, muted_edge.b)
		world._edge_material.set_shader_parameter("edge_tint", edge_vec)
		world.edits.edge_parameter("edge_tint", edge_vec)
	if world._floor_material != null:
		var minor := UI.LINE_STRONG.lerp(UI.ACCENT, 0.28)
		world._floor_material.set_shader_parameter("grid_color", Vector3(minor.r, minor.g, minor.b))
		world._floor_material.set_shader_parameter("major_color", Vector3(UI.ACCENT.r, UI.ACCENT.g, UI.ACCENT.b))
	world._label_box = UI.glass_box(0.92, UI.RADIUS, 0, 0)
	world.queue_redraw()

static func paint(world: Variant) -> void:
	world._label_count = 0
	if not is_instance_valid(world.camera) or world.positions.is_empty():
		return
	if world.camera.captured:
		world.draw_arc(world.size * 0.5, 5.0, 0.0, TAU, 24, Color(UI.TEXT, 0.65), 1.0, true)
	world.edit_input.draw(world, UI.ACCENT)
	if world._density == 0:
		return
	var used: Array[Rect2] = []
	if world._hover_group >= 0 and world._hover_group < world._chunks.size():
		var group: Dictionary = world._chunks[world._hover_group]
		var anchor: Vector2 = world._project(group.center)
		if anchor != world.NO_POINT:
			_draw_callout(world, anchor, "%d commits  ·  Click to expand" % group.rows.size(), "", UI.MUTED, used)
	if world._hover >= 0:
		_draw_row_label(world, world._hover, true, used)
	if world._selected >= 0 and world._selected != world._hover:
		_draw_row_label(world, world._selected, true, used)
	for row in world._pin_rows:
		if row != world._hover and row != world._selected:
			_draw_row_label(world, row, false, used)
	for row in world._priority_rows:
		if used.size() >= world._density:
			break
		if row != world._hover and row != world._selected and not world._pin_rows.has(row):
			_draw_row_label(world, row, false, used)

static func _draw_row_label(world: Variant, row: int, detailed: bool, used: Array[Rect2]) -> void:
	if not world._is_row_visible(row) or not world.describe_row.is_valid():
		return
	var point: Vector2 = world.screen_position_for_row(row)
	if point == world.NO_POINT:
		return
	if not world._labels.has(row):
		if world._labels.size() >= 256:
			world._labels.clear()
		world._labels[row] = world.describe_row.call(row)
	var summary: Dictionary = world._labels[row]
	if summary.is_empty():
		return
	var refs: PackedStringArray = summary.get("refs", PackedStringArray())
	var identifier: String = summary.get("id", "")
	var title: String = summary.get("title", "")
	var author: String = summary.get("author", "")
	var heading := title if detailed or refs.is_empty() else refs[0]
	var secondary := "%s  ·  %s" % [identifier.left(8), author] if detailed else ""
	_draw_callout(world, point, heading, secondary, UI.ACCENT if row == world._selected else UI.TEXT, used)

static func _draw_callout(world: Variant, anchor: Vector2, heading: String, secondary: String, tint: Color, used: Array[Rect2]) -> void:
	var width := minf(260.0, maxf(world._label_font.get_string_size(heading.left(56), HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x,
		world._label_font.get_string_size(secondary.left(51), HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x) + 20.0)
	var height := 24.0 if secondary.is_empty() else 40.0
	var right_side: bool = anchor.x + width + 18.0 < world.size.x
	var x: float = anchor.x + 14.0 if right_side else anchor.x - width - 14.0
	var y: float = clampf(anchor.y - height * 0.5, 6.0, maxf(6.0, world.size.y - height - 6.0))
	var rect := Rect2(Vector2(maxf(6.0, x), y), Vector2(width, height))
	for label in used:
		if label.grow(6.0).intersects(rect):
			return
	used.append(rect)
	world._label_count += 1
	var join := Vector2(rect.position.x if right_side else rect.end.x, rect.position.y + height * 0.5)
	world.draw_line(anchor, join, Color(tint, 0.45), 1.0, true)
	world.draw_style_box(world._label_box, rect)
	var bar_color := tint if tint == UI.ACCENT else Color(UI.LINE_STRONG, 0.95)
	world.draw_rect(Rect2(rect.position + Vector2(1.0, 4.0), Vector2(2.0, height - 8.0)), bar_color)
	world.draw_string(world._label_font, rect.position + Vector2(10, 16), heading.left(100), HORIZONTAL_ALIGNMENT_LEFT, width - 14.0, 12, tint)
	if not secondary.is_empty():
		world.draw_string(world._label_font, rect.position + Vector2(10, 32), secondary.left(100), HORIZONTAL_ALIGNMENT_LEFT, width - 14.0, 11, UI.MUTED)
