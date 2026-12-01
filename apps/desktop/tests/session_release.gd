extends SceneTree

const Scene = preload("res://scenes/main.tscn")

var app: Variant
var snapshot_generation := 0
var layout_generation := 0
var result := {"cycles": []}

func _initialize() -> void:
	root.unfocusable = true
	_run.call_deferred()

func _value(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(name)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else ""

func _mark(name: String, details: Dictionary) -> void:
	details["godot_static_bytes"] = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	details["object_count"] = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	details["node_count"] = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	details["orphan_nodes"] = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	print("REPOVERSE_MEMORY ", name)

func _run() -> void:
	var directory := _value("--repository")
	var small := _value("--switch-to")
	var cycles := clampi(_value("--release-cycles").to_int(), 1, 5)
	if DisplayServer.get_name() == "headless" or directory.is_empty() or small.is_empty():
		push_error("Use a real display, a million-commit repository and a small switch target.")
		quit(1)
		return
	Engine.max_fps = 60
	create_timer(600.0).timeout.connect(func() -> void:
		push_error("Release observation timed out")
		quit(1))
	app = Scene.instantiate()
	root.add_child(app)
	app.repository_ready.connect(func(_data: Dictionary) -> void: snapshot_generation += 1)
	app.spatial.spatial_ready.connect(func(_stats: Dictionary) -> void: layout_generation += 1)
	print("REPOVERSE_PID ", OS.get_process_id())
	result["adapter"] = RenderingServer.get_video_adapter_name()
	result["renderer"] = RenderingServer.get_current_rendering_method()
	result["engine"] = Engine.get_version_info().string
	result["viewport"] = [root.size.x, root.size.y]
	result["empty"] = {}
	_mark("empty", result.empty)
	await create_timer(0.25).timeout
	for cycle in range(1, cycles + 1):
		var record := {}
		var next_snapshot := snapshot_generation + 1
		app.open_repository(directory)
		while snapshot_generation < next_snapshot:
			await process_frame
		while app.session.count < 1000000:
			next_snapshot = snapshot_generation + 1
			app._more()
			while snapshot_generation < next_snapshot and app.jobs.has("snapshot"):
				await process_frame
			if snapshot_generation < next_snapshot:
				push_error("Expected a complete million-commit snapshot")
				quit(1)
				return
		record["loaded"] = {"total": app.session.count, "cache_status": app.session.cache_status}
		_mark("cycle_%d_loaded" % cycle, record.loaded)
		var next_layout := layout_generation + 1
		app._show_view(5)
		while layout_generation < next_layout:
			await process_frame
		for kind in [1, 2]:
			next_layout = layout_generation + 1
			app.spatial.request_layout(kind, false, 1.0)
			while layout_generation < next_layout:
				await process_frame
		await RenderingServer.frame_post_draw
		record["spatial"] = app.spatial.world.render_stats()
		_mark("cycle_%d_spatial" % cycle, record.spatial)
		await create_timer(0.25).timeout
		app._show_view(0)
		var switched_at := Time.get_ticks_usec()
		next_snapshot = snapshot_generation + 1
		app.open_repository(small)
		while snapshot_generation < next_snapshot:
			await process_frame
		record["switch_ms"] = (Time.get_ticks_usec() - switched_at) / 1000.0
		record["small_count"] = app.session.count
		app.close_repository()
		var closed_at := Time.get_ticks_usec()
		for target_ms: int in [300, 2000, 8000, 30000]:
			var remaining := float(closed_at + target_ms * 1000 - Time.get_ticks_usec()) / 1000000.0
			if remaining > 0:
				await create_timer(remaining).timeout
			var key := "closed_%d" % target_ms
			var stats: Dictionary = app.spatial.world.render_stats()
			stats["elapsed_ms"] = (Time.get_ticks_usec() - closed_at) / 1000.0
			if stats.total != 0 or stats.cached_chunks != 0 or not app.bridge.graph_id(0).is_empty():
				push_error("Closed session retains live graph objects")
				quit(1)
				return
			_mark("cycle_%d_%s" % [cycle, key], stats)
			record[key] = stats
		result.cycles.append(record)
	print("REPOVERSE_BENCH ", JSON.stringify(result))
	quit()
