extends SceneTree

const Main = preload("res://scripts/main.gd")
const Config = preload("res://scripts/config.gd")
const Scene = preload("res://scenes/main.tscn")
var app: Main
var first_draw := -1
var first_use := -1
var snapshot := {}
var start := 0
var generation := 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var arguments := OS.get_cmdline_user_args()
	var index := arguments.find("--scenario")
	if index < 0 or index + 2 >= arguments.size():
		_fail("supply --scenario smoke|bench|capture and a repository path")
		return
	var mode := arguments[index + 1]
	var repository := arguments[index + 2]
	create_timer(90.0).timeout.connect(func() -> void: _fail("desktop scenario timed out"))
	app = Scene.instantiate()
	root.add_child(app)
	app.repository_ready.connect(func(data: Dictionary) -> void:
		generation += 1
		snapshot = data
		first_use = Time.get_ticks_usec() - start)
	app.first_graph_paint.connect(func(usec: int) -> void: first_draw = usec)
	if mode == "capture" and index + 3 < arguments.size():
		if not await _save_frame(arguments[index + 3].path_join("welcome.png")):
			return
	start = Time.get_ticks_usec()
	app.open_repository(repository)
	while generation < 1 or first_draw < 0 or app.inspector.commit_id.is_empty():
		await process_frame
	if mode == "smoke":
		await _smoke(repository)
	elif mode == "capture" and index + 3 < arguments.size():
		var diff_commit := arguments[index + 4] if index + 4 < arguments.size() else ""
		await _capture(arguments[index + 3], diff_commit)
	elif mode == "bench":
		var next := arguments[index + 3] if index + 3 < arguments.size() else ""
		await _benchmark(repository, next)
	else:
		_fail("unknown desktop scenario")

func _smoke(repository: String) -> void:
	if snapshot.count < 1 or app.bridge.graph_id(0).is_empty():
		_fail("native graph is empty")
		return
	var id: String = app.selected
	if app.graph._map_visible() and app.graph._hit(app.graph._map_rect().get_center()) != -1:
		_fail("the minimap intercepted an underlying commit row incorrectly")
		return
	app._show_view(1)
	await _query("history")
	if app.history.entries.is_empty() or app.history.entries[0].id != id:
		_fail("history does not share graph selection")
		return
	app._show_view(3)
	var tree := await _query("tree")
	var file := {}
	for entry: Dictionary in tree.entries:
		if entry.name == "README.md":
			file = entry
			break
	if file.is_empty():
		_fail("smoke fixture needs a README.md commit")
		return
	await process_frame
	app.files.browser.get_root().get_first_child().select(0)
	app.files._selected()
	var preview := await _query("preview")
	if preview.get("text", "").is_empty():
		_fail("preview did not read a text blob")
		return
	app._show_view(4)
	app.diff.open(app.inspector.compare_from, id)
	var difference := await _query("diff")
	if difference.count < 1 or not difference.patch.begins_with("diff --git"):
		_fail("diff did not transfer a Git patch")
		return
	if not difference.changes[0].has("line"):
		_fail("changed file has no patch section")
		return
	var fixture := "--fixture" in OS.get_cmdline_user_args()
	if fixture:
		if not await _nested_and_selection():
			return
		if not await _exploration_history():
			return
		if not await _spatial_fixture():
			return
	var path := "user://smoke-%d.cfg" % OS.get_process_id()
	var config := Config.new(path)
	config.remember(repository)
	config.put("left_offset", 147)
	config.save()
	var restored := Config.new(path)
	if restored.recent().is_empty() or restored.recent()[0] != repository or restored.read("left_offset", 0) != 147:
		_fail("desktop configuration did not round-trip")
		return
	config.put("scale", "broken")
	config.put("size", "broken")
	config.put("recent", {})
	config.save()
	restored = Config.new(path)
	if restored.read("scale", 1.0) != 1.0 or restored.read("size", Vector2i.ONE) != Vector2i.ONE or not restored.recent().is_empty():
		_fail("invalid configuration value types did not fall back to working defaults")
		return
	if fixture and not await _shortcut_settings(config):
		_fail("shortcut conflict, restore or persisted binding did not match the settings screen")
		return
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("RepoVerse desktop smoke passed: native graph, selection, history, tree, preview, diff and settings")
	if fixture:
		print("RepoVerse spatial smoke passed: native pick, shared slice, changed-file inspection and close")
	app.queue_free()
	await process_frame
	quit(0)

func _shortcut_settings(isolated: Config) -> bool:
	# Exercise the ConfigFile write path without touching the user's desktop preferences.
	var previous := app.config
	var transient := app.nonpersistent
	app.config = isolated
	app.nonpersistent = false
	var settings := app.preferences
	settings.show_dialog()
	await process_frame
	settings.rows.Search.key.pressed.emit()
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_R
	key.ctrl_pressed = OS.get_name() != "macOS"
	key.meta_pressed = OS.get_name() == "macOS"
	settings.dialog.window_input.emit(key)
	var ok := settings.listening == "Search" and settings.bindings == settings.SHORTCUTS
	key.keycode = KEY_J
	settings.dialog.window_input.emit(key)
	var persisted: Dictionary = Config.new(isolated.file).read("shortcuts", {})
	ok = ok and settings.listening.is_empty() and persisted.get("Search", 0) == key.get_keycode_with_modifiers()
	settings.restore.pressed.emit()
	persisted = Config.new(isolated.file).read("shortcuts", {})
	ok = ok and settings.restore.disabled and persisted == settings.SHORTCUTS
	settings.dialog.close_requested.emit()
	await create_timer(0.2).timeout
	app.nonpersistent = transient
	app.config = previous
	return ok and not is_instance_valid(settings.dialog)

func _nested_and_selection() -> bool:
	var parent: String = app.inspector.parents[0]
	app._show_view(3)
	var folder: TreeItem = app.files.root_item.get_children().back()
	folder.set_collapsed(false)
	if app.files.awaiting == null:
		app.files._directory_toggled(folder)
	var nested := await _query("tree")
	if nested.entries[0].name != "lib.rs":
		_fail("directory expansion did not load its historical entries")
		return false
	folder.get_first_child().select(0)
	app.files._selected()
	await _query("preview")
	app.files.open(parent)
	await _query("tree")
	await _query("tree")
	var restored := await _query("preview")
	if app.files.filename != "lib.rs" or not restored.get("text", "").contains("pub fn fixture()"):
		_fail("opening an older revision did not restore the selected nested file")
		return false
	app._show_view(0)
	app.graph.reset_camera()
	await process_frame
	await process_frame
	var position := app.bridge.locate(parent)
	var graph := app.graph
	var point := graph._point(position.x, position.y)
	var title := Vector2(minf(150.0, graph.size.x * 0.30) + 18.0, point.y)
	if graph._hit(point) != position.y or graph._hit(title) != position.y:
		_fail("the parent node and its visible title must resolve to the same row")
		return false
	if graph.size.x > 665 and graph._hit(Vector2(graph.size.x - 80, point.y)) != position.y:
		_fail("a visible commit date must resolve to its row")
		return false
	var head_row := app.bridge.locate(snapshot.head).y
	if graph._hit(Vector2(title.x, graph._point(0, head_row).y)) != head_row:
		_fail("the visible branch badge failed to resolve to its commit")
		return false
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = title
	event.pressed = true
	graph._gui_input(event)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(0, -12)
	motion.position = title + motion.relative
	graph._gui_input(motion)
	motion.position = title
	motion.relative = Vector2(0, 12)
	graph._gui_input(motion)
	event.pressed = false
	graph._gui_input(event)
	if app.selected == parent:
		_fail("returning a drag to its original title selected the commit")
		return false
	graph.zoom = 0.25
	graph._changed()
	await process_frame
	await process_frame
	if graph._hit(Vector2(title.x, graph._point(0, position.y).y)) >= 0:
		_fail("a title hidden at low zoom was still clickable")
		return false
	graph.reset_camera()
	await process_frame
	await process_frame
	event.pressed = true
	app.graph._gui_input(event)
	event.pressed = false
	app.graph._gui_input(event)
	if app.selected != parent:
		_fail("canvas hit test did not select the clicked commit")
		return false
	await app.selection_ready
	app._show_view(1)
	await _query("history")
	var selected_item: TreeItem = app.history.list.get_next_selected(null)
	if selected_item == null or selected_item.get_metadata(0) != parent or app.history.list.get_next_selected(selected_item) != null:
		_fail("history did not reflect the new graph selection")
		return false
	return true

func _spatial_fixture() -> bool:
	var root_commit := app.selected
	var head: String = snapshot.head
	var root_row := app.bridge.locate(root_commit).y
	var head_row := app.bridge.locate(head).y
	app._show_view(app.SPATIAL_VIEW)
	var stats: Dictionary = await app.spatial.spatial_ready
	var world := app.spatial.world
	world.set_appearance({"reduced_motion": true})
	world.fit()
	await process_frame
	if stats.total != 2 or stats.visible_nodes != 2 or stats.submitted_edges != 1:
		_fail("the spatial viewport did not receive the two-commit topology")
		return false
	if not _spatial_click(head_row) or app.selected != head or app.graph.selected != head_row:
		_fail("the native spatial pick did not update the shared graph selection")
		return false
	await app.selection_ready
	if not await _focus_modes(root_commit, head):
		return false

	var slices := app.spatial.slices
	var path := "src/lib.rs".to_utf8_buffer()
	slices.path.text = "base64:" + Marshalls.raw_to_base64(path)
	slices._apply()
	var sliced := await _query("slice")
	if sliced.rows != PackedInt32Array([root_row]) or slices.criteria.path != path:
		_fail("the exact historical file path did not match only its root commit")
		return false
	if app.graph.hide_filtered or world.pick_row(world.screen_position_for_row(head_row)) != head_row:
		_fail("the default slice stopped retaining the non-matching context")
		return false
	slices.hidden.button_pressed = true
	if world.pick_row(world.screen_position_for_row(head_row)) >= 0 or app.selected != head:
		_fail("hiding the slice failed to exclude the non-matching commit from spatial picking")
		return false
	slices.open_panel()
	if slices.visible_count.text != "Visible commits 1 · Aggregate markers 0":
		_fail("slice statistics did not report the projected commits separately from aggregates")
		return false
	slices.dialog.hide()

	if not _spatial_click(root_row) or app.selected != root_commit:
		_fail("the matching commit was not selectable while the slice was hidden")
		return false
	await app.selection_ready
	app._show_view(0)
	app.graph.reset_camera()
	await process_frame
	var head_location := app.bridge.locate(head)
	if app.graph.selected != root_row or app.graph.slice_mask != app.spatial.mask or not app.graph.hide_filtered:
		_fail("switching to Topology did not preserve the selected commit and slice")
		return false
	var hidden_point := app.graph._point(head_location.x, head_location.y)
	if app.graph._hit(hidden_point) >= 0 or app.graph._hit(Vector2(app.graph.size.x * 0.6, hidden_point.y)) >= 0:
		_fail("Topology allowed the hidden commit to be picked")
		return false
	app._show_view(app.SPATIAL_VIEW)
	if not slices.hide_filtered or app.spatial.selected_row != root_row:
		_fail("returning to Explorer lost the hidden filter or shared selection")
		return false
	if not await _spatial_file(path, root_commit):
		return false

	app._show_view(app.SPATIAL_VIEW)
	app.spatial.request_layout(2, false, 1.0)
	slices._clear()
	if not app.jobs.has("spatial") or not app.jobs.has("slice"):
		_fail("the close test did not start both layout and slice queries")
		return false
	app.close_repository()
	await create_timer(0.15).timeout
	var cleared := world.render_stats()
	if not app.jobs.is_empty() or not app.bridge.poll().is_empty() or not app.bridge.graph_id(0).is_empty() or not app.session.is_empty():
		_fail("closing the repository left spatial or Git work running in the current session")
		return false
	if cleared.total != 0 or cleared.cached_chunks != 0 or cleared.submitted_aggregates != 0 or cleared.crossing_batches != 0:
		_fail("closing the repository did not remove the spatial render batches")
		return false
	if world.viewport.render_target_update_mode != SubViewport.UPDATE_DISABLED or app.spatial.player.count_events() != 0:
		_fail("closing the repository left spatial rendering or playback enabled")
		return false
	return true

func _exploration_history() -> bool:
	var previous_id := app.selected
	var target: String = snapshot.head
	app._show_view(0)
	app.journal.record("Test start")
	app._navigate(target)
	await app.selection_ready
	app.journal.record("Locate")
	var history_size := app.journal.places.size()
	app.journal.travel(-1)
	if app.selected != previous_id or app.view != 0:
		_fail("Back did not restore the previous graph and selection")
		return false
	await app.selection_ready
	app.journal.travel(1)
	if app.selected != target or app.journal.places.size() != history_size:
		_fail("Forward created a duplicate or lost the target")
		return false
	await app.selection_ready
	app._navigate(previous_id)
	await app.selection_ready
	return true

func _spatial_click(row: int) -> bool:
	var world := app.spatial.world
	var point := world.screen_position_for_row(row)
	if point.x < 0.0 or world.pick_row(point) != row:
		return false
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = point
	event.pressed = true
	world._gui_input(event)
	event.pressed = false
	world._gui_input(event)
	return true

func _focus_modes(root_id: String, head: String) -> bool:
	var menu := app.focus_menu
	var root_row := app.bridge.locate(root_id).y
	var head_row := app.bridge.locate(head).y
	var position := app.spatial.world.camera.position
	menu.enter(menu.Scope.COMMIT, root_id)
	if app.graph.marked[root_row] != 1 or app.graph.marked[head_row] != 0 or app.selected != root_id:
		_fail("focus on one commit did not update both views")
		return false
	menu.enter(menu.Scope.DESCENDANTS, head)
	await _query("highlight")
	if app.graph.marked[head_row] != 1 or app.graph.marked[root_row] != 0:
		_fail("descendant focus included an ancestor of the tip")
		return false
	menu.enter(menu.Scope.ANCESTORS, head)
	await _query("highlight")
	if app.graph.marked.count(1) != 2:
		_fail("ancestor focus lost the root")
		return false
	menu.enter(menu.Scope.REGION, root_id)
	if app.spatial.highlighted != app.spatial.world.group_rows(root_row):
		_fail("region focus did not use the current layout's chunk")
		return false
	menu.leave()
	await process_frame
	if app.selected != head or app.spatial.world.camera.position.distance_to(position) > 0.1 or menu.scope >= 0:
		_fail("leaving focus did not restore the original observation")
		return false
	while app.jobs.has("inspector") or app.jobs.has("changes"):
		await process_frame
	return true

func _spatial_file(path: PackedByteArray, commit: String) -> bool:
	var local := app.spatial.local
	local.toggle()
	while app.jobs.has("inspection"):
		await process_frame
	var root_item := local.file_tree.get_root()
	var folder: TreeItem
	if root_item != null:
		for entry in root_item.get_children():
			if entry.get_text(0) == "src/":
				folder = entry
				break
	if not local.expanded or folder == null or not folder.collapsed:
		_fail("local inspection did not show the changed source directory as a collapsed folder")
		return false
	folder.collapsed = false
	local._expand_directory(folder)
	while app.jobs.has("inspection"):
		await process_frame
	var file := folder.get_first_child()
	if file == null or file.get_metadata(0).path != path:
		_fail("the directory's changed-file item dropped the original Git path bytes")
		return false
	file.select(0)
	local._choose_file()
	var index := local.change_index
	if local.file_path != path or index < 0:
		_fail("local inspection did not select the file from the expanded directory")
		return false
	local._browse()
	var preview := await _query("preview")
	var segments: Array[PackedByteArray] = ["src".to_utf8_buffer(), "lib.rs".to_utf8_buffer()]
	if app.files.selected_path != segments or app.files.revision != commit or not preview.get("text", "").contains("pub fn fixture()"):
		_fail("local inspection did not open Files at the exact historical revision and path")
		return false
	app._show_view(app.SPATIAL_VIEW)
	local._open_patch()
	var patch := await _query("diff")
	if patch.changes.size() != 1 or app.diff.list.get_selected_items() != PackedInt32Array([0]):
		_fail("local inspection did not select the corresponding Diff change")
		return false
	if patch.changes[0].get("new_bytes", PackedByteArray()) != path or not app.diff.from_field.text.is_empty() or app.diff.to_field.text != commit:
		_fail("local inspection did not compare the root file to the empty tree using the exact path")
		return false
	app._show_view(app.SPATIAL_VIEW)
	local.restore_comparison("", path)
	while app.jobs.has("inspection"):
		await process_frame
	if local.file_path != path or local.chosen_change.status != "A":
		_fail("a saved change did not restore its exact file and status")
		return false
	local._show_branch(local.file_tree.get_selected())
	var root := local.file_tree.get_root()
	if root.get_child(root.get_child_count() - 1).visible:
		_fail("change isolation did not hide other entries")
		return false
	local._show_branch(null)
	local.sections.select(3)
	local._show_section(3)
	if path != local.change_map.selected.get_metadata(0).path:
		_fail("the change map did not use the same file selection")
		return false
	return true

func _capture(directory: String, diff_commit: String) -> void:
	if DisplayServer.get_name() == "headless":
		_fail("capture requires a real renderer")
		return
	while app.jobs.has("changes"):
		await process_frame
	await create_timer(0.26).timeout
	if not await _save_frame(directory.path_join("topology.png")):
		return
	app._show_view(1)
	await _query("history")
	await create_timer(0.22).timeout
	if not await _save_frame(directory.path_join("history.png")):
		return
	if not diff_commit.is_empty() and diff_commit != app.selected:
		app._select(diff_commit)
		await app.selection_ready
	app._show_view(4)
	app.diff.open(app.inspector.compare_from, app.selected)
	await _query("diff")
	await create_timer(0.22).timeout
	if not await _save_frame(directory.path_join("diff.png")):
		return
	print("RepoVerse screenshots saved to " + directory)
	quit(0)

func _save_frame(path: String) -> bool:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var error := root.get_texture().get_image().save_png(path)
	if error != OK:
		_fail("could not save %s (%s)" % [path, error_string(error)])
		return false
	return true

func _benchmark(repository: String, switch_to: String) -> void:
	print("REPOVERSE_PID ", OS.get_process_id())
	var result := {
		"count": snapshot.count, "lanes": snapshot.lanes, "open_ms": snapshot.open_ms,
		"history_ms": snapshot.history_ms, "topology_ms": snapshot.topology_ms,
		"layout_ms": snapshot.layout_ms, "first_usable_ms": first_use / 1000.0,
		"draw_cpu_ms": first_draw / 1000.0, "mode": DisplayServer.get_name(),
		"engine": Engine.get_version_info().string, "screen_hz": DisplayServer.screen_get_refresh_rate(),
		"renderer": RenderingServer.get_video_adapter_name(),
		"viewport": "%dx%d" % [root.size.x, root.size.y],
		"startup_to_usable_ms": (start + first_use) / 1000.0,
	}
	var times: Array[float] = []
	var previous := Time.get_ticks_usec()
	for i in range(180):
		app.graph.zoom = 0.82 + sin(i * 0.15) * 0.14
		app.graph.offset.y = maxf(0.0, float(i) * minf(6.0, snapshot.count / 180.0))
		app.graph._changed()
		await process_frame
		var current := Time.get_ticks_usec()
		times.append((current - previous) / 1000.0)
		previous = current
	times.sort()
	var total := 0.0
	for ms in times:
		total += ms
	result["fps"] = 1000.0 * times.size() / total
	result["frame_median_ms"] = times[times.size() / 2]
	result["frame_p95_ms"] = times[int(times.size() * 0.95)]
	print("REPOVERSE_BEFORE_SWITCH")
	await create_timer(0.3).timeout
	if not switch_to.is_empty():
		var switch_start := Time.get_ticks_usec()
		app.open_repository(switch_to)
		while generation < 2:
			await process_frame
		result["switch_ms"] = (Time.get_ticks_usec() - switch_start) / 1000.0
		await create_timer(0.5).timeout
		print("REPOVERSE_AFTER_SWITCH")
		await create_timer(0.3).timeout
	if int(result.count) >= 10000:
		app.open_repository(repository)
		while app.jobs.has("snapshot") and app.bridge.progress(app.jobs.snapshot.id) < 18:
			await process_frame
		if app.jobs.has("snapshot"):
			var canceled_at := Time.get_ticks_usec()
			app._cancel_active()
			while app.jobs.has("snapshot"):
				await process_frame
			result["cancel_op_ms"] = (Time.get_ticks_usec() - canceled_at) / 1000.0
	print("REPOVERSE_BENCH " + JSON.stringify(result))
	quit(0)

func _query(wanted: String) -> Dictionary:
	while true:
		var answer: Array = await app.query_ready
		if answer[0] == wanted:
			return answer[1]
	return {}

func _fail(message: String) -> void:
	push_error("RepoVerse desktop scenario: " + message)
	quit(1)
