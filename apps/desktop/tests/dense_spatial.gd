extends SceneTree

# This fixture deliberately draws every detail batch. Production LOD budgets
# remain intact. Row IDs and edges are copied from the opened Git snapshot.
class DenseWorld extends "res://components/spatial/world.gd":
	func _update_lod() -> void:
		if _chunks.is_empty() or not _detail_visible.is_empty():
			return
		for index in _chunks.size():
			_detail_visible[index] = true
			_pending.append(index)

var bridge := RepositoryBridge.new()
var world: DenseWorld
var frame_count := 180

func _initialize() -> void:
	_run.call_deferred()

func _value(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(name)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else ""

func _job(id: int) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 120000
	while Time.get_ticks_msec() < deadline:
		var event := bridge.poll()
		if event.get("id", 0) == id:
			if not event.ok:
				push_error(event.error)
				return {}
			return event.data
		await process_frame
	return {}

func _frame() -> void:
	await process_frame
	await RenderingServer.frame_post_draw

func _run() -> void:
	if DisplayServer.get_name() == "headless" or _value("--repository").is_empty():
		push_error("Dense spatial measurement needs a visible renderer and --repository.")
		quit(1)
		return
	OS.low_processor_usage_mode = false
	Engine.max_fps = 0
	if not _value("--sample").is_empty():
		frame_count = clampi(_value("--sample").to_int(), 60, 1200)
	print("REPOVERSE_PID ", OS.get_process_id())
	var snapshot := await _job(bridge.open(_value("--repository"), 100000))
	if snapshot.get("count", 0) < 100000:
		push_error("The stress fixture requires at least 100,000 loaded real commits.")
		quit(1)
		return
	var layout := await _job(bridge.spatial(0, false, 1.0))
	if layout.is_empty():
		quit(1)
		return
	world = DenseWorld.new()
	root.add_child(world)
	world.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frame()
	world.set_appearance({"node_size": 0.5, "label_density": 0, "reduced_motion": true})
	var result := {"loaded_commits": snapshot.count, "adapter": RenderingServer.get_video_adapter_name(),
		"engine": Engine.get_version_info().string, "renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(), "screen_hz": DisplayServer.screen_get_refresh_rate(),
		"viewport": [world.viewport.size.x, world.viewport.size.y], "sample_frames": frame_count, "cases": []}
	var counts: Array[int] = [100, 1000, 10000, 50000, 100000]
	var only := _value("--dense-count")
	var measure_viewport := not only.is_empty() and "--frame-only" not in OS.get_cmdline_user_args()
	if not only.is_empty():
		if not only.is_valid_int() or only.to_int() not in counts:
			push_error("Requested density must be one of the five standard cases.")
			quit(1)
			return
		counts.assign([only.to_int()])
		RenderingServer.viewport_set_measure_render_time(world.viewport.get_viewport_rid(), measure_viewport)
	for count: int in counts:
		world.camera.heading = 0.0
		world.camera.pitch = 0.0
		world.camera.set_bounds(AABB(Vector3.ONE * -1000, Vector3.ONE * 2000))
		world.camera.focus(Vector3.ZERO, 600.0, false)
		var data := _fixture(layout, count)
		var start := Time.get_ticks_usec()
		world.set_layout(data, true)
		while world._layout_started != 0:
			await _frame()
		var build_ms := (Time.get_ticks_usec() - start) / 1000.0
		var pixels := await _visible_pixel_centers()
		var stats := world.render_stats()
		if stats.visible_nodes != count or pixels != count or stats.aggregates != 0:
			push_error("Requested %d real nodes but projected %d and rasterized %d distinct centers" % [count, stats.visible_nodes, pixels])
			quit(1)
			return
		var sample := {"requested": count, "rasterized_nodes": pixels, "render": stats,
			"labels": 0, "build_to_frame_ms": build_ms, "vsync": {}}
		if "--workspace-box" in OS.get_cmdline_user_args():
			sample["workspace_box"] = _workspace_box()
			if sample.workspace_box.is_empty():
				quit(1)
				return
		for mode: int in [DisplayServer.VSYNC_ENABLED, DisplayServer.VSYNC_DISABLED]:
			DisplayServer.window_set_vsync_mode(mode)
			for warm in 12:
				await _frame()
			var times: Array[float] = []
			var cpu: Array[float] = []
			var gpu: Array[float] = []
			var previous := Time.get_ticks_usec()
			for frame in frame_count:
				# Subpixel orbit oscillation keeps the whole grid within its margin.
				world.camera.look_by(Vector2(0.07 * cos(float(frame) * 0.2), 0.0))
				await _frame()
				var now := Time.get_ticks_usec()
				times.append((now - previous) / 1000.0)
				previous = now
				if measure_viewport:
					cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(world.viewport.get_viewport_rid()))
					gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(world.viewport.get_viewport_rid()))
			times.sort()
			var metrics := {
				"mode": DisplayServer.window_get_vsync_mode(), "fps": 1000.0 * times.size() / times.reduce(func(a, b): return a + b),
				"p50_ms": times[ceili(times.size() * 0.50) - 1], "p95_ms": times[ceili(times.size() * 0.95) - 1],
				"p99_ms": times[ceili(times.size() * 0.99) - 1], "max_ms": times.back()}
			if not cpu.is_empty():
				cpu.sort()
				gpu.sort()
				metrics["viewport_cpu_p95_ms"] = cpu[ceili(cpu.size() * 0.95) - 1]
				metrics["viewport_gpu_p95_ms"] = gpu[ceili(gpu.size() * 0.95) - 1]
			sample.vsync["on" if mode == DisplayServer.VSYNC_ENABLED else "off"] = metrics
		result.cases.append(sample)
		print("REPOVERSE_MEMORY dense_", count)
		await create_timer(0.30).timeout
	world.clear()
	bridge.close()
	for frame in 8:
		await _frame()
	result["closed"] = world.render_stats()
	print("REPOVERSE_MEMORY closed")
	await create_timer(0.30).timeout
	print("REPOVERSE_BENCH ", JSON.stringify(result))
	quit()

func _workspace_box() -> Dictionary:
	var region := Rect2(world.size * 0.36, world.size * 0.28)
	var selection_world: Variant = world
	var inside := 0
	for point in world.positions:
		if region.has_point(world.camera.unproject_position(point)):
			inside += 1
	var times: Array[float] = []
	var expected := PackedInt32Array()
	for sample in 12:
		var start := Time.get_ticks_usec()
		var picked: PackedInt32Array = selection_world.box_rows(region, 10000)
		times.append((Time.get_ticks_usec() - start) / 1000.0)
		if sample == 0:
			expected = picked
		elif picked != expected:
			push_error("The dense box returned inconsistent rows")
			return {}
	if expected.is_empty() or expected.size() > inside:
		push_error("The dense box did not return a valid set of visible rows")
		return {}
	for row in expected:
		if not region.has_point(world.screen_position_for_row(row)):
			push_error("The dense box included an off-box row")
			return {}
	times.sort()
	return {"width": region.size.x, "height": region.size.y, "projected_centers": inside,
		"selected": expected.size(), "samples": times.size(), "p50_ms": times[5], "p95_ms": times[11],
		"p99_ms": times[11]}

func _fixture(source: Dictionary, count: int) -> Dictionary:
	# Serpentine placement gives each commit a distinct pixel center. A
	# cropped prefix omits edges to rows outside the workload rather than
	# rerouting their endpoints. Co-located endpoints below encode a straight
	# segment in the renderer's four-point polyline format.
	var columns := ceili(sqrt(float(count) * world.size.aspect()))
	var rows := ceili(float(count) / columns)
	var points := PackedVector3Array()
	var bounds := AABB()
	var chunks: Array[Dictionary] = []
	for row in count:
		@warning_ignore("integer_division")
		var y := row / columns
		var x := row % columns if y % 2 == 0 else columns - 1 - row % columns
		var screen := (Vector2(x + 0.5, y + 0.5) / Vector2(columns, rows) * (world.size - Vector2.ONE * 24) + Vector2.ONE * 12).floor() + Vector2.ONE * 0.5
		var point := world.camera.project_position(screen, 600.0)
		points.append(point)
		bounds = bounds.expand(point) if row > 0 else AABB(point, Vector3.ZERO)
		if row % 128 == 0:
			chunks.append({"rows": PackedInt32Array(), "edge_rows": PackedVector2Array(), "edge_points": PackedVector3Array(),
				"bounds": AABB(point, Vector3.ZERO), "center": point})
		var chunk := chunks.back() as Dictionary
		chunk.rows.append(row)
		chunk.bounds = chunk.bounds.expand(point)
	for original: Dictionary in source.chunks:
		for edge: Vector2 in original.edge_rows:
			var child := int(edge.x)
			var parent := int(edge.y)
			if child >= count or parent < 0 or parent >= count:
				continue
			@warning_ignore("integer_division")
			var chunk := chunks[child / 128]
			chunk.edge_rows.append(edge)
			chunk.edge_points.append_array(PackedVector3Array([points[child], points[child], points[parent], points[parent]]))
	for chunk in chunks:
		chunk.center = chunk.bounds.get_center()
		chunk.edge_bounds = chunk.bounds
	return {"position": points, "chunks": chunks, "bounds": bounds, "markers": source.markers.slice(0, count),
		"lanes": source.lanes.slice(0, count), "authors": source.authors.slice(0, count),
		"periods": source.periods.slice(0, count), "regions": source.regions.slice(0, count)}

func _visible_pixel_centers() -> int:
	await _frame()
	var with_nodes := world.viewport.get_texture().get_image()
	for batch: Dictionary in world._detail.values():
		batch.nodes.hide()
	await _frame()
	await _frame()
	var edges_only := world.viewport.get_texture().get_image()
	var count := 0
	for p in world.positions:
		var pixel := Vector2i(world.camera.unproject_position(p))
		# Edge ribbons can cover the exact center of a coplanar marker. Grid
		# spacing gives each node its own disjoint 3x3 footprint.
		var visible := false
		for y in range(-1, 2):
			for x in range(-1, 2):
				var probe := pixel + Vector2i(x, y)
				if with_nodes.get_pixelv(probe) != edges_only.get_pixelv(probe):
					visible = true
					break
			if visible:
				break
		if visible:
			count += 1
	for batch: Dictionary in world._detail.values():
		batch.nodes.show()
	await _frame()
	return count
