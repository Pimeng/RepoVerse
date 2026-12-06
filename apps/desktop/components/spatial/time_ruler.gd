extends Range

const UI = preload("res://scripts/ui.gd")
const BINS := 128

signal scrub_finished
signal calendar_dragged(seconds: int, events: int)

var editable := false
var times := PackedInt64Array()
var calendar := false
var window := Vector2(0, 1)
var selected := -1
var loop_range := Vector2i(-1, -1)
var tag_ranks := PackedInt32Array()
var merge_ranks := PackedInt32Array()
var search_ranks := PackedInt32Array()
var filter_span := Vector2i(-1, -1)
var density := PackedInt32Array()
var first_rank := PackedInt32Array()
var dragging := false
var panning := false
var frame_clock: Variant = null

func _ready() -> void:
	step = 1
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	custom_minimum_size.y = 48
	mouse_default_cursor_shape = Control.CURSOR_CROSS
	tooltip_text = UI.t("Drag to seek · wheel to zoom · middle-drag to pan · double-click to fit")
	resized.connect(_rebuild)
	value_changed.connect(func(_v: float) -> void: queue_redraw())

func install(values: PackedInt64Array, by_date: bool, merges: PackedInt32Array) -> void:
	times = values
	calendar = by_date
	merge_ranks = merges
	window = Vector2(0, 1)
	frame_clock = null
	dragging = false
	panning = false
	_rebuild()

func _seconds(a: int, b: int) -> float:
	# Subtract before converting nearby extremes to retain individual seconds.
	return float(b - a) if (a < 0) == (b < 0) else float(b) - float(a)

func _calendar_axis() -> bool:
	return calendar and times.size() > 1 and times[0] != times[-1]

func _axis(rank: int) -> float:
	if rank < 0 or times.is_empty():
		return 0.0
	if rank >= times.size():
		return 1.0
	if _calendar_axis():
		return _seconds(times[0], times[rank]) / _seconds(times[0], times[-1])
	return float(rank + 1) / times.size()

func _prefix(position: float) -> int:
	if not _calendar_axis():
		return clampi(floori(position * times.size()), 0, times.size())
	var low := 0
	var high := times.size()
	while low < high:
		var mid := (low + high) >> 1
		if _axis(mid) <= position:
			low = mid + 1
		else:
			high = mid
	return low

func _rebuild() -> void:
	var bins := clampi(int(size.x / 5), 1, BINS)
	first_rank.resize(bins + 1)
	density.resize(bins)
	for i in bins + 1:
		var axis := lerpf(window.x, window.y, float(i) / bins)
		first_rank[i] = 0 if i == 0 and window.x == 0 else _prefix(axis)
		if i > 0:
			density[i - 1] = first_rank[i] - first_rank[i - 1]
	queue_redraw()

func set_window(start: float, span: float) -> void:
	span = clampf(span, 1.0 / maxi(32, times.size()), 1.0)
	start = clampf(start, 0, 1.0 - span)
	window = Vector2(start, start + span)
	_rebuild()

func _x(position: float) -> float:
	return (position - window.x) / maxf(0.00000001, window.y - window.x) * size.x

func _within(ranks: PackedInt32Array, start: int, end: int) -> bool:
	var index := ranks.bsearch(start)
	return index < ranks.size() and ranks[index] < end

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), UI.BG)
	if times.is_empty() or density.is_empty():
		return
	var bins := density.size()
	var width := size.x / bins
	var peak := 1
	for amount in density:
		peak = maxi(peak, amount)
	for i in bins:
		var start := first_rank[i]
		var end := first_rank[i + 1]
		var x := i * width
		if _calendar_axis() and density[i] > 0:
			var height := 3 + 15 * log(1.0 + density[i]) / log(1.0 + peak)
			draw_rect(Rect2(x, 27 - height, maxf(1, width - 1), height), UI.BLUE.darkened(0.35))
		elif end > start:
			var event_x := clampf(_x(_axis(end - 1)), 0, size.x - 1)
			draw_line(Vector2(event_x, 24), Vector2(event_x, 31), UI.MUTED, 1)
		if filter_span.x >= 0 and end > filter_span.x and start <= filter_span.y:
			draw_line(Vector2(x, 29), Vector2(x + width, 29), UI.GREEN, 2)
		if _within(merge_ranks, start, end):
			draw_line(Vector2(x + 1, 25), Vector2(x + 1, 30), UI.MUTED, 1)
		if _within(tag_ranks, start, end):
			draw_rect(Rect2(x, 3, maxf(3, width - 1), 4), Color("#e8bf72"))
		if _within(search_ranks, start, end):
			draw_rect(Rect2(x, 9, maxf(3, width - 1), 3), Color("#bb9cec"))
	draw_line(Vector2(0, 31), Vector2(size.x, 31), UI.LINE_STRONG, 1)
	var ticks := maxi(1, int(size.x / 185))
	var font := UI.font(true)
	var first := mini(times.size() - 1, _prefix(window.x))
	var last := clampi(_prefix(window.y) - 1, first, times.size() - 1)
	if not _calendar_axis():
		ticks = mini(ticks, last - first + 1)
	for i in ticks:
		var pos := lerpf(window.x, window.y, float(i) / ticks)
		var rank := roundi(lerpf(first, last, float(i) / maxi(1, ticks - 1)))
		var caption := "#%d" % (rank + 1)
		if _calendar_axis():
			var seconds := _time_at(pos)
			if seconds >= -62135596800 and seconds <= 253402300799:
				var iso := Time.get_datetime_string_from_unix_time(seconds, true)
				caption = iso.substr(11, 8) if _seconds(times[0], times[-1]) * (window.y - window.x) < 86400 else iso.left(10)
			else:
				caption = "%d s" % seconds
		elif times[rank] >= -62135596800 and times[rank] <= 253402300799:
			caption += " · " + Time.get_date_string_from_unix_time(times[rank])
		var x := size.x * i / ticks + 3 if _calendar_axis() else _x(_axis(rank))
		var caption_width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
		x = clampf(x - (0.0 if _calendar_axis() else caption_width * 0.5), 4, maxf(4, size.x - caption_width - 4))
		draw_string(font, Vector2(x, 45), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, UI.QUIET)
	if loop_range.x >= 0 and loop_range.y > loop_range.x:
		var a := _x(_axis(loop_range.x - 1))
		var b := _x(_axis(loop_range.y - 1))
		draw_rect(Rect2(a, 0, b - a, 3), UI.GREEN)
	if selected >= 0 and selected < times.size():
		var sx := _x(_axis(selected))
		draw_line(Vector2(sx, 18), Vector2(sx, 30), Color.WHITE, 2)
	var cursor_axis := _axis(int(value) - 1)
	if _calendar_axis() and frame_clock != null:
		cursor_axis = _seconds(times[0], frame_clock) / _seconds(times[0], times[-1])
	var cx := clampf(_x(cursor_axis), 0, size.x - 1) if cursor_axis >= window.x and cursor_axis <= window.y else -2.0
	if cx >= 0.0:
		draw_line(Vector2(cx, 0), Vector2(cx, 33), UI.ACCENT, 2)
		draw_colored_polygon(PackedVector2Array([Vector2(cx - 4.0, 0.0), Vector2(cx + 4.0, 0.0), Vector2(cx, 5.0)]), UI.ACCENT)
	if has_focus():
		draw_rect(Rect2(Vector2.ZERO, size), UI.BLUE, false)

func _time_at(fraction: float) -> int:
	if fraction <= 0:
		return times[0]
	if fraction >= 1:
		return times[-1]
	if (times[0] < 0) == (times[-1] < 0):
		return times[0] + mini(times[-1] - times[0], int(_seconds(times[0], times[-1]) * fraction))
	return int(lerpf(float(times[0]), float(times[-1]), fraction))

func _seek_point(x: float) -> void:
	var axis := lerpf(window.x, window.y, clampf(x / maxf(1, size.x), 0, 1))
	if _calendar_axis():
		var second := _time_at(axis)
		var low := 0
		var high := times.size()
		while low < high:
			var mid := (low + high) >> 1
			if times[mid] <= second:
				low = mid + 1
			else:
				high = mid
		set_value_no_signal(low)
		frame_clock = second
		queue_redraw()
		calendar_dragged.emit(second, low)
		return
	frame_clock = null
	value = 0 if axis == 0 else _prefix(axis)

func _notification(what: int) -> void:
	if what == NOTIFICATION_FOCUS_EXIT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if dragging:
			dragging = false
			scrub_finished.emit()
		panning = false

func _gui_input(event: InputEvent) -> void:
	if not editable:
		return
	if event is InputEventMouseButton:
		var ratio := clampf(event.position.x / maxf(1, size.x), 0, 1)
		var span := window.y - window.x
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and event.pressed:
			var scaled := clampf(span * (0.7 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.7), 1.0 / maxi(32, times.size()), 1.0)
			set_window(window.x + ratio * (span - scaled), scaled)
		elif event.button_index == MOUSE_BUTTON_MIDDLE:
			panning = event.pressed
		elif event.button_index == MOUSE_BUTTON_LEFT:
			grab_focus()
			if event.double_click and event.pressed:
				dragging = false
				set_window(0, 1)
				accept_event()
				return
			if not event.pressed and not dragging:
				return
			dragging = event.pressed
			_seek_point(event.position.x)
			if not dragging:
				scrub_finished.emit()
		else:
			return
	elif event is InputEventMouseMotion and panning:
		var span := window.y - window.x
		set_window(window.x - event.relative.x / maxf(1, size.x) * span, span)
	elif event is InputEventMouseMotion and dragging:
		_seek_point(event.position.x)
	elif event is InputEventKey and event.pressed and not event.alt_pressed and not event.is_command_or_control_pressed():
		match event.keycode:
			KEY_LEFT: value -= 1
			KEY_RIGHT: value += 1
			KEY_HOME: value = 0
			KEY_END: value = times.size()
			_: return
		scrub_finished.emit()
	else:
		return
	accept_event()
