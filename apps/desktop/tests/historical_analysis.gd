extends SceneTree
## Native worker and desktop regression against scripts/code_world_fixture.py.

const Project = preload("res://scenes/main.tscn")
const Main = preload("res://scripts/main.gd")
const Palette = preload("res://components/code_world/palette.gd")
const FILE := "runtime/engine.rs"
const PRIOR := "src/engine.rs"
var app: Main
var received := {}

func _initialize() -> void:
	_run.call_deferred()

func _wait(condition: Callable, reason: String) -> bool:
	var deadline := Time.get_ticks_msec() + 20000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return _check(condition.call(), reason)

func _check(condition: bool, reason: String) -> bool:
	if not condition:
		push_error("Historical analysis failed: " + reason)
		quit(1)
	return condition

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var index := args.find("--history-fixture")
	if not _check(index >= 0 and index + 1 < args.size(), "supply --history-fixture"):
		return
	app = Project.instantiate()
	root.add_child(app)
	app.query_ready.connect(func(kind: String, data: Dictionary) -> void: received[kind] = data)
	app.open_repository(args[index + 1])
	if not await _wait(func() -> bool: return not app.selected.is_empty(), "snapshot did not open"):
		return
	var tip := app.selected
	var raw := FILE.to_utf8_buffer()
	var prior := PRIOR.to_utf8_buffer()
	var folder := "runtime".to_utf8_buffer()
	var city := app.code_world
	var tools := app.historical_tools
	var lifecycle := tools.lifecycle
	var analytics := tools.analytics
	app._show_view(app.CODE_VIEW)
	city.locate_file(tip, raw)
	if not await _wait(func() -> bool: return city.revision_id == tip and city.city._active().get("path") == raw, "file did not locate"):
		return
	city.city.lifecycle_button.pressed.emit()
	if not await _wait(func() -> bool: return lifecycle.events.size() >= 3, "file lifecycle did not arrive"):
		return
	if not _check(lifecycle.commit == tip and lifecycle.path == raw and lifecycle.events[1].kind == "renamed"
		and lifecycle.events[1].old_path == prior and lifecycle.events[1].new_path == raw
		and lifecycle.events[2].kind == "created", "rename lost Git's paths or creation boundary"):
		return
	var scrub_commits := [0]
	var count_seek := func() -> void: scrub_commits[0] += 1
	lifecycle.changed.connect(count_seek)
	lifecycle.slider.value = 0
	lifecycle.slider.value = 1
	lifecycle.slider.value = 0
	if not await _wait(func() -> bool: return lifecycle.cursor == 2, "scrub did not reach the final input"):
		return
	lifecycle.changed.disconnect(count_seek)
	if not _check(scrub_commits[0] == 1, "multiple inputs in one frame committed multiple positions"):
		return
	lifecycle._seek(1)
	lifecycle._show_source()
	if not await _wait(func() -> bool: return lifecycle.editor.text.contains("pub fn celsius"), "source snapshot did not arrive"):
		return
	if not _check(not lifecycle.editor.text.contains("pub fn fahrenheit"), "preview showed a newer blob"):
		return
	lifecycle._event_diff()
	if not await _wait(func() -> bool: return received.has("diff"), "rename diff did not arrive"):
		return
	if not _check(app.diff.focused_old == prior and app.diff.focused_new == raw and app.diff.raw.contains("rename from"), "diff lost rename sides"):
		return
	app.diff.return_requested.emit()
	if not _check(lifecycle.visible and lifecycle.cursor == 1 and app.view == app.CODE_VIEW, "return lost lifecycle position"):
		return
	lifecycle._mark_base()
	lifecycle._seek(0)
	received.erase("diff")
	lifecycle._compare_marked()
	if not await _wait(func() -> bool: return received.has("diff"), "marked comparison did not arrive"):
		return
	if not _check(app.diff.raw.contains("fahrenheit"), "marked comparison used the wrong endpoints"):
		return
	app.diff.return_requested.emit()
	if not _check(lifecycle.visible and lifecycle.cursor == 0, "return lost marked comparison target"):
		return
	var rename_event: Dictionary = lifecycle.events[1]
	var at := Time.get_datetime_string_from_unix_time(rename_event.time) + "Z"
	lifecycle.filter.select(3)
	lifecycle.time_range.select(4)
	lifecycle.from_date.text = at
	lifecycle.through_date.text = at
	lifecycle._filter()
	var bookmarked := lifecycle.capture()
	lifecycle.close()
	lifecycle.restore(bookmarked)
	if not await _wait(func() -> bool: return lifecycle.visible_events.size() == 1, "lifecycle filter did not restore"):
		return
	if not _check(lifecycle._event().commit == rename_event.commit and lifecycle.capture().filter == "renamed"
		and lifecycle.capture().days == -1, "bookmark lost its event or historical bounds"):
		return
	var camera := city.city.scene.camera.capture_state()
	var position: Vector3 = city.data.entries[0].position
	lifecycle.close()
	analytics.open_city(city.data)
	analytics._choose_metric(1)
	if not await _wait(func() -> bool: return not analytics.data.is_empty(), "analytics did not arrive"):
		return
	var payload := analytics.data
	if not _check(payload.commit == tip and payload.directory == folder and payload.entries[0].path == raw
		and payload.entries[0].changes == 2 and payload.entries[0].authors == 1
		and payload.coverage.complete and analytics.ranks.item_count > 0, "analytics counts or scope mismatch"):
		return
	var overlay: Dictionary = city.city.scene.analysis
	if not _check(overlay.colors.has(Palette.key(raw)) and city.city.scene.camera.capture_state() == camera
		and city.data.entries[0].position == position, "metric overlay moved the layout or camera"):
		return
	var calls := [0]
	analytics.requested.connect(func(_id: String, _dir: PackedByteArray, _offset: int, _limit: int, _days: int,
			_start: int, _end: int) -> void: calls[0] += 1)
	analytics._choose_metric(3)
	if not _check(calls[0] == 0, "metric switch started another scan"):
		return
	analytics.authors.select(0)
	analytics._select_authors()
	if not _check(analytics.metric == "contributors" and analytics._example_commit().length() == 40
		and analytics._author_paths().has(raw), "contributor identity did not link paths and original commits"):
		return
	var old_id: int = app.bridge.repository_analytics(tip, folder, 0, city.data.page_size, 0, 0, 0)
	app._track("repository_analytics", old_id, "")
	analytics.range_choice.select(0)
	analytics._choose_range(0)
	app._on_event({"kind": "repository_analytics", "id": old_id, "ok": true, "data": {"commit": "obsolete"}})
	if not _check(analytics.busy and analytics.data.is_empty(), "obsolete analysis overrode the active scope"):
		return
	if not await _wait(func() -> bool: return not analytics.busy and not analytics.data.is_empty(), "new analysis did not arrive"):
		return
	analytics.close()
	app.close_repository()
	if not _check(not lifecycle.visible and not analytics.visible and lifecycle.previews.is_empty() and analytics.data.is_empty(),
			"repository close retained analysis state"):
		return
	print("RepoVerse historical analysis passed")
	quit()
