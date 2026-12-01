extends Control

const UI = preload("res://scripts/ui.gd")

# A static isometric stack echoes the three exploration views. The artwork stays
# in canvas coordinates so it follows the desktop's logical DPI scale.
func _ready() -> void:
	custom_minimum_size.y = 148
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _draw() -> void:
	draw_set_transform(Vector2(size.x * 0.5, size.y * 0.47))
	var ink := UI.LINE
	for i in range(-4, 5):
		var x := i * 22
		draw_line(Vector2(x - 60, 10), Vector2(x + 36, 58), Color(ink, 0.46), 1, true)
		draw_line(Vector2(x + 60, 10), Vector2(x - 36, 58), Color(ink, 0.46), 1, true)
	for level in [20, 9, -3]:
		var edge := PackedVector2Array([Vector2(-72, level), Vector2(0, level - 34),
			Vector2(72, level), Vector2(0, level + 34), Vector2(-72, level)])
		draw_colored_polygon(edge.slice(0, 4), UI.RAISED if level == -3 else UI.SURFACE)
		draw_polyline(edge, UI.QUIET if level == -3 else ink, 1.1, true)
	var route := PackedVector2Array([Vector2(-43, -3), Vector2(-19, 8), Vector2(1, -2), Vector2(29, 11)])
	draw_polyline(route, UI.ACCENT, 2, true)
	draw_polyline(PackedVector2Array([Vector2(-19, 8), Vector2(-19, -3), Vector2(10, -17)]), UI.BLUE, 1.5, true)
	for point in route:
		draw_circle(point, 3.6, UI.ACCENT, true, -1, true)
		draw_circle(point, 1.5, UI.SURFACE, true, -1, true)
	draw_circle(Vector2(10, -17), 3.2, UI.BLUE, true, -1, true)
