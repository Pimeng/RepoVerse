extends RefCounted

const UI = preload("res://scripts/ui.gd")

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
	var width := minf(255.0, maxf(world._label_font.get_string_size(heading.left(56), HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x,
		world._label_font.get_string_size(secondary.left(51), HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x) + 16.0)
	var height := 24.0 if secondary.is_empty() else 40.0
	var x := anchor.x + 12.0 if anchor.x + width + 16.0 < world.size.x else anchor.x - width - 12.0
	var y := clampf(anchor.y - height * 0.5, 4.0, maxf(4.0, world.size.y - height - 4.0))
	var rect := Rect2(Vector2(maxf(4.0, x), y), Vector2(width, height))
	for label in used:
		if label.grow(4.0).intersects(rect):
			return
	used.append(rect)
	world._label_count += 1
	var style := UI.box(Color("#151d2b"), Color("#324258"), 5, 0)
	world.draw_style_box(style, rect)
	world.draw_string(world._label_font, rect.position + Vector2(8, 16), heading.left(100), HORIZONTAL_ALIGNMENT_LEFT, width - 12.0, 12, tint)
	if not secondary.is_empty():
		world.draw_string(world._label_font, rect.position + Vector2(8, 32), secondary.left(100), HORIZONTAL_ALIGNMENT_LEFT, width - 12.0, 11, UI.MUTED)
