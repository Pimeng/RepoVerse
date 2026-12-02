extends Node
## Connects analysis windows to the current repository session and existing navigation.

const UI = preload("res://scripts/ui.gd")
const Text = preload("res://components/analysis_ui.gd")
const Lifecycle = preload("res://components/file_lifecycle.gd")
const Analytics = preload("res://components/repository_analytics.gd")

var app
var lifecycle := Lifecycle.new()
var analytics := Analytics.new()
var progress := Timer.new()
var diff_return := {}

func _ready() -> void:
	add_child(lifecycle)
	add_child(analytics)
	progress.wait_time = 0.14
	progress.timeout.connect(_progress)
	add_child(progress)
	lifecycle.requested.connect(func(id: String, path: PackedByteArray) -> void:
		if not app._track("file_lifecycle", app.bridge.file_lifecycle(id, path), Text.t("Loading file history…")):
			lifecycle.problem("file_lifecycle", UI.t("File unavailable at this revision."))
		else:
			progress.start())
	lifecycle.preview_requested.connect(func(version: Dictionary) -> void:
		if not app._track("lifecycle_preview", app.bridge.lifecycle_preview(version.commit, version.blob, version.path), ""):
			lifecycle.problem("lifecycle_preview", UI.t("File unavailable at this revision.")))
	lifecycle.diff_requested.connect(_open_diff)
	lifecycle.locate_requested.connect(_open_commit)
	lifecycle.city_requested.connect(func(id: String, path: PackedByteArray) -> void: _open_path(id, path, false))
	lifecycle.canceled.connect(func() -> void:
		_cancel("file_lifecycle")
		_cancel("lifecycle_preview"))
	lifecycle.changed.connect(func() -> void:
		if lifecycle.player.is_stopped():
			app.journal.changed(Text.t("File lifecycle"), 0.2))
	analytics.requested.connect(func(id: String, dir: PackedByteArray, at: int, limit: int, days: int, start: int, end: int) -> void:
		if not app._track("repository_analytics", app.bridge.repository_analytics(id, dir, at, limit, days, start, end), Text.t("Analyzing history…")):
			analytics.problem(UI.t("Commit hash or reference"))
		else:
			progress.start())
	analytics.canceled.connect(func() -> void: _cancel("repository_analytics"))
	analytics.overlay_changed.connect(app.code_world.city.set_analysis)
	analytics.path_requested.connect(_open_path)
	analytics.commit_requested.connect(_open_commit)
	analytics.city_requested.connect(func(id: String) -> void: _open_path(id, PackedByteArray(), true))
	analytics.changed.connect(func() -> void: app.journal.changed(Text.t("Repository analytics"), 0.2))
	app.files.lifecycle_requested.connect(_open_lifecycle)
	app.diff.lifecycle_requested.connect(_open_lifecycle)
	app.code_world.city.lifecycle_requested.connect(_open_lifecycle)
	app.code_world.search.lifecycle_requested.connect(_open_lifecycle)
	app.code_world.analysis_requested.connect(analytics.open_city)
	app.history.contributors_requested.connect(func(id: String) -> void:
		analytics.open_contributors(app.selected if id.is_empty() else id))
	app.query_ready.connect(func(kind: String, data: Dictionary) -> void:
		if kind == "code_world":
			analytics.set_city_frame(data))

func reset() -> void:
	diff_return = {}
	lifecycle.reset()
	analytics.reset()
	progress.stop()

func capture() -> Dictionary:
	return {"lifecycle": lifecycle.capture(), "analytics": analytics.capture()}

func restore(state: Dictionary) -> void:
	lifecycle.restore(state.get("lifecycle", {}))
	analytics.restore(state.get("analytics", {}))

func install(kind: String, data: Dictionary) -> void:
	match kind:
		"file_lifecycle": lifecycle.install(data)
		"lifecycle_preview": lifecycle.install_preview(data)
		"repository_analytics": analytics.install(data)

func problem(kind: String, message: String) -> void:
	if kind == "repository_analytics":
		analytics.problem(message)
	else:
		lifecycle.problem(kind, message)

func _progress() -> void:
	if app.jobs.has("file_lifecycle"):
		lifecycle.set_progress(app.bridge.progress(app.jobs.file_lifecycle.id))
	if app.jobs.has("repository_analytics"):
		analytics.set_progress(app.bridge.progress(app.jobs.repository_analytics.id))
	if not app.jobs.has("file_lifecycle") and not app.jobs.has("repository_analytics"):
		progress.stop()

func _cancel(kind: String) -> void:
	if app.jobs.has(kind):
		app.bridge.cancel(app.jobs[kind].id)
		app.jobs.erase(kind)
		app._update_tasks()

func _open_lifecycle(revision: String, path: PackedByteArray) -> void:
	var id: String = app.bridge.resolve_id(revision)
	if not id.is_empty():
		lifecycle.open(id, path)

func _open_diff(from: String, to: String, before: PackedByteArray, after: PackedByteArray, pair: bool) -> void:
	app.journal.record(Text.t("File lifecycle"))
	diff_return = {"view": app.view, "from": from, "to": to, "before": before, "after": after}
	lifecycle.close()
	app.pending_change = -1
	app._show_view(4)
	app.diff.return_to_space.text = UI.t("Return") + " · " + Text.t("File lifecycle")
	app.diff.open_path(from, to, before, after, pair)

func return_to_lifecycle() -> bool:
	if diff_return.is_empty():
		return false
	var state := diff_return
	diff_return = {}
	if app.diff.from_field.text != state.from or app.diff.to_field.text != state.to or \
		app.diff.focused_old != state.before or app.diff.focused_new != state.after:
		return false
	app._show_view(state.view)
	lifecycle.reopen()
	return true

func _open_commit(id: String) -> void:
	if lifecycle.visible:
		app.journal.record(Text.t("File lifecycle"))
		lifecycle.close()
	if analytics.visible:
		analytics.close()
	if app.bridge.locate(id).y < 0:
		app._show_view(app.preferred_graph)
		app._select(id)
		app._notice(UI.t("Commit is outside the displayed graph. Search the snapshot to locate it."), UI.WARNING)
	else:
		app._navigate(id)

func _open_path(id: String, path: PackedByteArray, directory: bool) -> void:
	if lifecycle.visible:
		app.journal.record(Text.t("File lifecycle"))
		lifecycle.close()
	analytics.city_context = true
	app._show_view(app.CODE_VIEW)
	if directory:
		app.code_world.player.pause()
		app.code_world.load_view(id, "", path, 0)
	else:
		app.code_world.locate_file(id, path)
