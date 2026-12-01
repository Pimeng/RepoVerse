extends Camera3D

signal moved
signal flight_capture_changed(active: bool)
signal manual_motion
signal activity_changed(active: bool)

const HOME_HEADING := 0.76
const HOME_PITCH := 0.45
const MIN_DISTANCE := 1.5
const PITCH_LIMIT := 1.51
const MAX_CLIP_RATIO := 6000000.0

var pivot := Vector3.ZERO
var distance := 20.0
var heading := HOME_HEADING
var pitch := HOME_PITCH
var sensitivity := 1.0
var speed_scale := 1.0
var zoom_speed := 1.0
var inertia := 0.65
var motion_strength := 1.0
var flight_mode := false
var captured := false
var velocity := Vector3.ZERO
var _bounds := AABB()
var _destination := Vector3.ZERO
var _goal_distance := 20.0
var _goal_heading := HOME_HEADING
var _goal_pitch := HOME_PITCH
var _tracking := false
var _gesture := false

func _ready() -> void:
	fov = 47.0
	current = true
	set_process(false)
	_place_orbit()

func set_bounds(bounds: AABB) -> void:
	_bounds = bounds
	_update_clip(distance)

func fit(reset_angles := false) -> void:
	_takeover()
	leave_flight_capture()
	if reset_angles:
		heading = HOME_HEADING
		pitch = HOME_PITCH
	var viewport_size := get_viewport().get_visible_rect().size
	var aspect := viewport_size.x / maxf(1.0, viewport_size.y)
	var vertical := tan(deg_to_rad(fov * 0.5))
	var extent := _bounds.size.length() * 0.5
	var framing := extent / (vertical * minf(1.0, maxf(0.25, aspect))) + extent * 0.52
	focus(_bounds.get_center(), maxf(12.0, framing), not reset_angles)

func focus(point: Vector3, range := 18.0, animate := true) -> void:
	if not point.is_finite() or not is_finite(range):
		return
	leave_flight_capture()
	_gesture = false
	_destination = point
	_goal_distance = clampf(range, MIN_DISTANCE, _max_range())
	_goal_heading = heading
	_goal_pitch = pitch
	_tracking = animate and motion_strength > 0.0
	if not _tracking:
		_finish_motion()
	_update_processing()

func follow(point: Vector3, range: float) -> void:
	if not flight_mode:
		focus(point, range)

func stop_follow() -> void:
	_tracking = false
	_gesture = false
	_update_processing()

func set_flight(enabled: bool) -> void:
	if flight_mode == enabled:
		return
	_takeover()
	if not enabled:
		leave_flight_capture()
		pivot = position - transform.basis.z * distance
	flight_mode = enabled
	_update_processing()

func capture_flight() -> bool:
	if not flight_mode or captured:
		return false
	_takeover()
	captured = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	flight_capture_changed.emit(true)
	_update_processing()
	return true

func leave_flight_capture() -> bool:
	if not captured:
		return false
	captured = false
	velocity = Vector3.ZERO
	pivot = position - transform.basis.z * distance
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	flight_capture_changed.emit(false)
	_update_processing()
	return true

func capture_state() -> Dictionary:
	# Record the intended endpoint once, even when a history entry is made
	# partway through a focus transition. A flying camera has no fixed pivot.
	return {"pivot": position - basis.z * distance if captured else (_destination if _tracking else pivot),
		"distance": _goal_distance if _tracking else distance, "flight": flight_mode,
		"heading": _goal_heading if _tracking else heading, "pitch": _goal_pitch if _tracking else pitch}

func restore_state(state: Dictionary) -> void:
	if state.is_empty():
		return
	var point: Vector3 = state.get("pivot", pivot)
	var range_value: float = state.get("distance", distance)
	var yaw: float = state.get("heading", heading)
	var tilt: float = state.get("pitch", pitch)
	if not point.is_finite() or not is_finite(yaw) or not is_finite(tilt) or not is_finite(range_value):
		return
	leave_flight_capture()
	flight_mode = state.get("flight", false)
	heading = wrapf(yaw, -PI, PI)
	pitch = clampf(tilt, -PITCH_LIMIT, PITCH_LIMIT)
	focus(point, range_value, false)

func look_by(relative: Vector2, anchor := Vector3.INF) -> void:
	if captured:
		heading = wrapf(heading - relative.x * 0.005 * sensitivity, -PI, PI)
		pitch = clampf(pitch + relative.y * 0.0045 * sensitivity, -PITCH_LIMIT, PITCH_LIMIT)
		rotation = Vector3(-pitch, heading, 0)
		moved.emit()
		return
	_begin_gesture()
	var previous := Basis.from_euler(Vector3(-_goal_pitch, _goal_heading, 0.0))
	_goal_heading = wrapf(_goal_heading - relative.x * 0.005 * sensitivity, -PI, PI)
	_goal_pitch = clampf(_goal_pitch + relative.y * 0.0045 * sensitivity, -PITCH_LIMIT, PITCH_LIMIT)
	if anchor.is_finite():
		var next := Basis.from_euler(Vector3(-_goal_pitch, _goal_heading, 0.0))
		_destination = anchor + next * previous.transposed() * (_destination - anchor)
	_apply_gesture()

func pan_by(relative: Vector2) -> void:
	_begin_gesture()
	var world_per_pixel := 2.0 * _goal_distance * tan(deg_to_rad(fov * 0.5)) / maxf(1.0, get_viewport().get_visible_rect().size.y)
	_destination += (-basis.x * relative.x + basis.y * relative.y) * world_per_pixel
	_apply_gesture()

func zoom_by(factor: float, anchor := Vector3.INF) -> void:
	if captured:
		speed_scale = clampf(speed_scale / factor, 0.08, 128.0)
		return
	_begin_gesture()
	var range_value := clampf(_goal_distance * pow(factor, zoom_speed), MIN_DISTANCE, _max_range())
	if anchor.is_finite():
		# Scale the eye and its pivot together about the pointed scene position.
		# Both interpolate with the same weight, keeping its projection stable.
		_destination = anchor + (_destination - anchor) * (range_value / _goal_distance)
	_goal_distance = range_value
	_apply_gesture()

func _begin_gesture() -> void:
	if not _gesture:
		_destination = pivot
		_goal_distance = distance
		_goal_heading = heading
		_goal_pitch = pitch
	_gesture = true
	_tracking = true
	manual_motion.emit()

func _apply_gesture() -> void:
	if motion_strength <= 0.0 or inertia <= 0.0:
		_finish_motion()
	_update_processing()

func _finish_motion() -> void:
	_tracking = false
	_gesture = false
	pivot = _destination
	distance = _goal_distance
	heading = _goal_heading
	pitch = _goal_pitch
	_place_orbit()

func _process(delta: float) -> void:
	if captured:
		_fly(delta)
	elif _tracking:
		var rate := lerpf(60.0, 18.0, inertia * motion_strength) if _gesture else lerpf(22.0, 7.0, motion_strength)
		var weight := 1.0 - exp(-delta * rate)
		pivot = pivot.lerp(_destination, weight)
		distance = lerpf(distance, _goal_distance, weight)
		heading = lerp_angle(heading, _goal_heading, weight)
		pitch = lerpf(pitch, _goal_pitch, weight)
		if pivot.distance_squared_to(_destination) < 0.0001 and absf(distance - _goal_distance) < 0.01 and absf(angle_difference(heading, _goal_heading)) < 0.0001 and absf(pitch - _goal_pitch) < 0.0001:
			_finish_motion()
			_update_processing()
		else:
			_place_orbit()

func _fly(delta: float) -> void:
	var x := _key(KEY_D) - _key(KEY_A)
	var y := maxf(_key(KEY_E), _key(KEY_SPACE)) - maxf(_key(KEY_Q), _key(KEY_CTRL))
	var z := _key(KEY_S) - _key(KEY_W)
	var movement := basis.x * x + Vector3.UP * y + basis.z * z
	var boost := 4.0 if Input.is_physical_key_pressed(KEY_SHIFT) else (0.2 if Input.is_physical_key_pressed(KEY_ALT) else 1.0)
	var desired := movement.limit_length() * speed_scale * boost * clampf(distance * 0.9, 5.0, _max_range())
	# Integrate the damped velocity analytically so travel is refresh-rate independent.
	var response := 1.0 - exp(-delta * 11.0)
	var candidate := position + desired * delta + (velocity - desired) * (response / 11.0)
	velocity = velocity.lerp(desired, response)
	if candidate.is_finite() and candidate != position:
		position = _bounds.get_center() + (candidate - _bounds.get_center()).limit_length(_max_range() * 2.0)
		_update_clip(distance)
		moved.emit()

func _key(key: Key) -> float:
	return 1.0 if Input.is_physical_key_pressed(key) else 0.0

func _takeover() -> void:
	stop_follow()
	manual_motion.emit()

func _place_orbit() -> void:
	rotation = Vector3(-pitch, heading, 0)
	position = pivot + transform.basis.z * distance
	_update_clip(distance)
	moved.emit()

func _max_range() -> float:
	return maxf(200.0, _bounds.size.length() * 8.0)

func _update_clip(range_value: float) -> void:
	var clip_near := maxf(0.04, range_value * 0.0012)
	var desired_far := maxf(300.0, position.distance_to(_bounds.get_center()) + _bounds.size.length() + range_value)
	set_perspective(fov, clip_near, minf(desired_far, clip_near * MAX_CLIP_RATIO))

func _update_processing() -> void:
	var active := captured or _tracking
	if active != is_processing():
		set_process(active)
		activity_changed.emit(active)
