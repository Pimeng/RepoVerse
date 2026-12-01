extends SceneTree

const Comparison = preload("res://components/spatial/comparison.gd")
const Main = preload("res://scripts/main.gd")
const MainScene = preload("res://scenes/main.tscn")
const SOURCE := "1111111111111111111111111111111111111111"
const TARGET := "2222222222222222222222222222222222222222"

func _initialize() -> void:
	call_deferred("_test")

func _test() -> void:
	var panel := Comparison.new()
	root.add_child(panel)
	var requests: Array[Dictionary] = []
	var patches: Array[Dictionary] = []
	panel.comparison_requested.connect(func(from: String, to: String) -> void:
		requests.append({"from": from, "to": to}))
	panel.path_diff_requested.connect(func(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray) -> void:
		patches.append({"from": from, "to": to, "old": old_path, "new": new_path}))
	panel.compare(SOURCE, TARGET)
	var old := PackedByteArray([115, 114, 99, 47, 255])
	var different := PackedByteArray([115, 114, 99, 47, 253])
	var renamed := "docs/new.txt".to_utf8_buffer()
	var keep := "keep.txt".to_utf8_buffer()
	var entries: Array[Dictionary] = [
		{"old": "src/example", "new": "docs/new.txt", "old_bytes": old, "new_bytes": renamed, "status": "R",
			"similarity": 92, "add": 0, "del": 0, "binary": false},
		{"old": "keep.txt", "new": "keep.txt", "old_bytes": keep, "new_bytes": keep, "status": "M",
			"add": 1, "del": 0, "binary": false},
		{"old": "src/example", "new": "src/example", "old_bytes": old, "new_bytes": different, "status": "M",
			"add": 0, "del": 0, "binary": true},
	]
	panel.install(_result(SOURCE, TARGET, entries))
	panel.lists[0].item_selected.emit(0)
	if not panel.association.text.contains("92%"):
		_fail("rename association is unavailable")
		return
	panel.open_path.pressed.emit()
	if patches.size() != 1 or patches[0].old != old or patches[0].new != renamed:
		_fail("the Diff Viewer did not receive the exact path bytes")
		return
	for option in range(1, panel.directories.item_count):
		if panel.directories.get_item_metadata(option) == ".":
			panel.directories.select(option)
			panel.directories.item_selected.emit(option)
			break
	panel.lists[1].item_selected.emit(0)
	panel.link.pressed.emit()
	if panel.links.size() != 1 or panel.links[0].old != old or panel.links[0].new != keep:
		_fail("the manual observation link did not store both selected raw paths")
		return
	panel.directories.select(0)
	panel.directories.item_selected.emit(0)
	panel.lists[0].item_selected.emit(2)
	if panel.association.text.contains("Same path"):
		_fail("different raw paths were treated as the same path")
		return
	panel.swap.pressed.emit()
	if requests.size() != 2 or requests[1].from != TARGET or requests[1].to != SOURCE or panel.links[0].old != keep:
		_fail("comparison swap lost the endpoints or observation link")
		return
	panel.install(_result(SOURCE, TARGET, entries))
	if not panel.data.is_empty():
		_fail("stale comparison was accepted")
		return
	panel.reset()
	panel.queue_free()
	var arguments := OS.get_cmdline_user_args()
	var fixture := arguments.find("--comparison-fixture")
	if fixture >= 0 and not await _bridge_test(arguments[fixture + 1]):
		return
	print("workspace comparison passed")
	quit()

func _bridge_test(repository: String) -> bool:
	create_timer(15.0).timeout.connect(func() -> void: _fail("comparison bridge timed out"))
	var app: Main = MainScene.instantiate()
	root.add_child(app)
	app.open_repository(repository)
	await app.repository_ready
	var source := app.bridge.graph_id(1)
	var target := app.bridge.graph_id(0)
	app._show_view(5)
	var panel := app.spatial.comparison
	panel.compare(source, target)
	var payload := await _query(app, "comparison")
	if not panel.is_visible_in_tree() or panel.data.is_empty() or payload.relation != "from_parent" or payload.changes.size() != 1:
		_fail("workbench did not receive the real Git comparison")
		return false
	panel.lists[1].item_activated.emit(0)
	var patch := await _query(app, "diff")
	if app.view != 4 or patch.count != 1 or not patch.patch.contains("+Second fixture revision."):
		_fail("selecting a file did not open its real version difference")
		return false
	app._show_view(5)
	if not panel.is_visible_in_tree() or panel.data.from.id != source:
		_fail("leaving the Diff Viewer lost the workbench comparison")
		return false
	var missing := "f".repeat(target.length())
	app.spatial.workspace.set_marker(missing, "Missing saved object", "Saved notes")
	app.spatial.workspace.set_marker(target, "Loaded saved object", "Saved notes")
	var workbench := app.spatial.workbench
	workbench._inventory()
	var availability := await _query(app, "workspace_availability")
	if availability.get(missing, true) or not is_instance_valid(workbench.inventory):
		_fail("the workbench did not check the saved object")
		return false
	var inventory: ItemList = workbench.inventory.list
	if not inventory.is_item_disabled(0) or not inventory.get_item_text(0).contains("Object unavailable in Git") or inventory.is_item_disabled(1):
		_fail("the inventory did not distinguish unavailable and loaded objects")
		return false
	workbench.close_inventory()
	app.close_repository()
	app.queue_free()
	await process_frame
	return true

func _query(app: Main, kind: String) -> Dictionary:
	while true:
		var event: Array = await app.query_ready
		if event[0] == kind:
			return event[1]
	return {}

func _result(from: String, to: String, entries: Array[Dictionary]) -> Dictionary:
	return {
		"from": {"id": from, "title": "Initial structure", "when": 0, "parents": 0, "author": "Fixture"},
		"to": {"id": to, "title": "Working structure", "when": 1, "parents": 1, "author": "Fixture"},
		"relation": "from_parent", "shallow": false, "seconds": 1, "changes": entries,
		"count": entries.size(), "modified": 2, "renamed": 1, "added": 0, "deleted": 0,
		"type_changed": 0, "binary": 1, "lines_added": 1, "lines_deleted": 0,
	}

func _fail(message: String) -> void:
	push_error(message)
	quit(1)
