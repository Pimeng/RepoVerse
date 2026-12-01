extends SceneTree

const Scene = preload("res://scenes/main.tscn")

var app: Variant
var spatial: Variant
var world: Variant
var player: Variant
var snapshot := {}
var first_draw_us := -1
var layout_result := {}
var layout_generation := 0
var snapshot_generation := 0
var snapshot_ready_us := 0

func _initialize() -> void:
	_run.call_deferred()

func _argument(name: String) -> String:
	var arguments := OS.get_cmdline_user_args()
	var index := arguments.find(name)
	return arguments[index + 1] if index >= 0 and index + 1 < arguments.size() else ""

func _run() -> void:
	var repository := _argument("--repository")
	if DisplayServer.get_name() == "headless" or repository.is_empty():
		_fail("requires a real display and --repository DIRECTORY")
		return
	var frames := clampi(_argument("--sample").to_int(), 60, 1200) if not _argument("--sample").is_empty() else 180
	var limit_arg := _argument("--limit")
	var limit := limit_arg.to_int() if not limit_arg.is_empty() else 0
	if not limit_arg.is_empty() and (not limit_arg.is_valid_int() or limit < 1 or limit > 1000000):
		_fail("--limit must be between 1 and 1000000")
		return
	var capture := _argument("--capture")
	if not capture.is_empty() and DirAccess.make_dir_recursive_absolute(capture) != OK and not DirAccess.dir_exists_absolute(capture):
		_fail("cannot create screenshot directory")
		return
	create_timer(420.0 if limit > 0 else 150.0).timeout.connect(func() -> void: _fail("graphical benchmark timed out"))
	Engine.max_fps = 0
	var tour := "--tour" in OS.get_cmdline_user_args()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED if tour else DisplayServer.VSYNC_ENABLED)
	app = Scene.instantiate()
	root.add_child(app)
	spatial = app.spatial
	world = spatial.world
	player = spatial.player
	app.repository_ready.connect(_repository_ready)
	app.first_graph_paint.connect(func(usec: int) -> void: first_draw_us = usec)
	spatial.spatial_ready.connect(_spatial_ready)
	print("REPOVERSE_PID ", OS.get_process_id())
	await _mark_memory("empty_start")
	var start := Time.get_ticks_usec()
	app.open_repository(repository)
	while snapshot_generation < 1 or first_draw_us < 0 or app.inspector.commit_id.is_empty():
		await process_frame
	var first_2d_ms := (snapshot_ready_us - start) / 1000.0
	var inspector_2d_ms := (Time.get_ticks_usec() - start) / 1000.0
	var initial_draw_us := first_draw_us
	var initial_count: int = snapshot.count
	var initial_history := _history_metrics()
	var pages: Array[Dictionary] = []
	if limit > initial_count:
		pages = await _load_until(limit)
		if snapshot.count < limit:
			_fail("Load more reached %d commits, below the requested %d" % [snapshot.count, limit])
			return
	if snapshot.count < 2:
		_fail("benchmark requires at least two loaded commits")
		return
	if tour:
		await _tour()
		return
	var result := {
		"count": snapshot.count, "lanes": snapshot.lanes, "mode": DisplayServer.get_name(),
		"git": snapshot.git, "has_more": snapshot.more, "shallow": snapshot.shallow,
		"missing_parents": snapshot.missing,
		"engine": Engine.get_version_info().string, "screen_hz": DisplayServer.screen_get_refresh_rate(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"renderer": RenderingServer.get_current_rendering_method(),
		"rendering_driver": RenderingServer.get_current_rendering_driver_name(),
		"vsync_requested": "enabled", "vsync_mode": DisplayServer.window_get_vsync_mode(),
		"viewport": "%dx%d" % [root.size.x, root.size.y], "sample_frames": frames,
		"native_2d_layout_ms": snapshot.layout_ms, "first_2d_ms": first_2d_ms,
		"initial_history": initial_history,
		"first_2d_with_inspector_ms": inspector_2d_ms,
		"2d_first_draw_cpu_ms": initial_draw_us / 1000.0,
	}
	if limit > 0:
		result["requested_count"] = limit
		result["initial_count"] = initial_count
		result["load_more_pages"] = pages
		var load_more_total := 0.0
		for page in pages:
			load_more_total += page.elapsed_ms
		result["load_more_total_ms"] = load_more_total
	result["2d_frames"] = await _sample_frames(frames, _move_2d)
	await _mark_memory("2d")
	start = Time.get_ticks_usec()
	app._show_view(5)
	while layout_generation < 1:
		await process_frame
	await _render_frame()
	result["first_3d_ms"] = (Time.get_ticks_usec() - start) / 1000.0
	result["space_viewport"] = "%dx%d" % [world.viewport.size.x, world.viewport.size.y]
	result["temporal_river"] = _layout_metrics()
	var first_stats: Dictionary = world.render_stats()
	if first_stats.total != snapshot.count or first_stats.submitted_aggregates + first_stats.submitted_nodes == 0:
		_fail("3D layout does not match the shared snapshot")
		return
	world.fit()
	await _wait_camera()
	if not capture.is_empty():
		if not await _save(capture.path_join("spatial-river.png")):
			return
	result["3d_overview_frames"] = await _sample_frames(frames, _orbit)
	result["overview_render"] = world.render_stats()
	if snapshot.count >= 10000:
		result["expanded_aggregate_commits"] = _test_aggregate()
		if result.expanded_aggregate_commits < 2:
			_fail("no visible multi-commit aggregate could be expanded")
			return
		await _wait_camera()
		result["expanded_aggregate_render"] = world.render_stats()
		if result.expanded_aggregate_render.visible_nodes < 2:
			_fail("expanded aggregate did not yield selectable commit detail")
			return
	var probe := clampi(int(snapshot.count) / 6, 1, int(snapshot.count) - 1)
	var point := await _focus_point(probe)
	var picked: int = world.pick_row(point)
	if point.x < 0.0 or picked != probe:
		_fail("focused row %d projected to %s and picked %d at distance %.3f (%s)" % [
			probe, point, picked, world.camera.distance, world.render_stats()])
		return
	result["picking"] = _measure_pick(point)
	result["detail_render"] = world.render_stats()
	await _mark_memory("3d_detail")
	result["3d_detail_frames"] = await _sample_frames(frames, _orbit)
	result["timeline_jump"] = await _measure_seek(20)
	player.seek(player.rank_for(probe))
	player.toggle_play()
	var selected: String = app.selected
	var before: int = player.cursor
	result["3d_playback_frames"] = await _sample_frames(frames, _orbit)
	player.pause()
	if app.selected != selected or player.cursor <= before:
		_fail("playback did not advance independently of selection")
		return
	result["playback_events"] = player.cursor - before
	result["playback_render"] = world.render_stats()
	if not await _verify_camera_follow(probe, selected):
		return
	player.seek(player.count_events())
	if not await _verify_interaction(probe, capture):
		return
	if not capture.is_empty():
		if not await _save(capture.path_join("spatial-detail.png")):
			return
		spatial.local.toggle()
		while app.jobs.has("changes"):
			await process_frame
		if not await _save(capture.path_join("spatial-inspection.png")):
			return
		spatial.local.toggle()
		player.seek(player.rank_for(probe) + 1)
		if not await _save(capture.path_join("spatial-playback.png")):
			return
		player.seek(player.count_events())
	result["branch_tree"] = await _switch_layout(1, false)
	if not capture.is_empty() and not await _save(capture.path_join("spatial-tree.png")):
		return
	result["galaxy"] = await _switch_layout(2, false)
	if not capture.is_empty():
		spatial._action(13)
		if not await _save(capture.path_join("spatial-galaxy.png")):
			return
	if limit > 0:
		if not await _verify_date_and_stats():
			return
		result["verified_date_and_stats_dialogs"] = true
	app._show_view(0)
	await _settle(12)
	result["hidden_3d_render"] = world.render_stats()
	result["hidden_3d_render"]["rendering_paused"] = world.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED
	await _mark_memory("2d_after_3d")
	var switch_to := _argument("--switch-to")
	if not switch_to.is_empty():
		start = Time.get_ticks_usec()
		var next_generation := snapshot_generation + 1
		app.open_repository(switch_to)
		while snapshot_generation < next_generation:
			await process_frame
		result["repository_switch_ms"] = (Time.get_ticks_usec() - start) / 1000.0
		await _mark_memory("switched")
	app.close_repository()
	await _settle(12)
	result["closed_render"] = world.render_stats()
	if result.closed_render.total != 0 or result.closed_render.cached_chunks != 0 or not app.bridge.graph_id(0).is_empty():
		_fail("closing a repository left spatial resources resident")
		return
	await _mark_memory("closed")
	print("REPOVERSE_BENCH " + JSON.stringify(result))
	quit(0)

func _repository_ready(data: Dictionary) -> void:
	snapshot = data
	snapshot_ready_us = Time.get_ticks_usec()
	snapshot_generation += 1

func _spatial_ready(stats: Dictionary) -> void:
	layout_result = stats
	layout_generation += 1

func _load_until(limit: int) -> Array[Dictionary]:
	var pages: Array[Dictionary] = []
	while int(snapshot.count) < limit and snapshot.more:
		var previous_count: int = snapshot.count
		var expected := snapshot_generation + 1
		var start := Time.get_ticks_usec()
		app._more()
		while snapshot_generation < expected and app.jobs.has("snapshot"):
			await process_frame
		if snapshot_generation < expected or int(snapshot.count) <= previous_count:
			break
		var page := _history_metrics()
		page.merge({"count": snapshot.count, "limit": app.limit,
			"elapsed_ms": (Time.get_ticks_usec() - start) / 1000.0})
		pages.append(page)
		print("REPOVERSE_PAGE " + JSON.stringify(page))
	return pages

func _history_metrics() -> Dictionary:
	var metrics := {}
	for field in ["open_ms", "history_ms", "topology_ms", "layout_ms", "bridge_ms", "cache_hits",
			"cache_misses", "cache_bytes", "cache_status"]:
		if snapshot.has(field):
			metrics[field] = snapshot[field]
	return metrics

func _layout_metrics() -> Dictionary:
	return {
		"layout_ms": spatial.layout_data.layout_ms,
		"index_ms": spatial.layout_data.index_ms,
		"bridge_ms": spatial.layout_data.get("bridge_ms", 0.0),
		"main_thread_build_ms": layout_result.get("build_ms", 0.0),
	}

func _switch_layout(kind: int, actual: bool) -> Dictionary:
	var selected: String = app.selected
	var expected := layout_generation + 1
	var start := Time.get_ticks_usec()
	spatial.request_layout(kind, actual, 1.0)
	while layout_generation < expected:
		await process_frame
	await _render_frame()
	var result := _layout_metrics()
	result["first_frame_ms"] = (Time.get_ticks_usec() - start) / 1000.0
	if app.selected != selected:
		_fail("layout switch changed the current selection")
	world.fit()
	await _wait_camera()
	result["render"] = world.render_stats()
	return result

func _move_2d(index: int) -> void:
	app.graph.zoom = 0.82 + sin(index * 0.15) * 0.14
	app.graph.offset.y = maxf(0.0, float(index) * minf(6.0, float(snapshot.count) / 180.0))
	app.graph._changed()

func _orbit(index: int) -> void:
	world.camera.look_by(Vector2(2.5 * cos(index * 0.034), 1.0 * sin(index * 0.028)))

func _sample_frames(count: int, action: Callable) -> Dictionary:
	var times: Array[float] = []
	await _render_frame()
	var previous := Time.get_ticks_usec()
	for index in count:
		action.call(index)
		await _render_frame()
		var current := Time.get_ticks_usec()
		times.append((current - previous) / 1000.0)
		previous = current
	var result := _distribution(times)
	result["fps"] = 1000.0 / result.mean_ms
	return result

func _measure_pick(point: Vector2) -> Dictionary:
	var times: Array[float] = []
	for index in 100:
		var offset := Vector2(sin(index * 0.6), cos(index * 0.3)) * 3.0
		var start := Time.get_ticks_usec()
		world.pick_row(point + offset)
		times.append((Time.get_ticks_usec() - start) / 1000.0)
	return _distribution(times)

func _measure_seek(count: int) -> Dictionary:
	var cpu: Array[float] = []
	var rendered: Array[float] = []
	var events: int = player.count_events()
	for index in count:
		var start := Time.get_ticks_usec()
		player.seek(roundi(events * (0.1 if index % 2 == 0 else 0.9)))
		cpu.append((Time.get_ticks_usec() - start) / 1000.0)
		await _render_frame()
		rendered.append((Time.get_ticks_usec() - start) / 1000.0)
	return {"cpu": _distribution(cpu), "to_frame": _distribution(rendered)}

func _distribution(times: Array[float]) -> Dictionary:
	times.sort()
	var total := 0.0
	for time in times:
		total += time
	return {"mean_ms": total / times.size(), "p50_ms": times[ceili(times.size() * 0.5) - 1],
		"p95_ms": times[ceili(times.size() * 0.95) - 1], "p99_ms": times[ceili(times.size() * 0.99) - 1],
		"max_ms": times.back()}

func _verify_interaction(row: int, capture: String) -> bool:
	var point := await _focus_point(row)
	if point.x < 0.0:
		_fail("could not focus a row for the interaction test")
		return false
	_click(point)
	var expected: String = app.bridge.graph_id(row)
	if app.selected != expected:
		_fail("mouse click did not select the focused commit")
		return false
	app._show_view(0)
	if app.selected != expected or app.graph.selected != row:
		_fail("2D view did not retain the Space selection")
		return false
	app._show_view(5)
	while app.inspector.commit_id != expected:
		await process_frame
	world.camera.focus(world.position_for_row(row), 14.0, false)
	await _wait_camera()
	spatial.camera_choice.select(1)
	spatial.camera_choice.item_selected.emit(1)
	if not world.camera.capture_flight():
		_fail("free flight could not capture the pointer")
		return false
	var picked := {"row": -1}
	world.commit_picked.connect(func(hit: int, _focus: bool, _additive: bool) -> void: picked.row = hit, CONNECT_ONE_SHOT)
	var reticle_click := InputEventMouseButton.new()
	reticle_click.button_index = MOUSE_BUTTON_LEFT
	reticle_click.pressed = true
	world._input(reticle_click)
	if picked.row != row:
		_fail("free-flight center reticle did not pick the aimed commit")
		return false
	if not capture.is_empty() and not await _save(capture.path_join("spatial-flight.png")):
		return false
	var before: Vector3 = world.camera.global_position
	var forward := InputEventKey.new()
	forward.physical_keycode = KEY_W
	forward.pressed = true
	Input.parse_input_event(forward)
	await _settle(12)
	forward.pressed = false
	Input.parse_input_event(forward)
	var moved: bool = world.camera.global_position.distance_to(before) > 0.01
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	world._input(escape)
	var released: bool = not world.camera.captured
	spatial.camera_choice.select(0)
	spatial.camera_choice.item_selected.emit(0)
	if not moved or not released:
		_fail("free flight motion or Escape release failed")
		return false
	await _focus_point(row)
	return true

func _focus_point(row: int) -> Vector2:
	world.focus_row(row)
	var deadline := Time.get_ticks_msec() + 2300
	while Time.get_ticks_msec() < deadline:
		await _render_frame()
		if world.camera.distance > world.camera._goal_distance + 0.3 or world.camera.pivot.distance_to(world.position_for_row(row)) > 0.3:
			continue
		var point: Vector2 = world.screen_position_for_row(row)
		if point.x >= 0.0 and world.pick_row(point) == row:
			return point
	return world.screen_position_for_row(row)

func _click(point: Vector2) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = point
	click.pressed = true
	world._gui_input(click)
	click.pressed = false
	world._gui_input(click)

func _test_aggregate() -> int:
	var selection: String = app.selected
	for index: int in world._overview_ids:
		var chunk: Dictionary = world._chunks[index]
		if chunk.rows.size() < 2:
			continue
		var point: Vector2 = world.camera.unproject_position(chunk.center)
		var hit: Dictionary = world._pick(point)
		# Projected centers can be covered by a closer aggregate. Verify
		# expansion of the visible group actually under this pointer.
		if not hit.has("chunk"):
			continue
		var expected: int = world._chunks[hit.chunk].rows.size()
		if expected < 2:
			continue
		var observed := {"count": 0}
		world.aggregate_focused.connect(func(count: int) -> void: observed.count = count, CONNECT_ONE_SHOT)
		_click(point)
		return observed.count if selection == app.selected and observed.count == expected else 0
	return 0

func _verify_date_and_stats() -> bool:
	var times: PackedInt64Array = player.indexes.committer.times
	var rank := 0
	while rank + 1 < times.size() and times[rank + 1] <= times[rank] + 1:
		rank += 1
	if rank + 1 >= times.size():
		_fail("date dialog validation needs a gap between recorded events")
		return false
	var target := times[rank] + 1
	var term := Time.get_datetime_string_from_unix_time(target) + "Z"
	player._jump_dialog()
	var dialog: ConfirmationDialog = player.get_child(player.get_child_count() - 1)
	var field: LineEdit
	for child in dialog.get_children():
		if child is LineEdit:
			field = child
			break
	if not is_instance_valid(field):
		_fail("jump date dialog has no input field")
		return false
	await _render_frame()
	field.text = term
	dialog.confirmed.emit()
	if player.clock != target or player.cursor != rank + 1:
		_fail("date input did not preserve the exact instant and event prefix")
		return false
	await _render_frame()
	spatial.slices.open_panel()
	while app.jobs.has("slice"):
		await process_frame
	await _render_frame()
	spatial.slices.refresh_viewport_count()
	var counts: Dictionary = world.render_stats()
	var label := "Visible commits %d · Aggregate markers %d" % [counts.visible_nodes, counts.aggregates]
	var shown: bool = spatial.slices.dialog.visible and spatial.slices.visible_count.text == label
	spatial.slices.dialog.hide()
	if not shown:
		_fail("slice dialog did not report current viewport counts")
	return shown

func _verify_camera_follow(row: int, inspector_id: String) -> bool:
	var before: Vector3 = world.camera.global_position
	player.seek(maxi(1, player.rank_for(row) - 7))
	spatial.follow.button_pressed = true
	await _settle(45)
	var moved: bool = world.camera.global_position.distance_to(before) > 0.01
	world.camera.look_by(Vector2(3.0, 0.8))
	if not moved or spatial.follow.button_pressed or app.selected != inspector_id:
		_fail("optional automatic camera or manual takeover changed state unexpectedly")
		return false
	return true

func _tour() -> void:
	app._show_view(5)
	while layout_generation < 1:
		await process_frame
	world.reset_camera()
	for index in 45:
		_orbit(index)
		await _render_frame()
	if snapshot.count >= 10000:
		if _test_aggregate() < 2:
			_fail("tour could not expand a visible aggregate")
			return
		await _wait_camera()
		if world.render_stats().visible_nodes < 2:
			_fail("expanded aggregate did not yield selectable commit detail")
			return
	var row := maxi(0, mini(20, snapshot.count - 1))
	app._select(app.bridge.graph_id(row))
	world.focus_row(row)
	await _settle(35)
	player.seek(maxi(0, player.rank_for(row) - 12))
	player.toggle_play()
	for index in 105:
		_orbit(index)
		await _render_frame()
	player.pause()
	player.seek(player.count_events())
	await _switch_layout(0, true)
	for index in 30:
		_orbit(index)
		await _render_frame()
	await _switch_layout(1, false)
	for index in 45:
		_orbit(index)
		await _render_frame()
	await _switch_layout(2, false)
	spatial._action(13)
	for index in 45:
		_orbit(index)
		await _render_frame()
	quit(0)

func _render_frame() -> void:
	OS.low_processor_usage_mode = false
	await process_frame
	await RenderingServer.frame_post_draw

func _settle(frames: int) -> void:
	for index in frames:
		await _render_frame()

func _wait_camera() -> void:
	var deadline := Time.get_ticks_msec() + 2800
	var camera: Camera3D = world.camera
	var tolerance := maxf(0.3, world.camera._goal_distance * 0.002)
	while camera.is_processing() and Time.get_ticks_msec() < deadline:
		if absf(world.camera.distance - world.camera._goal_distance) < tolerance \
			and world.camera.pivot.distance_to(world.camera._destination) < tolerance:
			break
		await _render_frame()
	# Give the throttled frustum pass time to adopt the settled camera.
	var until := Time.get_ticks_msec() + 55
	while Time.get_ticks_msec() < until:
		await _render_frame()

func _save(path: String) -> bool:
	await _settle(6)
	var error := root.get_texture().get_image().save_png(path)
	if error != OK:
		_fail("could not save %s (%s)" % [path, error_string(error)])
		return false
	return true

func _mark_memory(label: String) -> void:
	print("REPOVERSE_MEMORY ", label)
	await create_timer(0.24).timeout

func _fail(message: String) -> void:
	push_error("RepoVerse graphical scenario: " + message)
	quit(1)
