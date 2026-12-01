extends SceneTree
## Run with Godot's graphical renderer. Exercises input routing through the root window.

const City = preload("res://components/code_world/city.gd")

var city: City
var failures := PackedStringArray()
var requested_dirs: Array[PackedByteArray] = []
var previews: Array = []
var diffs: Array = []

func _initialize() -> void:
	_run.call_deferred()

func _check(value: bool, reason: String) -> void:
	if not value:
		failures.append(reason)
		push_error(reason)

func _frame() -> void:
	await process_frame
	await RenderingServer.frame_post_draw

func _file(name: String, kind: String, pos: Vector3, status := "unchanged") -> Dictionary:
	var path := name.to_utf8_buffer()
	var tree := kind == "tree"
	return {"path": path, "new_path": path, "old_path": path, "label": name, "old_label": name,
		"path_label": name, "kind": kind, "old_kind": kind, "size": -1 if tree else 256,
		"old_size": -1 if tree else 128, "extent": Vector3(26, 0.65 if tree else 6.0, 25),
		"position": pos, "old_height": 0.65 if tree else 4.0, "id": "bbb", "old_id": "aaa",
		"new_here": true, "old_here": true, "status": status, "changes": 1}

func _mouse(at: Vector2, down: bool, double := false, shift := false, ctrl := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = city.scene.global_position + at
	event.global_position = event.position
	event.pressed = down
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	event.double_click = double
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	root.push_input(event, true)

func _motion(at: Vector2, delta: Vector2, mask := 0, shift := false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = city.scene.global_position + at
	e.global_position = e.position
	e.relative = delta
	e.button_mask = mask
	e.shift_pressed = shift
	root.push_input(e, true)

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Code City regression requires a graphical renderer.")
		quit(1)
		return
	root.size = Vector2i(960, 650)
	city = City.new()
	root.add_child(city)
	city.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	city.directory_requested.connect(func(path: PackedByteArray) -> void: requested_dirs.append(path))
	city.preview_requested.connect(func(commit: String, path: PackedByteArray) -> void: previews.append([commit, path]))
	city.diff_requested.connect(func(a: String, b: String, x: PackedByteArray, y: PackedByteArray) -> void: diffs.append([a,b,x,y]))
	await _frame()
	var source := _file("code.rs", "blob", Vector3(-23, 0, -18))
	var docs := _file("manual", "tree", Vector3(23, 0, -18))
	var renamed := _file("reading.md", "blob", Vector3(-23, 0, 18), "renamed")
	renamed.old_path = "README.md".to_utf8_buffer()
	renamed.old_label = "README.md"
	var moved := _file("away.png", "blob", Vector3(23, 0, 18), "renamed")
	moved.new_here = false
	moved.id = ""
	moved.new_path = "assets/away.png".to_utf8_buffer()
	var revision := {"directory": PackedByteArray(), "offset": 0, "total": 3, "file_count": 2,
		"directory_count": 1, "commit": "A", "from": "", "parent":"P", "entries": [source, docs, renamed]}
	city.set_appearance({"reduced_motion": true})
	city.set_data(revision)
	await _frame()
	var initial := city.stats()
	_check(initial.drawn == 3 and initial.visible_roofs == 3, "expected three separately pickable roofs")
	for x: float in [-49.5, 49.5]:
		for z: float in [-49.5, 49.5]:
			_check(Rect2(Vector2.ZERO, city.scene.size).has_point(city.scene.camera.unproject_position(Vector3(x, 0, z))), "fit clipped the district boundary")
	var source_point := city.screen_position(source.path)
	var doc_point := city.screen_position(docs.path)
	_motion(source_point, Vector2.ZERO)
	_check(city.scene.hover_item.get("label") == "code.rs", "hover did not identify the rendered roof")
	_mouse(source_point, true)
	_mouse(source_point, false)
	_mouse(doc_point, true, false, false, true)
	_mouse(doc_point, false, false, false, true)
	_check(city.selected.size() == 2, "Ctrl-click did not retain both paths")
	var near := Vector2.ONE * 2
	var far := city.scene.size - Vector2.ONE * 2
	_mouse(near, true, false, true)
	_motion(far, far - near, MOUSE_BUTTON_MASK_LEFT, true)
	_mouse(far, false, false, true)
	_check(city.selected.size() == 3, "marquee through root viewport lost an object")
	_mouse(doc_point, true, true)
	_mouse(doc_point, false)
	_check(requested_dirs == [docs.path], "directory double-click lost its raw path")
	# The fixture simulates just the service response; all preceding gestures
	# traversed Godot's real window, viewport and Control dispatch.
	city.set_data(revision)
	city.scene.fit(false)
	var original := city.scene.camera.transform
	_mouse(source_point, true)
	_motion(source_point + Vector2(58,-12), Vector2(58,-12), MOUSE_BUTTON_MASK_LEFT)
	_mouse(source_point + Vector2(58,-12), false)
	_check(not original.is_equal_approx(city.scene.camera.transform), "orbit gesture failed")
	city.locate_path(source.path)
	city._open()
	_check(previews == [["A", source.path]], "history preview identified the wrong object")
	var comparison: Dictionary = revision.duplicate(true)
	comparison.commit = "B"
	comparison.from = "A"
	comparison.comparison = true
	comparison.total = 4
	comparison.entries.append(moved)
	city.set_data(comparison)
	city.set_view_mode("side")
	city.scene.fit(false)
	await _frame()
	_check(city.scene.blocks.items.size() == 7, "side-by-side fabricated an absent side")
	var old_point := city.screen_position(renamed.old_path, true)
	_mouse(old_point, true)
	_mouse(old_point, false)
	city._diff()
	_check(diffs.size() == 1 and diffs[0] == ["A", "B", renamed.old_path, renamed.path], "Git rename lost a path in directional diff")
	city.locate_path(moved.path)
	city._diff()
	_check(diffs.back() == ["A", "B", moved.old_path, moved.new_path], "cross-directory rename lost target outside district")
	city.set_view_mode("overlay")
	city._menu_action(5)
	_check(city.scene.blocks.items.size() == 2, "changes-only overlay retained unchanged objects")
	var uploads: int = city.scene.blocks.upload_count
	city._render()
	_check(city.scene.blocks.upload_count == uploads, "unchanged view reuploaded instance transforms")
	city.clear()
	_check(city.scene.blocks.cells.is_empty() and city.scene.blocks.items.is_empty(), "closing leaked district buffers")
	if failures.is_empty():
		print("RepoVerse graphical Code City passed · picking, orbit, box, navigation, preview, Git rename, overlays, buffer reuse and close verified")
	quit(0 if failures.is_empty() else 1)
