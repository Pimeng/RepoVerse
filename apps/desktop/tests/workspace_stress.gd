extends SceneTree

# Exercises overlapping operations through the desktop scene on an actual display.
# Supply the million-commit fixture, a second repository, and an evidence directory.
const Scene = preload("res://scenes/main.tscn")
var app: Variant
var metrics := {}
var capture := ""

func _initialize() -> void:
	_run.call_deferred()

func _arg(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(name)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else ""

func _run() -> void:
	var large := _arg("--repository")
	var next := _arg("--switch-to")
	capture = _arg("--capture")
	if DisplayServer.get_name() == "headless" or large.is_empty() or next.is_empty():
		_fail("requires graphical display, --repository and --switch-to")
		return
	if not capture.is_empty() and DirAccess.make_dir_recursive_absolute(capture) != OK:
		_fail("could not create capture directory")
		return
	create_timer(120).timeout.connect(func() -> void: _fail("timeout"))
	app = Scene.instantiate()
	root.add_child(app)
	app.open_repository(large)
	await app.repository_ready
	while app.inspector.commit_id.is_empty():
		await process_frame
	if app.session.count < 2:
		_fail("expected a populated snapshot")
		return
	app._show_view(1)
	app.history.search.text = "RepoVerse no-match interaction latency probe"
	app.history.run()
	# Wait for a live search before submitting an independent inspector request.
	while app.jobs.has("history") and app.bridge.progress(app.jobs.history.id) < 12:
		await process_frame
	if not app.jobs.has("history"):
		_fail("fixture too small to overlap inspection with search")
		return
	var before := Time.get_ticks_usec()
	var selected: String = app.bridge.graph_id(1)
	app._select(selected)
	await app.selection_ready
	metrics.inspector_during_search_ms = (Time.get_ticks_usec() - before) / 1000.0
	if app.inspector.commit_id != selected or not app.jobs.has("history"):
		_fail("inspection stalled behind the full-text search")
		return
	before = Time.get_ticks_usec()
	app.bridge.cancel(app.jobs.history.id)
	while app.jobs.has("history"):
		await process_frame
	metrics.cancel_to_ui_ms = (Time.get_ticks_usec() - before) / 1000.0
	app._show_view(5)
	await app.spatial.spatial_ready
	app.spatial.player.seek(18)
	app.spatial.player.toggle_play()
	app.refresh_repository()
	app.open_repository(next)
	await app.repository_ready
	while app.inspector.commit_id != app.session.head:
		await process_frame
	if app.repo_path != next or app.spatial.player.playing:
		_fail("refresh and replace installed a stale session")
		return
	app._show_view(5)
	await app.spatial.spatial_ready
	for i in 9:
		app.spatial.request_layout(i % 3, false, 1.0)
		app._show_view(0)
		app._show_view(5)
	while app.jobs.has("spatial"):
		await process_frame
	if app.spatial.layout_choice.selected != 2 or app.spatial.layout_data.is_empty():
		_fail("rapid layout and view changes did not settle")
		return
	for scale in [1.0, 1.5]:
		app._set_scale(scale)
		root.size = root.min_size
		await create_timer(0.3).timeout
		await RenderingServer.frame_post_draw
		var space: Control = app.spatial
		var stack: Rect2 = app.view_stack.get_global_rect()
		var rect := space.get_global_rect()
		if rect.end.x > stack.end.x + 1 or rect.end.y > stack.end.y + 1 or rect.size.x < 450:
			_fail("spatial controls clipped at scale %s: %s in %s" % [scale, rect, stack])
			return
		metrics["window_%.2f" % scale] = {"pixels": str(root.size), "logical_3d": str(rect.size),
			"applied_scale": root.content_scale_factor}
		if not capture.is_empty():
			if root.get_texture().get_image().save_png(capture.path_join("window-%.2f.png" % scale)) != OK:
				_fail("could not save window capture")
				return
	app.spatial.player.slider.value = 12
	app.close_repository()
	await create_timer(0.15).timeout
	if not app.jobs.is_empty() or not app.session.is_empty() or app.spatial.player.count_events() != 0:
		_fail("close during scrubbing left session state")
		return
	# Exercise engine shutdown while Git or the index worker still owns the open request.
	app.open_repository(large)
	while app.jobs.has("snapshot") and app.bridge.progress(app.jobs.snapshot.id) <= 18:
		await process_frame
	if not app.jobs.has("snapshot"):
		_fail("expected one live request at shutdown")
		return
	metrics.shutdown_progress = app.bridge.progress(app.jobs.snapshot.id)
	print("REPOVERSE_STRESS " + JSON.stringify(metrics))
	quit(0)

func _fail(message: String) -> void:
	push_error("RepoVerse workspace stress: " + message)
	quit(1)
