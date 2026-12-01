extends SceneTree

# The production scene and renderer are exercised with deterministic operations.
# This benchmark measures script-driven workloads on a display, alongside GUI acceptance.
const Scene = preload("res://scenes/main.tscn")
const SELECTED_COUNTS := [100, 1000, 10000]
const MOVE := Vector3(0.8, 1.2, 0.35)

var app: Variant
var spatial: Variant
var world: Variant
var model: Variant


func _initialize() -> void:
	_run.call_deferred()


func _argument(name: String, fallback := "") -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(name)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else fallback


func _run() -> void:
	var repository := _argument("--repository")
	var limit := _argument("--limit", "100000").to_int()
	var samples := clampi(_argument("--sample", "90").to_int(), 30, 600)
	if DisplayServer.get_name() == "headless" or repository.is_empty() or limit < 10000 or limit > 1000000:
		_fail("supply a graphical display, --repository and --limit between 10000 and 1000000")
		return
	if "--no-restore" not in OS.get_cmdline_user_args():
		_fail("add --no-restore to keep benchmark edits isolated from personal workspaces")
		return
	create_timer(420.0).timeout.connect(func() -> void: _fail("timed out"))
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	print("REPOVERSE_PID ", OS.get_process_id())
	app = Scene.instantiate()
	root.add_child(app)
	spatial = app.spatial
	world = spatial.world
	model = spatial.workspace
	await _memory_mark("startup")
	app.open_repository(repository)
	await app.repository_ready
	while app.session.count < limit and app.session.more:
		var old_count: int = app.session.count
		app._more()
		while app.jobs.has("snapshot"):
			await process_frame
		if app.session.count <= old_count:
			break
	if app.session.count < limit:
		_fail("wanted %d loaded commits and reached %d" % [limit, app.session.count])
		return
	app._show_view(app.SPATIAL_VIEW)
	await spatial.spatial_ready
	spatial.player.pause()
	spatial.player.seek(spatial.player.count_events())
	world.set_appearance({"reduced_motion": true})
	var anchor: int = mini(64, app.session.count - 1)
	world.focus_row(anchor)
	await create_timer(0.8).timeout
	await _frame()
	var screen := Rect2(Vector2.ZERO, world.size)
	var visible: PackedInt32Array = world.box_rows(screen, 10000)
	if visible.is_empty():
		_fail("focused region did not expose visible commits")
		return
	anchor = visible[0]
	var all_ids := _batch_ids(visible)
	var anchor_id: String = app.bridge.graph_id(anchor)
	var report := {"loaded_commits": app.session.count, "captured_commits": app.session.covered,
		"viewport": [world.viewport.size.x, world.viewport.size.y], "gpu": RenderingServer.get_video_adapter_name(),
		"renderer": RenderingServer.get_current_rendering_method(), "driver": RenderingServer.get_current_rendering_driver_name(),
		"engine": Engine.get_version_info().string, "screen_hz": DisplayServer.screen_get_refresh_rate(),
		"sample_frames": samples, "loaded_memory": _memory(), "initial_render": world.render_stats(), "cases": []}
	await _memory_mark("loaded")
	var box_samples: Array[float] = []
	for iteration in samples:
		var start := Time.get_ticks_usec()
		var picked: PackedInt32Array = world.box_rows(screen, 10000)
		box_samples.append(_elapsed(start))
		if picked != visible:
			_fail("stable box picked different rows")
			return
		await _frame()
	report.box = {"selected": visible.size(), "cpu_ms": _metrics(box_samples)}
	for requested_mode in [DisplayServer.VSYNC_ENABLED, DisplayServer.VSYNC_DISABLED]:
		DisplayServer.window_set_vsync_mode(requested_mode)
		for warm in 10:
			await _frame()
		var baseline_frames: Array[float] = []
		for iteration in samples:
			var start := Time.get_ticks_usec()
			await _frame()
			baseline_frames.append(_elapsed(start))
		var actual_mode := DisplayServer.window_get_vsync_mode()
		for count: int in SELECTED_COUNTS:
			var ids := all_ids.slice(0, count)
			var start := Time.get_ticks_usec()
			model.select(ids)
			var select_ms := _elapsed(start)
			var case := await _sample_batch(samples, ids, anchor)
			if case.is_empty():
				return
			case.merge({"requested": count, "selected": model.selection.size(), "select_ms": select_ms,
				"requested_vsync": requested_mode, "actual_vsync": actual_mode, "baseline_frame_ms": _metrics(baseline_frames)})
			report.cases.append(case)
			print("REPOVERSE_WORKSPACE_CASE ", JSON.stringify(case))
		await _memory_mark("batches_%d" % requested_mode)
	model.select(all_ids.slice(0, 1000))
	var start := Time.get_ticks_usec()
	if not model.create_workspace("Performance probe", model.selection):
		_fail("cannot open investigation workspace")
		return
	spatial.workspace_switched()
	await _frame()
	var open_ms := _elapsed(start)
	var point: Vector3 = world.position_for_row(anchor)
	var moved: bool = model.move([anchor_id], MOVE)
	var actual: Vector3 = world.position_for_row(anchor)
	var position_error := actual.distance_to(point + MOVE)
	# Local positions can subtract a large base-layout translation in the render projection.
	if not moved or position_error > 0.08:
		_fail("workbench offset was not applied (%s to %s; expected %s)" % [point, actual, point + MOVE])
		return
	var investigation: Dictionary = world.render_stats()
	var memory_open := _memory()
	await _memory_mark("investigation_open")
	start = Time.get_ticks_usec()
	spatial.change_workspace("", true)
	if not model.active_name.is_empty():
		_fail("cannot close investigation workspace")
		return
	await _frame()
	var close_ms := _elapsed(start)
	if not world.edits.rows.is_empty() or world.edits.route_count != 0:
		_fail("closing investigation left detached geometry")
		return
	for frame in 15:
		await _frame()
	report.investigation = {"members": 1000, "open_ms": open_ms, "close_ms": close_ms, "render": investigation,
		"memory_open": memory_open, "memory_closed": _memory(), "closed_routes": world.edits.route_count,
		"position_error": position_error}
	await _memory_mark("investigation_closed")
	app.close_repository()
	for frame in 15:
		await _frame()
	report.closed = {"render": world.render_stats(), "memory": _memory()}
	await _memory_mark("repository_closed")
	var inspection_repo := _argument("--inspection-repository")
	if not inspection_repo.is_empty():
		report.inspection = await _sample_inspection(inspection_repo)
		if report.inspection.is_empty():
			return
	print("REPOVERSE_BENCH ", JSON.stringify(report))
	quit(0)


func _batch_ids(visible: PackedInt32Array) -> PackedStringArray:
	var result := PackedStringArray()
	var seen := {}
	for row in visible:
		if result.size() == 10000:
			break
		result.append(app.bridge.graph_id(row))
		seen[row] = true
	var row := 0
	while result.size() < 10000:
		if not seen.has(row):
			result.append(app.bridge.graph_id(row))
		row += 1
	return result


func _sample_batch(samples: int, ids: PackedStringArray, anchor: int) -> Dictionary:
	var base: Vector3 = world.position_for_row(anchor)
	var start := Time.get_ticks_usec()
	world.workspace_grab.emit(anchor)
	var grab_ms := _elapsed(start)
	var preview_frames: Array[float] = []
	for frame in samples:
		start = Time.get_ticks_usec()
		var delta := MOVE * (0.25 + 0.75 * sin(frame * 0.1))
		world.workspace_preview.emit(delta)
		await _frame()
		preview_frames.append(_elapsed(start))
		if not world.position_for_row(anchor).is_equal_approx(base + delta):
			_fail("drag preview diverged from the anchor offset")
			return {}
	world.workspace_drop.emit(Vector3.ZERO, true)
	if not model.offsets().is_empty() or not world.position_for_row(anchor).is_equal_approx(base):
		_fail("canceled drag left a persistent offset")
		return {}
	var move_ms: Array[float] = []
	var undo_ms: Array[float] = []
	var editing_frames: Array[float] = []
	var route_count := 0
	var limited := false
	var render := {}
	for repeat in maxi(8, samples / 5):
		start = Time.get_ticks_usec()
		if not model.move(ids, MOVE) or not world.position_for_row(anchor).is_equal_approx(base + MOVE):
			_fail("batch move did not displace anchor")
			return {}
		move_ms.append(_elapsed(start))
		await _frame()
		editing_frames.append(_elapsed(start))
		if repeat == 0:
			render = world.render_stats()
			route_count = world.edits.route_count
			limited = world.edits.limited
			if route_count == 0 or world.edits.rows.size() != ids.size():
				_fail("moved commits or connected routes missing from batch")
				return {}
		start = Time.get_ticks_usec()
		if not model.undo() or not world.position_for_row(anchor).is_equal_approx(base):
			_fail("undo did not restore anchor position")
			return {}
		undo_ms.append(_elapsed(start))
		await _frame()
		editing_frames.append(_elapsed(start))
	return {"moved": ids.size(), "grab_ms": grab_ms, "preview_frame_ms": _metrics(preview_frames),
		"move_cpu_ms": _metrics(move_ms), "undo_cpu_ms": _metrics(undo_ms), "edit_frame_ms": _metrics(editing_frames),
		"render": render, "edited_edges": route_count, "edges_limited": limited, "memory": _memory()}


func _sample_inspection(repository: String) -> Array[Dictionary]:
	app.open_repository(repository)
	await app.repository_ready
	if app.session.count < 3:
		_fail("inspection benchmark requires three commits with at least 1,000 file changes each")
		return []
	app._show_view(app.SPATIAL_VIEW)
	await spatial.spatial_ready
	var local: Variant = spatial.local
	var cases: Array[Dictionary] = []
	for row in 3:
		world.focus_row(row)
		var id: String = app.bridge.graph_id(row)
		var start := Time.get_ticks_usec()
		spatial.inspect_row(row)
		while local.selected != id or not local.loaded.has(""):
			if local.selected == id and local.pending.is_empty() and not local.empty_hint.text.is_empty():
				_fail("inspection could not load root directory")
				return []
			await _frame()
		var root_ms := _elapsed(start)
		var changed: int = local.stats.text.get_slice(" ", 0).to_int()
		if changed < 1000:
			_fail("inspection fixture needs at least 1,000 changed files per commit")
			return []
		var folder := _child_directory(local.file_tree.get_root())
		if folder == null:
			_fail("root page did not contain a change directory")
			return []
		start = Time.get_ticks_usec()
		await _open_directory(local, folder)
		var directory_ms := _elapsed(start)
		var leaf := _child_directory(folder)
		if leaf == null:
			_fail("inspection folder did not contain nested changes")
			return []
		start = Time.get_ticks_usec()
		await _open_directory(local, leaf)
		var files_ms := _elapsed(start)
		var children := leaf.get_child_count()
		var prompt := leaf.get_child(children - 1) if children > 0 else null
		var record: Variant = prompt.get_metadata(0) if prompt != null else {}
		if not record is Dictionary or record.get("page", 0) <= 0:
			_fail("the wide directory failed to expose a continuation page")
			return []
		start = Time.get_ticks_usec()
		local._request_page(leaf, record.path, record.page)
		while not local.pending.is_empty():
			await _frame()
		var next_page_ms := _elapsed(start)
		if leaf.get_child_count() <= children:
			_fail("continuing a page did not reveal additional files")
			return []
		cases.append({"commit": id, "files": changed, "initial_page_rows": children - 1,
			"root_ms": root_ms, "directory_ms": directory_ms, "files_ms": files_ms,
			"continuation_ms": next_page_ms})
	local._clear_tree()
	local._load_root()
	if local.pending.is_empty() or not app.jobs.has("inspection"):
		_fail("expected an inspection load to cancel")
		return []
	var start := Time.get_ticks_usec()
	local._cancel()
	await _frame()
	if not local.pending.is_empty() or app.jobs.has("inspection"):
		_fail("inspection cancellation did not release the pending job")
		return []
	cases.back()["cancel_to_frame_ms"] = _elapsed(start)
	return cases


func _child_directory(item: TreeItem) -> TreeItem:
	for child: TreeItem in item.get_children():
		var record: Variant = child.get_metadata(0)
		if record is Dictionary and record.get("directory", false):
			return child
	return null


func _open_directory(local: Variant, item: TreeItem) -> void:
	item.collapsed = false
	local._expand_directory(item)
	while not local.pending.is_empty():
		await _frame()


func _elapsed(start_usec: int) -> float:
	return (Time.get_ticks_usec() - start_usec) / 1000.0


func _frame() -> void:
	OS.low_processor_usage_mode = false
	await process_frame
	await RenderingServer.frame_post_draw


func _metrics(values: Array[float]) -> Dictionary:
	values.sort()
	var long_frames := 0
	for value in values:
		if value > 33.33:
			long_frames += 1
	return {"p50": values[ceili(values.size() * 0.50) - 1], "p95": values[ceili(values.size() * 0.95) - 1],
		"p99": values[ceili(values.size() * 0.99) - 1], "max": values.back(), "samples": values.size(),
		"over_33ms": long_frames}


func _memory() -> Dictionary:
	return {"godot_static_bytes": int(Performance.get_monitor(Performance.MEMORY_STATIC)),
		"video_bytes": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT))}


func _memory_mark(label: String) -> void:
	print("REPOVERSE_MEMORY ", label)
	await create_timer(0.24).timeout


func _fail(message: String) -> void:
	push_error("RepoVerse workspace performance: " + message)
	quit(1)
