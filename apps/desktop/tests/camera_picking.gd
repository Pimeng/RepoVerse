extends SceneTree

const World = preload("res://components/spatial/world.gd")
var world: World
var failures := PackedStringArray()

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, reason: String) -> void:
	if not ok:
		failures.append(reason)
		push_error(reason)

func _frame() -> void:
	await process_frame
	await RenderingServer.frame_post_draw

func _settle() -> void:
	var deadline := Time.get_ticks_msec() + 4000
	while world.camera.is_processing() and Time.get_ticks_msec() < deadline:
		await _frame()
	_check(not world.camera.is_processing(), "camera did not settle")
	for i in 4:
		await _frame()

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Camera and picking regression requires a graphical renderer.")
		quit(1)
		return
	world = World.new()
	root.add_child(world)
	world.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frame()
	# Row 1 is farther away and exactly under the cursor. Row 0 is closer
	# and covers the same pixel with its opaque marker.
	var points := PackedVector3Array([Vector3(0.04, 0.0, 10.0), Vector3.ZERO, Vector3(4, 3, 0)])
	var rows := PackedInt32Array([0, 1, 2])
	var bounds := AABB(points[0], Vector3.ZERO).expand(points[1]).expand(points[2])
	world.set_layout({"position": points, "bounds": bounds, "markers": PackedByteArray([0, 0, 0]),
		"chunks": [{"rows": rows, "bounds": bounds, "edge_bounds": bounds, "center": bounds.get_center(),
			"edge_rows": PackedVector2Array(), "edge_points": PackedVector3Array()}]})
	world.camera.heading = 0
	world.camera.pitch = 0
	world.camera.focus(Vector3.ZERO, 20, false)
	while world._layout_started != 0:
		await _frame()
	var cursor := world.screen_position_for_row(1)
	_check(world.pick_row(cursor) == 0, "front covered marker must win a depth overlap")
	var clicked: Array[int] = []
	world.commit_picked.connect(func(row: int, _focus: bool, _additive: bool) -> void: clicked.append(row))
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = cursor
	world._pick_at(cursor, click)
	click.alt_pressed = true
	world._pick_at(cursor, click)
	_check(clicked == [0, 1], "Alt+click did not cycle to the covered candidate")
	world.set_filter(PackedByteArray([0, 1, 1]), true)
	_check(world.pick_row(cursor) == 1, "hidden front marker still captured a click")
	world.set_filter(PackedByteArray(), false)
	var anchor := world.screen_position_for_row(2)
	var wheel := InputEventMouseButton.new()
	wheel.position = anchor
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	var distance_before := world.camera.distance
	world._gui_input(wheel)
	_check(world.camera.is_processing() and world.camera.distance == distance_before, "wheel gesture skipped interpolation")
	var drift := 0.0
	while world.camera.is_processing():
		await _frame()
		drift = maxf(drift, anchor.distance_to(world.screen_position_for_row(2)))
	_check(drift < 0.05, "pointed zoom moved its target %.3f pixels" % drift)
	world.focus_row(1)
	await _frame()
	world.camera.pan_by(Vector2(48, -27))
	await _settle()
	_check(world.camera.pivot.distance_to(points[1]) > 0.1, "manual input did not take over a focus transition")
	var original := world.camera.transform
	world.set_camera_mode(true)
	world.set_camera_mode(false)
	_check(world.camera.transform.is_equal_approx(original), "mode toggle changed the pose")
	world.set_camera_mode(true)
	world.camera.capture_flight()
	world.get_window().focus_exited.emit()
	_check(not world.camera.captured and world.camera.velocity == Vector3.ZERO and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "window focus loss left flight captured")
	var state := world.camera.capture_state()
	world.fit()
	world.camera.restore_state(state)
	_check(world.camera.flight_mode and world.camera.transform.is_equal_approx(original), "history failed to restore flight pose")
	world.set_appearance({"reduced_motion": true})
	world.focus_row(2)
	_check(not world.camera.is_processing() and world.camera.pivot.is_equal_approx(points[2]), "reduced motion delayed a focus")
	world.camera.look_by(Vector2(0, 999999))
	_check(is_finite(world.camera.pitch) and world.camera.pitch < PI / 2, "pitch exceeded its pole limit")
	if failures.is_empty():
		print("RepoVerse graphical camera and picking passed · wheel anchor drift %.5f px, depth/alternate/filter/input/restore verified" % drift)
	quit(0 if failures.is_empty() else 1)
