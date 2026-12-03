extends SceneTree
## Research persistence and exchange against an isolated real Git checkout.

const Main = preload("res://scripts/main.gd")
const Project = preload("res://scenes/main.tscn")
const Research = preload("res://components/research_library.gd")
const State = preload("res://components/research_state.gd")
const Store = preload("res://components/spatial/workspace_store.gd")
const MISSING := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
var app: Main
var folder: String


func _initialize() -> void:
	_run.call_deferred()


func _wait(condition: Callable, failure: String) -> bool:
	var deadline := Time.get_ticks_msec() + 15000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return _check(condition.call(), failure)


func _check(condition: bool, failure: String) -> bool:
	if not condition:
		push_error("RepoVerse research failed · " + failure)
		quit(1)
	return condition


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var flag := args.find("--research-fixture")
	if not _check(flag >= 0 and flag + 1 < args.size(), "supply --research-fixture and a checkout"):
		return
	var repository := args[flag + 1]
	var key := "%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	folder = "user://research-smoke-" + key
	if not _migration():
		return
	app = Project.instantiate()
	root.add_child(app)
	var research := app.research
	research.file_picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	research.open_import()
	if not _check(research.file_picker.title == Research.label("Open research exchange…"),
			"welcome import picker lost its title after changing mode"):
		return
	research.file_picker.hide()
	app.spatial.persist_workspace = true
	app.spatial.workspace._store = Store.new(folder.path_join("source"), Store.SPATIAL_VERSION)
	app.open_repository(repository)
	if not await _wait(func() -> bool: return app.selected.length() == 40, "fixture unavailable"):
		return
	var tip := app.selected
	app._show_view(app.CODE_VIEW)
	if not await _wait(func() -> bool: return app.code_world.revision_id == tip, "Code World did not open"):
		return
	var raw := "README.md".to_utf8_buffer()
	var workspace := app.spatial.workspace
	if not _check(app.code_world.city.locate_path(raw) and workspace.create_workspace("Analysis", [tip]),
			"could not select the historical file and workbench"):
		return
	workspace.select([tip])
	workspace.set_offsets({tip: Vector3(12, 0, -15)})
	var bookmark := {"id": "bookmark-1", "title": "View of the README", "category": "Architecture", "state": State.capture(app)}
	if not _check(research._put(bookmark, research.BOOKMARKS), "bookmark validation failed: " + research.status.text):
		return
	var links := [{"kind": "commit", "commit": tip}, State.file_link(bookmark.state),
		{"kind": "bookmark", "id": bookmark.id}, {"kind": "workbench", "name": "Analysis"},
		{"kind": "commit", "commit": MISSING}]
	var note := {"id": "note-1", "title": "Architecture study", "created": 1, "modified": 2,
		"body": "**Fixture note**\n\n[Literal link](https://example.invalid)", "tags": ["fixture"], "links": links}
	if not _check(research._put(note, research.NOTES) and workspace.save_repository() == OK,
			"same-file save failed: " + research.status.text):
		return
	app.close_repository()
	app.open_repository(repository)
	if not await _wait(func() -> bool: return app.selected == tip and research.data.get("bookmarks", []).size() == 1,
			"bookmark did not survive restart"):
		return
	if not _check(research.data.notes[0].links.size() == 5 and workspace.named_workbench("Analysis").members.has(tip),
			"note links or workbench did not survive restart"):
		return
	research._open_bookmark(research.data.bookmarks[0])
	if not await _wait(func() -> bool:
			return app.view == app.CODE_VIEW and app.code_world.city._active().get("path") == raw,
			"bookmark did not recover the historical Code World selection"):
		return
	research._open_export()
	var exchange := ProjectSettings.globalize_path(folder.path_join("study.repoview"))
	research.file_picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	research._file_selected(exchange)
	if not _check(FileAccess.file_exists(exchange), "exchange export failed: " + research.status.text):
		return
	var text := FileAccess.get_file_as_string(exchange)
	if not _check(not text.contains(repository) and not text.contains("git_directory_key"), "export contains machine identifiers"):
		return
	app.close_repository()
	workspace._store = Store.new(folder.path_join("destination"), Store.SPATIAL_VERSION)
	app.open_repository(repository)
	if not await _wait(func() -> bool: return app.selected == tip and not research.data.is_empty(), "destination repository did not open"):
		return
	if not _check(research.data.bookmarks.is_empty() and workspace.create_workspace("Analysis", [tip]),
			"destination failed to open an independent application data directory"):
		return
	var local := {"id": "note-1", "title": "Existing destination note", "created": 1, "modified": 1}
	if not _check(research._put(local, research.NOTES), "unrelated local record could not be saved"):
		return
	research.file_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	research._file_selected(exchange)
	if not await _wait(func() -> bool: return not research.preview.get_ok_button().disabled,
			"import preview did not verify object availability"):
		return
	if not _check(research.preview_text.text.contains(MISSING), "preview omitted the missing commit"):
		return
	if not _check(not research.preview_text.text.contains(Research.label("Checking referenced commits…")),
			"resolved import preview still claims to be checking commits"):
		return
	research.preview.hide()
	research._confirmed()
	if not _check(research.data.notes.size() == 2 and research.data.notes[0].title == local.title
			and research.data.notes[1].id != local.id and research.data.bookmarks[0].state.workbench == "Analysis (2)"
			and workspace.named_workbench("Analysis (2)").members.has(tip), "merge replaced or disconnected existing records"):
		return
	if not _check(workspace.save_repository() == OK, "destination could not persist imported state"):
		return
	app.close_repository()
	app.open_repository(repository)
	if not await _wait(func() -> bool: return app.selected == tip and research.data.get("notes", []).size() == 2,
			"imported research records did not survive restart"):
		return
	if not _check(workspace.named_workbench("Analysis (2)").offsets.get("river", {}).get(tip) == Vector3(12, 0, -15),
			"portable workbench lost its sparse offset"):
		return
	var corrupt := ProjectSettings.globalize_path(folder.path_join("corrupt.repoview"))
	var output := FileAccess.open(corrupt, FileAccess.WRITE)
	output.store_string("{ broken")
	output.close()
	research._file_selected(corrupt)
	if not _check(research.pending_import.is_empty() and research.data.notes.size() == 2,
			"invalid data changed the research library"):
		return
	print("RepoVerse research smoke passed · disk restart, historical path, linked note, portable workbench, missing commit and malformed exchange")
	app.queue_free()
	await process_frame
	quit()


func _migration() -> bool:
	var directory := folder.path_join("migration")
	var identity := "fixture-object-directory"
	var legacy := Store.new(directory)
	if not _check(legacy.load(identity).error == OK and legacy.save({"layout": "tree"}) == OK,
			"could not write version 1 workspace"):
		return false
	var current := Store.new(directory, Store.SPATIAL_VERSION)
	var previous := current.load(identity)
	if not _check(previous.error == OK and previous.data.layout == "tree",
			"version 2 reader lost version 1 workspace layout"):
		return false
	previous.data.research = {"bookmarks": ["new data"]}
	return _check(current.save(previous.data) == OK and current.load(identity).data == previous.data,
		"version 2 workspace lost migrated or new data") and _check(
		legacy.load(identity).error == ERR_FILE_UNRECOGNIZED and legacy.save({}) == ERR_FILE_UNRECOGNIZED,
		"version 1 reader could overwrite migrated research records")
