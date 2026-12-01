extends SceneTree
## Exercises the production scene with a real renderer; launch with scripts/code_world_gui.py.

const Scene = preload("res://scenes/main.tscn")
var app: Variant
var work: Variant
var stats := {}
var results := {}
var failed := false
var capture_dir := ""
var samples := PackedFloat64Array()
var measuring := false
var last_tick := 0

func _initialize() -> void:
	_run.call_deferred()

func arg(key: String, fallback := "") -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(key)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback

func require(condition: bool, message: String) -> bool:
	if not condition:
		failed = true
		push_error(message)
		quit(1)
	return condition

func settled() -> void:
	while not app.jobs.is_empty() and not failed:
		await process_frame
	await process_frame
	await RenderingServer.frame_post_draw

func tick() -> void:
	var now := Time.get_ticks_usec()
	if measuring and last_tick > 0:
		samples.append((now - last_tick) / 1000.0)
	last_tick = now

func elapsed(start: int) -> float:
	return (Time.get_ticks_usec() - start) / 1000.0

func frame_stats(values: PackedFloat64Array) -> Dictionary:
	values.sort()
	var count := values.size()
	var long_frames := 0
	for v in values:
		long_frames += int(v > 33.33)
	if count == 0:
		return {}
	return {"n": count, "p50": values[ceili(count * 0.5) - 1], "p95": values[ceili(count * 0.95) - 1],
		"p99": values[ceili(count * 0.99) - 1], "over_33ms": long_frames, "max": values[-1]}

func shot(name: String) -> void:
	if capture_dir.is_empty():
		return
	await RenderingServer.frame_post_draw
	require(root.get_texture().get_image().save_png(capture_dir.path_join(name + ".png")) == OK, "Saving screenshot failed")

func _run() -> void:
	if not require(DisplayServer.get_name() != "headless", "Code World GUI requires a display."):
		return
	root.unfocusable = true
	Engine.max_fps = 0
	process_frame.connect(tick)
	var watchdog := create_timer(180)
	watchdog.timeout.connect(func() -> void: require(false, "Timed out at " + str(stats.keys())))
	capture_dir = arg("--capture")
	app = Scene.instantiate()
	root.add_child(app)
	work = app.code_world
	app.query_ready.connect(func(kind: String, data: Dictionary) -> void: results[kind] = data)
	print("REPOVERSE_PID ", OS.get_process_id())
	print("REPOVERSE_MEMORY empty")
	stats.adapter = RenderingServer.get_video_adapter_name()
	stats.renderer = RenderingServer.get_current_rendering_method()
	stats.vsync = DisplayServer.window_get_vsync_mode()
	stats.window = [root.size.x, root.size.y]
	stats.engine = Engine.get_version_info().string
	app.open_repository(arg("--repository"))
	await settled()
	if not require(not app.session.is_empty(), "Repository open failed"):
		return
	var commit: String = app.bridge.resolve_id(arg("--snapshot", "HEAD"))
	app._select(commit)
	app.left.buttons[5].pressed.emit()
	await settled()
	var camera: Dictionary = app.spatial.world.camera.capture_state()
	await shot("commit-explorer")
	var start := Time.get_ticks_usec()
	app.left.buttons[6].pressed.emit()
	await settled()
	if not require(work.data.get("commit") == commit, "Code World opened the wrong version: " + work.status.text):
		return
	stats.first_frame_ms = elapsed(start)
	stats.commit = commit
	stats.root = work.city.stats()
	await shot("city")
	var path := arg("--find-file").to_utf8_buffer()
	var dir := path.slice(0, path.rfind(47)) if path.has(47) else PackedByteArray()
	start = Time.get_ticks_usec()
	work.city.directory_requested.emit(dir)
	await settled()
	if not require(work.data.directory == dir, "Directory drill-down failed"):
		return
	stats.directory_ms = elapsed(start)
	start = Time.get_ticks_usec()
	work.open_search(arg("--find-file"))
	await settled()
	var found: Dictionary = results.get("code_search", {})
	if not require(found.get("total", 0) >= 1, "Search missed the requested real file"):
		return
	stats.search_ms = elapsed(start)
	stats.files = found.file_count
	stats.directories = found.directory_count
	var hit := -1
	for i in found.entries.size():
		if found.entries[i].path == path:
			hit = i
			break
	if not require(hit >= 0, "Search lost the raw file path"):
		return
	work.search.choose(hit)
	await settled()
	if not require(work.data.directory == dir and work.data.offset == found.entries[hit].offset and not work.city.selected.is_empty(), "Search locate missed its page or selection"):
		return
	start = Time.get_ticks_usec()
	work.city.preview_requested.emit(commit, path)
	await settled()
	if not require(work.preview.visible and not work.editor.text.is_empty(), "Historical source preview failed: " + work.file_label.text):
		return
	stats.preview_ms = elapsed(start)
	work.preview.hide()
	work.city.research_requested.emit(commit, path)
	if not require(work.records.size() == 1 and work.records[0].path == path, "Typed research record lost its identity"):
		return
	work._recall(0)
	await settled()
	var district: PackedByteArray = arg("--deep-directory", dir.get_string_from_utf8()).to_utf8_buffer()
	work.city.directory_requested.emit(district)
	await settled()
	work.city.scene.fit(false)
	await create_timer(0.4).timeout
	stats.district = work.city.stats()
	stats.district_entries = work.data.total
	var bounds := Rect2(Vector2.ZERO, work.city.scene.size)
	start = Time.get_ticks_usec()
	var keys: Dictionary = work.city.scene.blocks.box_keys(work.city.scene.camera, bounds)
	stats.box_ms = elapsed(start)
	if not require(not keys.is_empty(), "Empty marquee on drawn district"):
		return
	work.city.scene.boxed.emit(keys, false)
	stats.box_total_ms = elapsed(start)
	stats.selected = work.city.selected.size()
	await shot("district")
	print("REPOVERSE_MEMORY district")
	measuring = true
	samples.clear()
	last_tick = 0
	for i in 91:
		work.city.scene.camera.look_by(Vector2(0.5, 0.0))
		await process_frame
	stats.orbit_frames_ms = frame_stats(samples.duplicate())
	measuring = false
	var older: String = work.data.parent
	if not older.is_empty():
		start = Time.get_ticks_usec()
		work.load_view(older, "", district, 0)
		await settled()
		if not require(work.data.commit == older and work.directory == district, "Large-directory switch lost its version"):
			return
		stats.district_switch_ms = elapsed(start)
		work.load_view(commit, "", district, 0)
		await settled()
	work.city.directory_requested.emit(PackedByteArray())
	await settled()
	work.player._choose_path()
	await process_frame
	var popup: Window = work.player.path_dialog
	if not require(popup.size.y <= root.size.y and popup.get_ok_button().is_visible_in_tree(), "Path dialog confirmation exceeds viewport"):
		return
	popup.hide()
	start = Time.get_ticks_usec()
	work.player.path_requested.emit(PackedStringArray(), 4, 1)
	await settled()
	var ids: PackedStringArray = work.player.ids
	if not require(not ids.is_empty() and ids[-1] == commit and work.revision_id == ids[0], "Ancestry replay endpoints incorrect"):
		return
	stats.path = Array(ids)
	stats.path_ms = elapsed(start)
	if ids.size() > 1:
		samples.clear()
		last_tick = 0
		measuring = true
		work.player.speed.select(3)
		work.player.play_button.pressed.emit()
		while work.player.playing:
			await process_frame
		await settled()
		measuring = false
		stats.playback_frames_ms = frame_stats(samples.duplicate())
		if not require(work.revision_id == commit, "Playback stopped on the wrong commit"):
			return
		work.player.reverse.pressed.emit()
		work.player.toggle()
		await create_timer(0.11).timeout
		work.player.pause()
		await settled()
		var held: String = work.revision_id
		work.city.scene.camera.look_by(Vector2(14, 3))
		await create_timer(0.15).timeout
		if not require(work.revision_id == held and not work.player.playing, "Camera takeover advanced paused playback"):
			return
		work.player.seek(0)
		work.player.seek(ids.size() - 1)
		await settled()
		if not require(work.revision_id == commit and work.player.cursor == ids.size() - 1, "Stale seek replaced final cursor"):
			return
		var base: String = ids[ids.size() - 2]
		var cmp_dir: PackedByteArray = arg("--compare-directory").to_utf8_buffer()
		start = Time.get_ticks_usec()
		work.load_view(commit, base, cmp_dir, 0)
		await settled()
		if not require(work.data.comparison and work.data.from == base and work.data.commit == commit, "Comparison endpoints changed"):
			return
		stats.layer_ms = elapsed(start)
		work.city.set_view_mode("side")
		await create_timer(0.45).timeout
		await shot("layers")
		work.city.set_view_mode("overlay")
		await create_timer(0.45).timeout
		await shot("overlay")
		if arg("--exercise") == "fixture":
			var pair: Dictionary = {}
			for item: Dictionary in work.data.entries:
				if item.status == "modified" and item.kind == "blob":
					pair = item
					break
			if not require(not pair.is_empty(), "Expected modified fixture file"):
				return
			work.city.diff_requested.emit(base, commit, pair.old_path, pair.new_path)
			await settled()
			if not require(app.view == 4 and app.diff.raw.contains("fahrenheit"), "Changed file did not open its real patch"):
				return
			await shot("diff")
			app.diff.return_to_space.pressed.emit()
			await settled()
			if not require(app.view == 6 and work.revision_id == commit, "Diff returned to the wrong workspace"):
				return
			work.load_view(ids[1], ids[2], "src".to_utf8_buffer(), 0)
			await settled()
			if not require(work.data.entries.any(func(e: Dictionary) -> bool: return e.status == "renamed" and e.old_path != e.new_path), "Reversed comparison lost Git rename"):
				return
	work.leave()
	await settled()
	if not require(app.view == 5 and app.selected == commit and app.spatial.world.camera.capture_state() == camera, "Return lost the original commit camera"):
		return
	stats.returned = true
	app.open_repository(arg("--switch-to"))
	await settled()
	app.left.buttons[6].pressed.emit()
	await settled()
	if not require(work.revision_id == app.selected and work.records.is_empty(), "Repository switch retained Code World data"):
		return
	app.close_repository()
	await create_timer(2.0).timeout
	if not require(work.data.is_empty() and work.city.scene.blocks.items.is_empty(), "Closed city retains visible objects"):
		return
	print("REPOVERSE_MEMORY closed_2s")
	print("REPOVERSE_BENCH ", JSON.stringify(stats))
	quit(0)

