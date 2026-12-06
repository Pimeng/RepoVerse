extends Control

const UI = preload("res://scripts/ui.gd")

# Luminous orbital constellation + stacked isometric planes evoking the 2D, 3D and Code World views.
func _ready() -> void:
	custom_minimum_size = Vector2(280, 164)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _draw() -> void:
	var center := Vector2(size.x * 0.5, size.y * 0.50)
	draw_set_transform(center)
	# Subtle concentric radar rings
	for radius: float in [74.0, 52.0, 30.0]:
		draw_arc(Vector2.ZERO, radius, 0.0, TAU, 64, Color(UI.ACCENT, 0.08), 1.0, true)
	# Isometric technical blueprint lines
	for i in range(-4, 5):
		var x := i * 24.0
		draw_line(Vector2(x - 68, 12), Vector2(x + 42, 66), Color(UI.LINE_STRONG, 0.35), 1.0, true)
		draw_line(Vector2(x + 68, 12), Vector2(x - 42, 66), Color(UI.LINE_STRONG, 0.35), 1.0, true)
	# Stacked translucent obsidian planes
	for idx in 3:
		var level: float = [24.0, 8.0, -8.0][idx]
		var edge := PackedVector2Array([Vector2(-78, level), Vector2(0, level - 36),
			Vector2(78, level), Vector2(0, level + 36), Vector2(-78, level)])
		var fill := Color(UI.FLOAT, 0.85) if idx == 2 else Color(UI.SURFACE, 0.72)
		var stroke := Color(UI.ACCENT, 0.55) if idx == 2 else Color(UI.LINE_STRONG, 0.55)
		draw_colored_polygon(edge.slice(0, 4), fill)
		draw_polyline(edge, stroke, 1.3 if idx == 2 else 1.0, true)
	# Luminous branching commit trajectories
	var primary := PackedVector2Array([Vector2(-46, -8), Vector2(-18, 5), Vector2(6, -6), Vector2(36, 9)])
	var secondary := PackedVector2Array([Vector2(-18, 5), Vector2(-12, -14), Vector2(18, -24)])
	draw_polyline(primary, Color(UI.ACCENT, 0.25), 6.0, true)
	draw_polyline(primary, UI.ACCENT, 2.0, true)
	draw_polyline(secondary, Color(UI.ACCENT_ALT, 0.28), 5.0, true)
	draw_polyline(secondary, UI.ACCENT_ALT, 1.8, true)
	for point in primary:
		draw_circle(point, 6.2, Color(UI.ACCENT, 0.22), true, -1, true)
		draw_circle(point, 3.8, UI.ACCENT, true, -1, true)
		draw_circle(point, 1.6, UI.BG, true, -1, true)
	draw_circle(Vector2(18, -24), 5.8, Color(UI.ACCENT_ALT, 0.28), true, -1, true)
	draw_circle(Vector2(18, -24), 3.4, UI.ACCENT_ALT, true, -1, true)
	draw_circle(Vector2(-12, -14), 3.0, UI.GREEN, true, -1, true)
