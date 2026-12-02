extends SceneTree

const Workspace = preload("res://components/spatial/workspace_model.gd")
const Store = preload("res://components/spatial/workspace_store.gd")
const FIRST := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
const SECOND := "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
const SHA256 := "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"

var failures := 0


func _initialize() -> void:
	_editing()
	_groups_and_visibility()
	_persistence()
	_large_edits()
	if failures == 0:
		print("RepoVerse workspace model passed")
	quit(int(failures > 0))


func _check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error(message)


func _editing() -> void:
	var model := Workspace.new()
	_check(model.select([FIRST, "+" + SECOND.substr(1), "bad", SHA256]), "select full IDs")
	_check(model.selection.size() == 2 and model.selection.has(SHA256), "reject abbreviated and signed IDs")
	_check(model.select([FIRST, SECOND], "toggle") and not model.selection.has(FIRST), "toggle selected commits")
	_check(model.select([SHA256], "remove") and model.selection.has(SECOND), "remove selected commits")
	_check(model.invert_selection([FIRST, SECOND]) and model.selection.keys() == [FIRST], "invert visible selection")
	_check(not model.can_undo(), "selection changes are independent of edit history")
	_check(model.set_pins([SECOND], true), "pin second commit")
	_check(model.move([FIRST, SECOND], Vector3(4, 2, 0)), "commit drag")
	_check(model.offset(FIRST) == Vector3(4, 2, 0) and model.offset(SECOND) == Vector3.ZERO, "keep pinned object still")
	_check(model.undo() and model.offset(FIRST) == Vector3.ZERO and model.is_pinned(SECOND), "undo one entire drag")
	_check(model.redo() and model.offset(FIRST) == Vector3(4, 2, 0), "redo drag")
	model.set_layout("tree")
	_check(model.offset(FIRST) == Vector3.ZERO, "layout scopes are independent")
	_check(model.undo(), "undo across layouts")
	model.set_layout("river")
	_check(model.offset(FIRST) == Vector3.ZERO and model.redo(), "undo edits stayed in original scope")
	var spread := model.spread_offsets([FIRST, SECOND, SHA256], {FIRST: Vector3.ZERO, SECOND: Vector3.ZERO, SHA256: Vector3.ZERO}, 2.0)
	_check(spread.size() == 2 and spread[FIRST] != spread[SHA256], "separate coincident objects while respecting pins")
	_check(model.set_offsets(spread) and model.offset(SHA256) != Vector3.ZERO, "apply spread")
	_check(model.reset_offsets() and model.offset(SHA256) == Vector3.ZERO, "restore base layout")
	_check(model.undo() and model.offset(SHA256) != Vector3.ZERO, "undo layout restoration")
	_check(not model.set_offsets({FIRST: Vector3.INF}), "reject non-finite offsets")


func _groups_and_visibility() -> void:
	var model := Workspace.new()
	_check(model.create_group("Read later", Color.ORANGE, [FIRST, SECOND]), "organize a user group")
	_check(model.set_group_hidden("Read later", true), "hide a group")
	_check(not model.is_visible(FIRST) and model.is_visible(SHA256), "hidden group only affects its members")
	_check(model.set_visibility("only", [SHA256]) and model.default_visibility() == 1, "isolate selection")
	_check(model.restore_visibility() and model.is_visible(FIRST), "restore group and isolation visibility together")
	_check(model.undo() and model.visibility_mode == "only" and not model.is_visible(FIRST), "undo visibility restoration")
	_check(model.invert_visibility() and not model.is_visible(SHA256), "invert an isolation scope")
	_check(model.set_visibility("dim", [SHA256]) and model.default_visibility() == 2
		and model.is_dimmed(SECOND) and not model.is_dimmed(SHA256), "dim unselected commits")
	_check(model.render_ids().has(FIRST) and model.render_ids().has(SHA256), "expose sparse rendering overrides")
	_check(model.remove_group("Read later") and model.is_visible(FIRST), "dissolve a group")
	_check(model.undo() and not model.is_visible(FIRST), "undo dissolution")
	_check(model.create_workspace("Release", [FIRST, SHA256]), "open investigation workspace")
	_check(model.members.size() == 2 and not model.is_visible(SECOND) and model.default_visibility() == 1, "workspace shows only members")
	var stable_slot := model.member_slot(SHA256)
	_check(model.remove_members([FIRST]) and model.member_slot(SHA256) == stable_slot, "removal preserves remaining positions")
	_check(model.add_members([SECOND]), "extract another commit")
	_check(model.member_slot(SECOND) == 0, "additions reuse vacant slots")
	model.select([SECOND])
	_check(model.remove_members([SECOND]) and model.selection.is_empty(), "remove a member and its selection")
	_check(model.undo() and model.members.has(SECOND), "undo object removal")
	_check(model.rename_workspace("Release analysis") and model.workspace_names() == ["Release analysis"], "rename workspace")
	_check(model.close_workspace() and model.active_name.is_empty() and not model.is_visible(FIRST), "restore main workspace when closing")
	_check(model.switch_workspace("Release analysis") and model.members.has(SECOND) and not model.can_undo(), "reopen sparse state and release closed history")


func _persistence() -> void:
	var directory := "user://workspace-model-test-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var identity := "fixture repository identity"
	var first := Workspace.new(directory)
	_check(first.load_repository(identity) == OK, "startup without saved state")
	first.create_workspace("Investigate", [FIRST, SECOND])
	first.select([FIRST])
	first.set_layout("tree")
	first.move([FIRST], Vector3(2, 1, -5))
	first.set_pins([FIRST], true)
	first.set_marker(FIRST, "Investigate root", "Line one\nLine two")
	first.create_group("Review", Color.ROYAL_BLUE, [FIRST])
	first.set_group_hidden("Review", true)
	first.set_visibility("exclude", [SECOND])
	first.remove_members([SECOND])
	first.add_members([SHA256])
	first.remove_members([FIRST])
	first.add_members([FIRST])
	first.select([FIRST])
	var raw := PackedByteArray([255, 47, 10, 229])
	_check(first.pin_change(FIRST, SECOND, raw), "pin raw-byte path")
	_check(first.add_change_structure(FIRST, ""), "pin root comparison structure")
	_check(not first.pin_change(FIRST, SHA256, raw), "refuse incompatible object formats")
	var scene := {"pivot": Vector3(1, -20, 3), "window": Vector2(7, 5), "i": 1700000000000000010,
		"filters": {"path": raw}}
	_check(first.save_repository(scene) == OK and first.save_repository() == OK, "write and replace saved workspace")
	var loaded := Workspace.new(directory)
	_check(loaded.load_repository(identity) == OK, "load saved workspace")
	_check(loaded.active_name == "Investigate" and loaded.members.has(SHA256) and loaded.selection.has(FIRST)
		and loaded.member_slot(SHA256) == 1 and loaded.member_slot(FIRST) == 0, "restore workspace object mapping")
	_check(loaded.layout == "tree" and loaded.offset(FIRST) == Vector3(2, 1, -5) and loaded.is_pinned(FIRST), "restore offsets and pins")
	_check(loaded.markers.get(FIRST, {}).get("notes") == "Line one\nLine two" and not loaded.is_visible(FIRST), "restore notes and groups")
	_check(loaded.visibility_mode == "exclude" and loaded.observation() == scene, "restore filters and exact native observation")
	_check(loaded.changes.size() == 2 and loaded.changes.values().any(func(change: Dictionary) -> bool:
		return change.base == SECOND and change.path == raw), "restore raw file-change association")
	_check(loaded.missing_ids(func(id: String) -> bool: return id != SECOND) == [SECOND], "report unavailable stored ID")
	_check(loaded.load_repository(identity + " distinct") == OK and loaded.active_name.is_empty(), "isolate data by repository identity")
	var path := ProjectSettings.globalize_path(directory.path_join(identity.sha256_text() + ".json"))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"schema_version": Store.SPATIAL_VERSION + 1, "repository": identity}))
		file.close()
	loaded.select([FIRST])
	_check(loaded.load_repository(identity, true) == ERR_FILE_UNRECOGNIZED and loaded.selection.has(FIRST),
		"failed restore preserves the current model")
	_check(loaded.load_repository(identity) == ERR_FILE_UNRECOGNIZED, "reject unknown save version")
	_check(loaded.save_repository() == ERR_FILE_UNRECOGNIZED, "preserve newer save version")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(directory))


func _large_edits() -> void:
	var ids := PackedStringArray()
	for i in Workspace.MAX_IDS + 1:
		ids.append("%040x" % i)
	for size: int in [100, 1000, Workspace.MAX_IDS]:
		var model := Workspace.new()
		var start := Time.get_ticks_usec()
		var scope := ids.slice(0, size + 1 if size == Workspace.MAX_IDS else size)
		model.select(scope)
		var selected_us := Time.get_ticks_usec() - start
		start = Time.get_ticks_usec()
		model.move(model.selection, Vector3.RIGHT)
		var move_us := Time.get_ticks_usec() - start
		_check(model.selection.size() == size and model.offsets().size() == size, "bound batch editing to selected-object limit")
		start = Time.get_ticks_usec()
		_check(model.undo() and model.offsets().is_empty(), "undo a full batch without residual edits")
		var undo_us := Time.get_ticks_usec() - start
		print("workspace model objects=%d select_us=%d edit_us=%d undo_us=%d" % [size, selected_us, move_us, undo_us])
	var model := Workspace.new()
	for i in Workspace.HISTORY_LENGTH + 1:
		model.move([FIRST], Vector3.RIGHT)
	for i in Workspace.HISTORY_LENGTH:
		_check(model.undo(), "retain the newest bounded edit history")
	_check(not model.can_undo() and model.offset(FIRST) == Vector3.RIGHT, "evict oldest edit")
	model.move([FIRST], Vector3.UP)
	_check(not model.can_redo(), "a new edit discards the redo branch")
