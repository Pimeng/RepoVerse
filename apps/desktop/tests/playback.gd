extends SceneTree

const Player = preload("res://components/spatial/player.gd")

var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var player := Player.new()
	root.add_child(player)
	var minimum := Player.MIN_TIMESTAMP
	var maximum := Player.MAX_TIMESTAMP
	var extremes := PackedInt64Array([minimum, minimum + 1, 10, 10, maximum - 1, maximum])
	var rows := PackedInt32Array([5, 4, 3, 2, 1, 0])
	var order := {"rows": rows, "ranks": rows, "times": extremes}
	player.install({"topology": order, "committer": order, "author": order}, [], 0)
	_expect(Player.calendar_cursor(extremes, minimum) == 1, "minimum timestamp stays distinct from its neighbor")
	_expect(Player.calendar_cursor(extremes, maximum - 1) == 5, "maximum timestamp stays distinct from its neighbor")
	_expect(Player.calendar_cursor(extremes, 10) == 4, "seek includes every simultaneous event")
	_expect(Player.calendar_cursor(extremes, 10, false) == 2, "reverse playback can pass simultaneous events")
	_expect(Player.parse_date("2024-02-29T23:59:59Z") == 1709251199, "leap date parses in UTC")
	_expect(Player.parse_date("2023-02-29") == null, "invalid leap date is rejected")
	_expect(Player.parse_date("202T-02-01") == null, "date component must contain decimal digits")
	_expect(Player.format_time(minimum).begins_with("-9223372036854775808"), "extreme dates retain raw seconds")
	player.seek_time(71)
	_expect(player.basis.selected == 1 and player.cursor == 4 and player.clock == 71
		and player.position_label.text.ends_with("00:01:11Z"), "exact UTC seek preserves the clock between events")
	player.reverse.set_pressed_no_signal(true)
	player._reverse()
	_expect(player.clock == 71, "changing direction preserves an in-gap seek clock")
	player.reverse.set_pressed_no_signal(false)
	player._reverse()
	player._switch_basis(0)

	player.seek(2)
	player._option(31)
	player.seek(5)
	player._option(32)
	player._switch_basis(1)
	_expect(player.loop_start == -1 and player.loop_end == -1 and player.cursor == 5,
		"changing basis invalidates range ranks and keeps the selected event")
	player.seek(2)
	player._option(31)
	player.seek(5)
	player._option(32)
	player.toggle_play()
	player.seek(6)
	player._option(33)
	_expect(player.cursor == 2, "enabling loop during playback aligns an outside cursor")
	player.seek(5)
	player._process(0.1)
	_expect(player.cursor == 2 and player.playing, "forward playback wraps at end of loop")
	player.reverse.set_pressed_no_signal(true)
	player._reverse()
	player._process(0.1)
	_expect(player.cursor == 5 and player.playing, "reverse playback wraps at start of loop")
	player._option(33)
	player.seek(1)
	player._process(0.1)
	_expect(player.cursor == 0 and player.clock == minimum, "calendar rewind stops at the minimum exactly")
	player._process(0.1)
	_expect(not player.playing, "reverse playback pauses at the first endpoint")

	player._switch_basis(0)
	player.reverse.set_pressed_no_signal(false)
	player._reverse()
	player.seek(0)
	player.toggle_play()
	player._process(0.1)
	_expect(player.cursor == 2 and player.current_row() == 4, "topology playback advances in single-event order")
	player._fill_options()
	_expect(player.options.item_count > 10, "playback speed and controls menu populates")
	player.pause()
	var events := {"count": 0}
	player.changed.connect(func(_c: int, _r: PackedInt32Array, _f: int, _a: int) -> void: events.count += 1)
	for i in 1000:
		player.slider.value = i % 6
	_expect(events.count == 0, "a burst of pointer positions has a single pending seek")
	player._process(0.01)
	_expect(events.count == 1 and player.cursor == 3, "frame publication uses the last drag position")
	player.slider.value = 2
	player.slider.scrub_finished.emit()
	_expect(events.count == 2 and player.cursor == 2, "release publishes the exact cursor")
	player.slider.set_window(0.2, 0.3)
	_expect(is_equal_approx(player.slider.window.x, 0.2) and is_equal_approx(player.slider.window.y, 0.5), "timeline zoom and pan stay bounded")
	player.seek_time(71)
	player.toggle_play()
	player.gap_skip = false
	player._process(0.1)
	_expect(player.position_label.text.ends_with(Player.format_time(player.clock)), "clock remains visible between calendar events")
	player.pause()
	player.queue_free()
	await process_frame
	if failures == 0:
		print("RepoVerse playback smoke passed: exact calendar seeks, range loops, reversal and controls")
	quit(failures)

func _expect(condition: bool, text: String) -> void:
	if not condition:
		failures += 1
		push_error("RepoVerse playback smoke: " + text)
