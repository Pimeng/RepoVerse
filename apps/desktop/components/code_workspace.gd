extends Control
## Coordinates one displayed immutable snapshot, ancestry playback, and comparison jobs.

const UI = preload("res://scripts/ui.gd")
const City = preload("res://components/code_world/city.gd")
const Evolution = preload("res://components/code_evolution.gd")
const Search = preload("res://components/code_search.gd")
const Store = preload("res://components/spatial/workspace_store.gd")
const Files = preload("res://components/files.gd")
const RESEARCH_LIBRARY_ITEM := 2147483647
const AnalysisText = preload("res://components/analysis_ui.gd")
signal analysis_requested(frame: Dictionary)
var app
var city := City.new()
var player := Evolution.new()
var search := Search.new()
var revision: LineEdit
var base: LineEdit
var versions := ConfirmationDialog.new()
var menu := MenuButton.new()
var status: Label
var data := {}
var origin := {}
var pending_path := PackedByteArray()
var restore_city := {}
var store := Store.new("user://code-research")
var records: Array = []
var preview := AcceptDialog.new()
var editor := CodeEdit.new()
var file_label: Label
var preview_entry := {}
var preview_name := ""
var resolving_diff := false
var active := false
var comparison := false
var base_id := ""
var revision_id := ""
var directory := PackedByteArray()
var offset := 0

func _ready() -> void:
	clip_contents = true
	var bar := UI.row(4)
	bar.add_child(UI.icon_button("back", UI.t("Return"), leave))
	var switch_version := UI.button(UI.t("Versions…"), _versions)
	switch_version.icon = UI.icon("branch", 14)
	switch_version.theme_type_variation = &"QuietButton"
	bar.add_child(switch_version)
	bar.add_child(UI.icon_button("layers", AnalysisText.t("Repository analytics"), func() -> void:
		if can_use_displayed():
			analysis_requested.emit(data)))
	menu.icon = UI.icon("bookmark", 14)
	menu.tooltip_text = UI.t("Research")
	menu.about_to_popup.connect(_research_menu)
	menu.get_popup().id_pressed.connect(_recall)
	bar.add_child(menu)
	status = UI.clip(UI.label("", 11, UI.ACCENT))
	status.add_theme_font_override("font", UI.font(true))
	status.add_theme_stylebox_override("normal", UI.box(Color(UI.ACCENT, 0.10), Color(UI.ACCENT, 0.35), 6, 8, 3))
	status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status.custom_minimum_size.x = 114
	bar.add_child(status)
	city.session_controls = bar
	city.evolution_controls = player
	city.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(city)
	add_child(search)
	versions.title = UI.t("Snapshot versions")
	var body := UI.column()
	body.custom_minimum_size.x = 360
	body.add_child(UI.label(UI.t("Target commit")))
	revision = UI.field(UI.t("Commit hash or reference"))
	body.add_child(revision)
	body.add_child(UI.label(UI.t("Comparison base (optional)")))
	base = UI.field(UI.t("Commit hash or reference"))
	body.add_child(base)
	body.add_child(UI.button(UI.t("Swap direction"), func() -> void:
		if not base.text.strip_edges().is_empty():
			var temp := revision.text
			revision.text = base.text
			base.text = temp))
	versions.add_child(body)
	add_child(versions)
	versions.confirmed.connect(func() -> void:
		player.pause()
		load_view(revision.text.strip_edges(), base.text.strip_edges(), directory, 0))
	city.selection_changed.connect(func(item: Dictionary) -> void:
		if active:
			app.inspector.code_selection(data, item)
			if not player.playing:
				app.journal.changed(UI.t("Code World"), 0.35))
	city.scene.camera.manual_motion.connect(func() -> void:
		if active and not player.playing:
			app.journal.changed(UI.t("Camera"), 0.35))
	city.directory_requested.connect(func(path: PackedByteArray) -> void:
		load_view(revision_id, base_id, path, 0))
	city.page_requested.connect(func(at: int) -> void: load_view(revision_id, base_id, directory, at))
	city.preview_requested.connect(_preview)
	city.diff_requested.connect(_diff)
	city.research_requested.connect(_record)
	city.search_requested.connect(open_search)
	search.requested.connect(func(query: String, ext: String, lo: int, hi: int, at: int) -> void:
		if can_use_displayed():
			track("code_search", app.bridge.code_search(revision_id, query, ext, lo, hi, at)))
	search.dismissed.connect(func() -> void: cancel("code_search"))
	search.located.connect(func(hit: Dictionary) -> void:
		load_view(revision_id, "", hit.directory, hit.offset, hit.path))
	player.path_requested.connect(func(route: PackedStringArray, count: int, step: int) -> void:
		if can_use_displayed():
			track("code_path", app.bridge.code_path(revision_id, route, count, step)))
	player.snapshot_requested.connect(func(id: String) -> void: load_view(id, "", directory, 0))
	preview.title = UI.t("File preview")
	var contents := UI.column(6)
	contents.custom_minimum_size = Vector2(500, 360)
	file_label = UI.clip(UI.label("", 13))
	contents.add_child(file_label)
	editor.editable = false
	editor.gutters_draw_line_numbers = true
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	contents.add_child(editor)
	preview.add_child(contents)
	add_child(preview)
	preview.visibility_changed.connect(func() -> void:
		if not preview.visible and not preview_entry.is_empty():
			preview_entry = {}
			cancel("preview"))

func set_floating_insets(right_margin: float) -> void:
	if is_instance_valid(city):
		city.set_floating_insets(right_margin)

func refresh_theme() -> void:
	if is_instance_valid(status):
		status.add_theme_stylebox_override("normal", UI.box(Color(UI.ACCENT, 0.10), Color(UI.ACCENT, 0.35), 6, 8, 3))
		status.add_theme_color_override("font_color", UI.ACCENT)
	if is_instance_valid(city) and is_instance_valid(city.scene):
		city.scene.refresh_theme()

func bind_repository(session: Dictionary) -> void:
	records.clear()
	if app.nonpersistent:
		return
	var identity := "%s\n%s" % [Marshalls.raw_to_base64(session.git_directory_key), session.format]
	var saved := store.load(identity)
	for item: Variant in saved.data.get("records", []) if saved.data.get("records") is Array else []:
		if item is Dictionary and item.get("type") == "historical_entry" and item.get("commit") is String and item.get("path") is PackedByteArray and item.get("display") is String:
			records.append(item)

func enter(previous: Dictionary, selected: String) -> void:
	active = true
	city.set_appearance(app.spatial.options)
	if not previous.is_empty():
		origin = previous
		load_view(selected, "", PackedByteArray(), 0)
	elif data.is_empty() and not app.jobs.has("code_world"):
		load_view(selected, "", PackedByteArray(), 0)
	else:
		app.inspector.code_selection(data, city._active())

func deactivate() -> void:
	active = false
	if resolving_diff:
		cancel("inspection")
		resolving_diff = false
	player.pause()
	player.waiting = false
	for kind in ["code_world", "code_search", "code_path"]:
		cancel(kind)
	search.hide()
	versions.hide()
	preview.hide()

func reset() -> void:
	deactivate()
	origin = {}
	data = {}
	restore_city = {}
	revision_id = ""
	base_id = ""
	directory = PackedByteArray()
	offset = 0
	pending_path = PackedByteArray()
	records.clear()
	recall_path = PackedByteArray()
	city.clear()
	player.reset()
	status.text = ""
	status.tooltip_text = ""

func leave() -> void:
	if not origin.is_empty():
		app.restore_context(origin)
	else:
		app._show_view(app.SPATIAL_VIEW)

func _versions() -> void:
	player.pause()
	revision.text = revision_id
	base.text = base_id
	versions.popup_centered()

func can_use_displayed() -> bool:
	return active and not revision_id.is_empty() and not app.jobs.has("code_world")

func open_search(query := "") -> void:
	if not can_use_displayed():
		return
	player.pause()
	recall_path = PackedByteArray()
	search.open(query)

func cancel(kind: String) -> void:
	if app and app.jobs.has(kind):
		app.bridge.cancel_query(kind)
		app.jobs.erase(kind)
		app._update_tasks()

func track(kind: String, id: int) -> bool:
	if app._track(kind, id, UI.t("Loading…")):
		return true
	cancel(kind)
	problem(kind, UI.t("Commit hash or reference"))
	return false

func load_view(id: String, from: String, path: PackedByteArray, at: int, focus := PackedByteArray(), observation := {}) -> void:
	if id.is_empty():
		return
	cancel("code_search")
	cancel("code_path")
	recall_path = PackedByteArray()
	pending_path = focus
	restore_city = observation
	if search.visible:
		search.hide()
	if preview.visible:
		preview.hide()
	if player.playing:
		player.waiting = true
	if resolving_diff:
		cancel("inspection")
		resolving_diff = false
	var job: int = app.bridge.code_world(id, path, at) if from.is_empty() else app.bridge.code_layers(from, id, path, at)
	if track("code_world", job):
		status.text = UI.t("Loading…")
		status.tooltip_text = status.text
		status.add_theme_color_override("font_color", UI.MUTED)

func install(kind: String, result: Dictionary) -> void:
	match kind:
		"code_world":
			data = result
			revision_id = data.commit
			directory = data.directory
			offset = data.offset
			comparison = data.get("comparison", false)
			base_id = data.get("from", "") if comparison else ""
			city.set_data(data)
			player.arrived(revision_id)
			if not restore_city.is_empty():
				city.restore_state(restore_city)
				restore_city = {}
			if not pending_path.is_empty():
				city.locate_path(pending_path)
				pending_path = PackedByteArray()
			status.text = (base_id.left(9) + " → " if comparison else "") + revision_id.left(12)
			status.tooltip_text = (base_id + "\n" if comparison else "") + revision_id
			status.add_theme_color_override("font_color", UI.ACCENT)
			if not player.playing:
				app.journal.changed(UI.t("Code World"))
		"code_search":
			if not recall_path.is_empty():
				var path := recall_path
				recall_path = PackedByteArray()
				if result.entries.is_empty() or result.entries[0].path != path:
					problem(kind, UI.t("File unavailable at this revision."))
				else:
					var hit: Dictionary = result.entries[0]
					load_view(result.commit, "", hit.directory, hit.offset, path)
			elif can_use_displayed() and search.visible and result.commit == revision_id:
				search.install(result)
		"code_path": player.install(result)
		"preview":
			Files.render_preview(editor, file_label, preview_name, preview_entry.get("kind", ""), result)

func problem(kind: String, message: String) -> void:
	if kind == "preview":
		file_label.text = message
	elif kind == "code_search" and search.visible:
		search.show_problem(message)
	else:
		player.pause()
		player.waiting = false
		pending_path = PackedByteArray()
		restore_city = {}
		status.text = message
		status.tooltip_text = message
		status.add_theme_color_override("font_color", UI.RED)

func _find_entry(commit: String, path: PackedByteArray) -> Dictionary:
	for entry: Dictionary in data.get("entries", []):
		if commit == data.commit and entry.path == path and not str(entry.get("id", "")).is_empty():
			return {"id": entry.id, "root": data.root, "kind": entry.kind, "display": entry.path_label}
		if commit == data.get("from", "") and entry.get("old_path") == path:
			return {"id": entry.old_id, "root": data.old_root, "kind": entry.old_kind, "display": entry.get("old_path_label", entry.path_label)}
	return {}

func _preview(commit: String, path: PackedByteArray) -> void:
	if not can_use_displayed():
		return
	player.pause()
	var entry := _find_entry(commit, path)
	if entry.is_empty():
		return
	preview_entry = entry
	preview_name = entry.display
	editor.text = ""
	file_label.text = preview_name + " · " + entry.id
	preview.popup_centered()
	if entry.kind not in ["submodule", "tree"]:
		track("preview", app.bridge.preview(entry.root, entry.id, path))

func _diff(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray) -> void:
	if not can_use_displayed():
		return
	player.pause()
	if data.get("from", "").is_empty():
		# The normal directory page has no change sides. Ask Git for the actual
		# parent comparison before focusing an added or renamed path in the viewer.
		resolving_diff = track("inspection", app.bridge.inspection_changes(from, to, new_path, -1))
		return
	open_diff(from, to, old_path, new_path)

func inspect_diff(result: Dictionary) -> void:
	resolving_diff = false
	if not result.entries.is_empty():
		var entry: Dictionary = result.entries[0]
		open_diff(result.from, result.to, entry.get("old_bytes", PackedByteArray()), entry.get("new_bytes", PackedByteArray()))
	else:
		status.text = UI.t("No changes")
		status.tooltip_text = result.from + " → " + result.to

func open_diff(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray) -> void:
	app.pending_change = -1
	app._show_view(4)
	app.diff.open_path(from, to, old_path, new_path)

func _record(commit: String, path: PackedByteArray) -> void:
	if not can_use_displayed():
		return
	var entry := _find_entry(commit, path)
	if entry.is_empty():
		return
	if not app.research.save_file_entry(commit, path, entry.display):
		problem("research", UI.t("Research records could not be read."))
		return
	for record: Dictionary in records:
		if record.commit == commit and record.path == path:
			return
	var record := {"type": "historical_entry", "kind": entry.kind, "commit": commit, "object": entry.id,
		"path": path, "display": entry.display}
	records.append(record)
	status.text = UI.t("Saved to research") + " · " + entry.display
	status.tooltip_text = status.text

func _research_menu() -> void:
	var popup := menu.get_popup()
	popup.clear()
	popup.add_item(app.research.label("Research library"), RESEARCH_LIBRARY_ITEM)
	if not records.is_empty():
		popup.add_separator()
	for index in records.size():
		popup.add_item("%s · %s" % [records[index].commit.left(9), records[index].display], index)

func _recall(index: int) -> void:
	if index == RESEARCH_LIBRARY_ITEM:
		app.research.show_library()
		return
	if not can_use_displayed():
		return
	var record: Dictionary = records[index]
	locate_file(record.commit, record.path)

func locate_file(commit: String, path: PackedByteArray) -> void:
	if not active or commit.is_empty() or path.is_empty():
		return
	if commit == revision_id and city.locate_path(path):
		return
	player.pause()
	# Locate the saved raw path even when a flat directory spans several pages.
	cancel("code_world")
	recall_path = path
	track("code_search", app.bridge.code_locate(commit, path))

var recall_path := PackedByteArray()

func capture() -> Dictionary:
	return {"commit": revision_id, "from": base_id, "directory": directory, "offset": offset, "city": city.capture_state(), "origin": origin}

func restore(state: Dictionary) -> void:
	if state.get("commit", "").is_empty():
		return
	player.pause()
	origin = state.get("origin", origin)
	load_view(state.commit, state.get("from", ""), state.directory, state.offset, PackedByteArray(), state.get("city", {}))

