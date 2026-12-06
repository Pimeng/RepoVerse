extends Control

const UI = preload("res://scripts/ui.gd")
const ITEMS_PER_SCREEN := 6

static func _status_color(status: String) -> Color:
	return {"A": UI.GREEN, "M": UI.TEXT, "D": UI.RED, "R": UI.ACCENT, "T": UI.BLUE}.get(status, UI.BLUE)

signal picked(item: TreeItem, activate: bool)
signal up_requested

var items: Array[TreeItem] = []
var scope := ""
var first := 0
var selected: TreeItem
var spacing := 3.0
var can_go_up := false

func _ready() -> void:
	custom_minimum_size.y = 132.0
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_exited.connect(func() -> void: tooltip_text = "")
	resized.connect(queue_redraw)

func install(directory: TreeItem, name: String, current: TreeItem, can_go_back: bool) -> void:
	var next: Array[TreeItem] = []
	if is_instance_valid(directory):
		for child: TreeItem in directory.get_children():
			if child.visible:
				next.append(child)
	if name != scope:
		first = 0
	elif first + ITEMS_PER_SCREEN >= items.size() and next.size() > items.size():
		first = maxi(0, items.size() - 1)
	first = mini(first, maxi(0, next.size() - ITEMS_PER_SCREEN))
	items = next
	scope = name
	selected = current
	can_go_up = can_go_back
	queue_redraw()

func change_spacing(value: float) -> void:
	spacing = value
	queue_redraw()

func _draw() -> void:
	var font := get_theme_default_font()
	var parent := _parent_rect()
	draw_style_box(UI.box(UI.RAISED, UI.BLUE, UI.RADIUS, 0), parent)
	draw_string(font, parent.position + Vector2(5.0, 16.0), ("‹ " if can_go_up else "") + scope, HORIZONTAL_ALIGNMENT_LEFT, parent.size.x - 10.0, 11, UI.TEXT)
	var visible_count := mini(ITEMS_PER_SCREEN, items.size() - first)
	for row in visible_count:
		var item := items[first + row]
		if not is_instance_valid(item):
			continue
		var area := _branch_rect(row)
		var end := Vector2(area.position.x, area.get_center().y)
		var start := Vector2(parent.end.x, parent.get_center().y)
		draw_line(start, end, Color("#58779a"), 1.0, true)
		if item == selected:
			draw_style_box(UI.box(Color("#29354a"), UI.BLUE, UI.RADIUS, 0), area)
		var record: Variant = item.get_metadata(0)
		var color: Color = _status_color(record.get("status", ""))
		draw_string(font, area.position + Vector2(6.0, 15.0), item.get_text(0), HORIZONTAL_ALIGNMENT_LEFT, area.size.x - 12.0, 12, color)
	if items.size() > ITEMS_PER_SCREEN:
		var label := "%d–%d / %d" % [first + 1, first + visible_count, items.size()]
		draw_string(font, Vector2(3.0, size.y - 3.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, UI.MUTED)

func _parent_rect() -> Rect2:
	return Rect2(2.0, (size.y - 24.0) * 0.5, 84.0, 24.0)

func _branch_rect(row: int) -> Rect2:
	var x := 100.0 + spacing * 4.0
	var height := (size.y - 8.0) / ITEMS_PER_SCREEN
	return Rect2(x, 4.0 + height * row, maxf(0.0, size.x - x - 2.0), 19.0)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		tooltip_text = scope if _parent_rect().has_point(event.position) else ""
		for row in mini(ITEMS_PER_SCREEN, items.size() - first):
			if _branch_rect(row).has_point(event.position) and is_instance_valid(items[first + row]):
				tooltip_text = items[first + row].get_tooltip_text(0)
				break
	if not event is InputEventMouseButton or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		var delta := -1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1
		first = clampi(first + delta, 0, maxi(0, items.size() - ITEMS_PER_SCREEN))
		queue_redraw()
		accept_event()
	elif event.button_index == MOUSE_BUTTON_LEFT:
		if can_go_up and _parent_rect().has_point(event.position):
			up_requested.emit()
		else:
			for row in mini(ITEMS_PER_SCREEN, items.size() - first):
				var item := items[first + row]
				if _branch_rect(row).has_point(event.position) and is_instance_valid(item):
					picked.emit(item, event.double_click and selected == item)
					break
		accept_event()
