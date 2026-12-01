extends RefCounted
## Owns the left button in edit tools. Navigate, wheel and middle drag stay with the camera.

const NAVIGATE := 0
const SELECT := 1
const MOVE := 2
const INSPECT := 3

var tool := NAVIGATE
var constraint := 0
var pressed := false
var anchor := Vector2.ZERO
var cursor := Vector2.ZERO
var hit_row := -1
var depth := 1.0
var moved := false
var delta := Vector3.ZERO
var double_click := false

func button(world: Variant, event: InputEventMouseButton) -> bool:
	if tool == NAVIGATE or event.button_index != MOUSE_BUTTON_LEFT:
		return false
	if event.pressed:
		if world.camera.captured:
			return false
		world.grab_focus()
		pressed = true
		anchor = event.position
		cursor = anchor
		moved = false
		double_click = event.double_click
		delta = Vector3.ZERO
		hit_row = world._pick(anchor, false, true).get("row", -1)
		if tool == MOVE and hit_row >= 0:
			var position: Vector3 = world.position_for_row(hit_row)
			depth = maxf(world.camera.near, (world.camera.position - position).dot(world.camera.basis.z))
			world._manual_camera()
			world.workspace_grab.emit(hit_row)
	elif pressed:
		pressed = false
		if tool == MOVE and hit_row >= 0:
			world.workspace_drop.emit(delta, false)
		elif tool == SELECT and moved:
			var box := Rect2(anchor, event.position - anchor).abs()
			var mode := "remove" if event.ctrl_pressed and event.shift_pressed else (
				"toggle" if event.ctrl_pressed or event.meta_pressed else ("add" if event.shift_pressed else "replace"))
			world.workspace_box.emit(box, mode)
		elif not moved:
			var role: Dictionary = world._pick(event.position, event.alt_pressed, true)
			if role.is_empty():
				if tool == SELECT and not event.ctrl_pressed and not event.shift_pressed:
					world.workspace_box.emit(Rect2(), "replace")
			else:
				world._pick_at(event.position, event, double_click, true)
				if tool == INSPECT and role.has("row"):
					world.workspace_inspect.emit(role.row)
		world.queue_redraw()
	return true

func motion(world: Variant, event: InputEventMouseMotion) -> bool:
	if not pressed:
		return false
	cursor = event.position
	moved = moved or cursor.distance_squared_to(anchor) > 18.0
	if moved and tool == MOVE and hit_row >= 0:
		var camera: Camera3D = world.camera
		delta = camera.project_position(cursor, depth) - camera.project_position(anchor, depth)
		match constraint:
			1: delta = Vector3(delta.x, 0.0, 0.0)
			2: delta = Vector3(0.0, delta.y, 0.0)
			3: delta = Vector3(0.0, 0.0, delta.z)
			4: delta.z = 0.0
			5: delta.y = 0.0
			6: delta.x = 0.0
		if event.shift_pressed:
			delta *= 0.2
		world.workspace_preview.emit(delta)
	world.queue_redraw()
	return true

func cancel(world: Variant) -> bool:
	if not pressed:
		return false
	pressed = false
	if tool == MOVE and hit_row >= 0:
		world.workspace_drop.emit(Vector3.ZERO, true)
	world.queue_redraw()
	return true

func draw(world: Variant, color: Color) -> void:
	if not pressed or not moved:
		return
	if tool == SELECT:
		var box := Rect2(anchor, cursor - anchor).abs()
		world.draw_rect(box, Color(color, 0.12))
		world.draw_rect(box, Color(color, 0.9), false, 1.0)
	elif tool == MOVE and hit_row >= 0:
		var origin: Vector2 = world.screen_position_for_row(hit_row)
		if origin != world.NO_POINT:
			world.draw_dashed_line(anchor, origin, Color(color, 0.8), 1.3, 5.0)
			world.draw_circle(anchor, 4.0, Color(color, 0.9), false, 1.0, true)
