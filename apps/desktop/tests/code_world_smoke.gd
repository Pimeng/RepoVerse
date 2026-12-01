extends SceneTree
## End-to-end UI/worker regression against the isolated two-commit Smoke repository.

const Main = preload("res://scripts/main.gd")
const Project = preload("res://scenes/main.tscn")
var app: Main
var delivered := {}

func _initialize() -> void:
	_run.call_deferred()

func _wait(condition: Callable, reason: String) -> bool:
	var timeout := Time.get_ticks_msec() + 15000
	while not condition.call() and Time.get_ticks_msec() < timeout:
		await process_frame
	if condition.call():
		return true
	_fail(reason)
	return false

func _fail(reason: String) -> void:
	push_error("Code World pipeline failed: " + reason)
	quit(1)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var flag := args.find("--code-fixture")
	if flag < 0 or flag + 1 >= args.size():
		_fail("supply --code-fixture and the two-commit Smoke repository")
		return
	app = Project.instantiate()
	root.add_child(app)
	if app.code_world.search.visible:
		_fail("snapshot search opened before the welcome screen was dismissed")
		return
	app.query_ready.connect(func(kind: String, data: Dictionary) -> void: delivered[kind] = data)
	app.open_repository(args[flag + 1])
	if not await _wait(func() -> bool: return app.inspector.parents.size() == 1, "fixture tip unavailable"):
		return
	var tip := app.selected
	var first: String = app.inspector.parents[0]
	app._select(first)
	app._show_view(app.CODE_VIEW)
	var space := app.code_world
	var city := space.city
	if not await _wait(func() -> bool: return space.revision_id == first, "initial revision missing"):
		return
	var readme := "README.md".to_utf8_buffer()
	if not space.data.from.is_empty() or not city.locate_path(readme) or city.diff_button.disabled:
		_fail("root-commit file has no enabled Diff action")
		return
	var object: String = city._active().entry.id
	var inspector_text := PackedStringArray()
	for label: Node in app.inspector.code_details.get_children():
		if label is Label:
			inspector_text.append(label.text)
	if not app.inspector.code_details.visible or not inspector_text.has(object) or not inspector_text.has(first) or not inspector_text.has("README.md"):
		_fail("Inspector lost selected path, blob identity or enclosing commit")
		return
	city.diff_button.pressed.emit()
	if not await _wait(func() -> bool: return delivered.has("diff"), "root file Diff did not arrive"):
		return
	if app.view != 4 or not app.diff.focused_old.is_empty() or app.diff.focused_new != readme or not app.diff.raw.contains("new file mode") or app.diff.list.get_selected_items().size() != 1:
		_fail("root file Diff did not focus Git's addition from the empty tree")
		return
	app.diff.return_requested.emit()
	if app.view != app.CODE_VIEW:
		_fail("Diff return did not restore Code World")
		return
	var src := "src".to_utf8_buffer()
	space.player.path_requested.emit(PackedStringArray(), 8, 1)
	var stale_path: int = app.jobs.code_path.id
	space.load_view(first, "", src, 0)
	app._on_event({"kind": "code_path", "id": stale_path, "ok": true,
		"data": {"ids": PackedStringArray([first]), "walked": 1, "stride": 1, "truncated": false}})
	if not space.player.ids.is_empty():
		_fail("an earlier ancestry query replaced a manually requested version")
		return
	var obsolete: int = app.jobs.code_world.id
	space.load_view(tip, "", PackedByteArray(), 0)
	# Deliver a late success as the native worker could after the new request.
	app._on_event({"kind":"code_world", "id":obsolete, "ok": true, "data":{"commit":"stale"}})
	if space.revision_id != first:
		_fail("a superseded result changed the active version")
		return
	if not await _wait(func() -> bool: return space.revision_id == tip, "newer revision missing"):
		return
	if not space.directory.is_empty() or not city.locate_path(readme):
		_fail("late directory result replaced the new root")
		return
	space.player.path_requested.emit(PackedStringArray(), 1, 3)
	if not await _wait(func() -> bool: return delivered.has("code_path") and not space.player.waiting, "limited first-parent path did not settle"):
		return
	var path: Dictionary = delivered.code_path
	if not path.truncated or path.walked != 1 or path.stride != 3 or path.ids != PackedStringArray([tip]) or not space.player.caption.text.contains(space.player.UI.t("Limited range")):
		_fail("limited ancestry playback failed to identify its exact sampled range")
		return
	space.player.path_requested.emit(PackedStringArray(), 8, 1)
	if not await _wait(func() -> bool: return space.player.ids.size() == 2 and not space.player.waiting, "two-frame playback missing"):
		return
	var scrub_jobs := {}
	space.player.snapshot_requested.connect(func(_id: String) -> void:
		var frame := Engine.get_process_frames()
		scrub_jobs[frame] = int(scrub_jobs.get(frame, 0)) + 1)
	for value in [1, 0, 1]:
		space.player.slider.value = value
	if not await _wait(func() -> bool: return space.revision_id == tip and space.player.cursor == 1 and not space.player.waiting, "scrub lost its final commit"):
		return
	if scrub_jobs.size() != 1 or scrub_jobs.values()[0] != 1:
		_fail("scrub submitted multiple snapshots for the same frame")
		return
	space.open_search("lib.rs")
	if not await _wait(func() -> bool: return space.search.entries.size() == 1, "whole-tree search did not find nested file"):
		return
	space.search.choose(0)
	var nested := "src/lib.rs".to_utf8_buffer()
	if not await _wait(func() -> bool: return space.directory == src and city._active().get("path") == nested, "search did not land in the right directory and parcel"):
		return
	city.pin_button.pressed.emit()
	if space.records.size() != 1 or space.records[0].type != "historical_entry":
		_fail("research record lost its object type")
		return
	space.load_view(first, "", PackedByteArray(), 0)
	if not await _wait(func() -> bool: return space.revision_id == first and space.directory.is_empty(), "failed to leave saved entry"):
		return
	space._recall(0)
	if not await _wait(func() -> bool: return space.revision_id == tip and city._active().get("path") == nested and space.directory == src, "research recall lost the saved revision or raw path"):
		return
	app.close_repository()
	if not city.scene.blocks.cells.is_empty() or not space.data.is_empty() or not space.records.is_empty():
		_fail("repository close retained Code World state")
		return
	print("RepoVerse Code World pipeline passed · latest query, root diff, inspector, limited ancestry, search, research recall and close")
	app.queue_free()
	await process_frame
	quit(0)
