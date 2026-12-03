extends SceneTree
## Measures the production analysis panel, frame delivery and background cancellation on a display.

const Project = preload("res://scenes/main.tscn")
const Main = preload("res://scripts/main.gd")
const DEADLINE_MS := 90000
var app: Main
var data := {}
var frames := PackedFloat64Array()
var last_frame := 0
var measuring := false

func _initialize() -> void:
	_run.call_deferred()

func _arg(key: String, fallback := "") -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(key)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else fallback

func _check(condition: bool, reason: String) -> bool:
	if not condition:
		push_error("Analysis measurement failed: " + reason)
		quit(1)
	return condition

func _wait(condition: Callable, reason: String) -> bool:
	var deadline := Time.get_ticks_msec() + DEADLINE_MS
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return _check(condition.call(), reason)

func _tick() -> void:
	var current := Time.get_ticks_usec()
	if measuring and last_frame > 0:
		frames.append((current - last_frame) / 1000.0)
	last_frame = current

func _start_frames() -> void:
	frames.clear()
	last_frame = 0
	measuring = true

func _finish_frames() -> Dictionary:
	measuring = false
	var ordered := frames.duplicate()
	ordered.sort()
	var count := ordered.size()
	var long_frames := 0
	for value: float in ordered:
		long_frames += int(value > 33.33)
	if count == 0:
		return {}
	return {"count": count, "p50": ordered[ceili(count * 0.50) - 1], "p95": ordered[ceili(count * 0.95) - 1],
		"p99": ordered[ceili(count * 0.99) - 1], "max": ordered[-1], "long_over_33_33_ms": long_frames,
		"raw_ms": Array(frames)}

func _elapsed(start: int) -> float:
	return (Time.get_ticks_usec() - start) / 1000.0

func _paint() -> void:
	await process_frame
	await RenderingServer.frame_post_draw

func _run() -> void:
	if not _check(DisplayServer.get_name() != "headless" and "--no-restore" in OS.get_cmdline_user_args(),
		"pass a graphical display and --no-restore"):
		return
	root.unfocusable = true
	root.title = "RepoVerse Analysis Verification"
	Engine.max_fps = 0
	process_frame.connect(_tick)
	var watchdog := create_timer(160)
	watchdog.timeout.connect(func() -> void: _check(false, "scene deadline"))
	app = Project.instantiate()
	root.add_child(app)
	print("REPOVERSE_PID ", OS.get_process_id())
	await _paint()
	print("REPOVERSE_MEMORY empty")
	var results: Array[Dictionary] = []
	for cycle in clampi(_arg("--cycles", "1").to_int(), 1, 3):
		if not await _run_cycle(cycle):
			return
		results.append(data)
	data = results[0]
	if results.size() > 1:
		data.repeat_cycles = results.slice(1)
	print("REPOVERSE_BENCH ", JSON.stringify(data))
	quit()

func _memory(label: String) -> void:
	print("REPOVERSE_MEMORY ", label + str(data.get("cycle_suffix", "")))

func _run_cycle(cycle: int) -> bool:
	var started := Time.get_ticks_usec()
	app.open_repository(_arg("--repository"))
	if not await _wait(func() -> bool: return not app.selected.is_empty(), "repository open"):
		return false
	var tip := app.selected
	data = {"commit": tip, "captured_commits": app.session.get("covered", 0), "loaded_rows": app.session.count,
		"open_ms": _elapsed(started), "vsync": DisplayServer.window_get_vsync_mode(),
		"window_px": [root.size.x, root.size.y], "engine": Engine.get_version_info().string,
		"adapter": RenderingServer.get_video_adapter_name(), "renderer": RenderingServer.get_current_rendering_method()}
	if cycle > 0:
		data.cycle_suffix = "_cycle_" + str(cycle + 1)
	app._show_view(app.CODE_VIEW)
	if not await _wait(func() -> bool: return app.code_world.data.get("commit", "") == tip, "Code World open"):
		return false
	await _paint()
	_memory("city")
	var success := false
	if _arg("--exercise") == "cancel":
		success = await _cancel_scene(tip)
	else:
		success = await _overlays(tip)
	if not success:
		return false
	app.close_repository()
	if not _check(app.session.is_empty() and app.historical_tools.analytics.data.is_empty(), "analysis state remained after close"):
		return false
	await create_timer(2).timeout
	_memory("closed_2s")
	await create_timer(6).timeout
	_memory("closed_8s")
	return true

func _cancel_scene(tip: String) -> bool:
	var analytics := app.historical_tools.analytics
	var camera := app.code_world.city.scene.camera
	var before := camera.capture_state()
	analytics.range_choice.select(0)
	analytics._choose_metric(1)
	_start_frames()
	if not await _wait(func() -> bool: return _progress() >= 20, "live history scan"):
		return false
	_memory("scanning")
	for iteration in 36:
		camera.look_by(Vector2(0.7, 0.2))
		await process_frame
	if not _check(before != camera.capture_state() and analytics.busy, "camera orbit did not overlap analysis"):
		return false
	app._show_view(3)
	if not await _wait(func() -> bool: return app.files.root_item != null and app.files.awaiting == null, "repository Files loaded"):
		return false
	var file := app.files.root_item.get_first_child()
	while file != null and file.get_metadata(0).path != "README.md".to_utf8_buffer():
		file = file.get_next()
	if not _check(file != null, "fixture README missing"):
		return false
	file.select(0)
	app.files._selected()
	if not await _wait(func() -> bool: return not app.files.editor.text.is_empty(), "README preview during scan"):
		return false
	if not _check(analytics.busy and app.files.revision == tip and app.view == 3, "view switch and preview did not overlap analysis"):
		return false
	data.file_preview_bytes = app.files.editor.text.to_utf8_buffer().size()
	app._show_view(app.CODE_VIEW)
	if not await _wait(func() -> bool: return app.code_world.data.get("commit", "") == tip, "return to Code World"):
		return false
	data.frames = _finish_frames()
	if not _check(analytics.busy and _progress() >= 20, "analysis stopped before cancel"):
		return false
	var canceled_id: int = app.jobs.repository_analytics.id
	data.progress_before_cancel = _progress()
	var cancel := Time.get_ticks_usec()
	analytics.cancel.pressed.emit()
	await _paint()
	data.cancel_to_paint_ms = _elapsed(cancel)
	app._on_event({"kind": "repository_analytics", "id": canceled_id, "ok": true, "data": {"commit": "stale"}})
	if not _check(not analytics.busy and analytics.data.is_empty() and not app.jobs.has("repository_analytics"),
		"canceled response was installed"):
		return false
	data.canceled = true
	data.stale_response_rejected = true
	return true

func _progress() -> int:
	if not app.jobs.has("repository_analytics"):
		return 0
	return app.bridge.progress(app.jobs.repository_analytics.id)

func _overlays(tip: String) -> bool:
	var city := app.code_world
	var analytics := app.historical_tools.analytics
	var started := Time.get_ticks_usec()
	analytics.range_choice.select(0)
	analytics._choose_metric(1)
	if not await _wait(func() -> bool: return not analytics.data.is_empty(), "first heatmap"):
		return false
	await _paint()
	data.first_heatmap_ms = _elapsed(started)
	data.coverage = analytics.data.coverage
	data.root_colors = city.city.scene.analysis.get("colors", {}).size()
	if not _check(data.root_colors > 0, "first heatmap did not color any actual lots"):
		return false
	data.root_render = city.city.stats()
	_memory("root_heatmap")
	var folder := _arg("--district").to_utf8_buffer()
	if not folder.is_empty():
		city.city.directory_requested.emit(folder)
		if not await _wait(func() -> bool: return city.data.get("directory") == folder and analytics.data.get("directory") == folder,
			"directory heatmap page"):
			return false
		await _paint()
		_memory("directory_heatmap")
	data.visible_lots = city.data.entries.size()
	data.directory_children = city.data.total
	data.directory_render = city.city.stats()
	data.directory_colors = city.city.scene.analysis.get("colors", {}).size()
	data.rank_items = analytics.ranks.item_count
	var calls := [0]
	analytics.requested.connect(func(_commit: String, _folder: PackedByteArray, _offset: int, _limit: int,
			_days: int, _from: int, _to: int) -> void: calls[0] += 1)
	var camera := city.city.scene.camera.capture_state()
	var before_uploads := city.city.scene.blocks.upload_count
	var transition_ms: Array[float] = []
	var synchronous_ms: Array[float] = []
	_start_frames()
	for index in 21:
		started = Time.get_ticks_usec()
		analytics._choose_metric(3 if index % 2 == 0 else 1)
		synchronous_ms.append(_elapsed(started))
		await _paint()
		transition_ms.append(_elapsed(started))
	data.frames = _finish_frames()
	data.metric_switch_to_paint_ms = transition_ms
	data.metric_switch_synchronous_ms = synchronous_ms
	data.switch_new_queries = calls[0]
	data.switch_transform_uploads = city.city.scene.blocks.upload_count - before_uploads
	return _check(analytics.data.commit == tip and calls[0] == 0 and data.switch_transform_uploads == 0 and
		camera == city.city.scene.camera.capture_state(), "metric switching reissued analysis, re-uploaded transforms or moved the camera")
