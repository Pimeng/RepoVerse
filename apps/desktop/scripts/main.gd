extends Control

const UI = preload("res://scripts/ui.gd")
const Config = preload("res://scripts/config.gd")
const Graph = preload("res://components/graph.gd")
const Inspector = preload("res://components/inspector.gd")
const History = preload("res://components/history.gd")
const References = preload("res://components/references.gd")
const Files = preload("res://components/files.gd")
const Diff = preload("res://components/diff.gd")
const Spatial = preload("res://components/spatial/explorer.gd")
const INITIAL_LIMIT := 100000
const SPATIAL_VIEW := 5
const VIEWS := ["Topology", "History", "References", "Files", "Diff", "3D Explorer"]

signal repository_ready(data: Dictionary)
signal selection_ready(data: Dictionary)
signal query_ready(kind: String, data: Dictionary)
signal first_graph_paint(duration_us: int)

var bridge := RepositoryBridge.new()
var journal := preload("res://components/exploration_history.gd").new()
var preferences := preload("res://components/workspace_settings.gd").new()
var pending_location := {}
var rebuild_cache := false
var search_button: Button
var last_spatial_selection := ""
var last_graph_selection := ""
var view_transition: Tween
var open_button: Button
var config := Config.new()
var graph: Graph
var inspector: Inspector
var history: History
var refs: References
var files: Files
var diff: Diff
var spatial: Spatial
var session := {}
var selected := ""
var repo_path := ""
var pending_path := ""
var jobs := {}
var limit := INITIAL_LIMIT
var view := 0
var opened_at := 0
var nonpersistent := false
var smoke := false
var smoke_spatial := false
var reload_camera := false
var pending_change := -1
var picker: FileDialog
var left := preload("res://components/navigation.gd").new()
var left_split: HSplitContainer
var right_split: HSplitContainer
var repo_menu: MenuButton
var refresh_button: Button
var graph_tools: HBoxContainer
var more_button: Button
var locate_button: Button
var focus_menu := preload("res://components/focus_menu.gd").new()
var graph_info: Label
var banner: Label
var footer_repo: Label
var footer_task: Label
var progress: ProgressBar
var stop_task: Button
var welcome: CenterContainer
var work_area: MarginContainer
var view_stack: Control
var sections: Array[Control] = []
var feedback: Label
var selected_reference := ""
var tracing := false
var idle_timer: Timer
var preferred_graph := 0
var cinema_layout := {}
var spatial_active := false

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	nonpersistent = "--no-restore" in args or "--smoke" in args or "--smoke-spatial" in args
	smoke = "--smoke" in args
	smoke_spatial = "--smoke-spatial" in args
	if smoke_spatial:
		get_tree().create_timer(35.0).timeout.connect(func() -> void: get_tree().quit(5))
	var locale: String = config.read("language", "en") if not nonpersistent else "en"
	TranslationServer.set_locale(locale if locale in ["en", "zh_CN"] else "en")
	_set_scale(1.0 if nonpersistent else config.read("scale", 0.0))
	theme = UI.make_theme()
	_build()
	_connect_views()
	preferences.app = self
	add_child(preferences)
	preferences.load_config()
	preferences.shortcuts_changed.connect(_shortcut_hints)
	_shortcut_hints()
	if not nonpersistent:
		var appearance: Variant = config.read("appearance", {})
		if appearance is Dictionary:
			for key: String in spatial.DEFAULTS:
				if appearance.has(key) and typeof(appearance[key]) == typeof(spatial.DEFAULTS[key]):
					if not appearance[key] is float or is_finite(appearance[key]):
						spatial.options[key] = appearance[key]
			spatial.options.color_mode = clampi(spatial.options.color_mode, -1, 3)
			spatial._apply_appearance()
	idle_timer = Timer.new()
	idle_timer.wait_time = 0.28
	idle_timer.one_shot = true
	idle_timer.timeout.connect(func() -> void:
		if jobs.is_empty() and not spatial_active:
			OS.low_processor_usage_mode = true)
	add_child(idle_timer)
	_wake()
	get_window().files_dropped.connect(_files_dropped)
	get_window().close_requested.connect(_save_config)
	var poll_refs := Timer.new()
	poll_refs.wait_time = 15.0
	poll_refs.autostart = true
	poll_refs.timeout.connect(func() -> void:
		if not session.is_empty() and not jobs.has("snapshot"):
			_track("refs", bridge.check_refs(), ""))
	add_child(poll_refs)
	_show_view(0)
	_show_welcome(true)
	if not nonpersistent:
		_restore_window()
	_update_tasks()
	var supplied := _arg(args, "--smoke")
	if supplied.is_empty():
		supplied = _arg(args, "--smoke-spatial")
	if supplied.is_empty():
		supplied = _arg(args, "--open")
	if supplied.is_empty() and not nonpersistent:
		supplied = config.read("last", "")
		reload_camera = not supplied.is_empty()
	if not supplied.is_empty():
		open_repository.call_deferred(supplied)

func _arg(args: PackedStringArray, key: String) -> String:
	var index := args.find(key)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else ""

func _build() -> void:
	var base := ColorRect.new()
	base.color = UI.BG
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(base)
	var shell := UI.column(0)
	shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shell)
	var header := UI.row(10)
	var brand := UI.row(9)
	var symbol := UI.label("◈", 27, UI.ACCENT)
	brand.add_child(symbol)
	brand.add_child(UI.label("RepoVerse", 22))
	brand.custom_minimum_size.x = 140
	header.add_child(brand)
	journal.app = self
	header.add_child(journal)
	repo_menu = MenuButton.new()
	repo_menu.clip_text = true
	repo_menu.text = UI.t("Open repository") + "  ▾"
	repo_menu.custom_minimum_size = Vector2(174, 35)
	repo_menu.get_popup().id_pressed.connect(_repo_menu_action)
	repo_menu.about_to_popup.connect(_rebuild_repo_menu)
	header.add_child(repo_menu)
	refresh_button = UI.button("↻", refresh_repository)
	refresh_button.tooltip_text = UI.t("Refresh")
	header.add_child(refresh_button)
	header.add_child(UI.spring())
	search_button = UI.button("⌕  " + UI.t("Search"), _search)
	header.add_child(search_button)
	var settings := MenuButton.new()
	settings.text = UI.t("Settings") + "  ▾"
	settings.custom_minimum_size.y = 32
	var settings_menu := settings.get_popup()
	settings_menu.add_item(UI.t("Workspace settings…"), 20)
	settings_menu.add_item(UI.t("Toggle navigation"), 1)
	settings_menu.add_item(UI.t("Toggle inspector"), 2)
	settings_menu.add_separator(UI.t("Language"))
	settings_menu.add_radio_check_item("English", 3)
	settings_menu.add_radio_check_item("简体中文", 4)
	settings_menu.set_item_checked(settings_menu.get_item_index(3 if TranslationServer.get_locale() == "en" else 4), true)
	settings_menu.add_separator(UI.t("Interface scale"))
	settings_menu.add_item(UI.t("System"), 10)
	settings_menu.add_item("100%", 11)
	settings_menu.add_item("125%", 12)
	settings_menu.add_item("150%", 13)
	settings_menu.id_pressed.connect(_settings_action)
	header.add_child(settings)
	shell.add_child(UI.panel(UI.margin(header, 18, 11, 18, 11), Color("#191f2b")))

	left_split = HSplitContainer.new()
	left_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	shell.add_child(left_split)
	left.build(VIEWS)
	left.view_requested.connect(_show_view)
	left.references_requested.connect(_refs_view)
	left.adjust_width(size.x)
	resized.connect(func() -> void: left.adjust_width(size.x))
	left_split.add_child(left)

	right_split = HSplitContainer.new()
	right_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_split.add_child(right_split)
	var central := UI.column(0)
	central.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_split.add_child(central)
	inspector = Inspector.new()
	right_split.add_child(inspector)

	graph_tools = UI.row()
	graph_info = UI.clip(UI.label(UI.t("Commit graph"), 17))
	graph_info.custom_minimum_size.x = 135
	graph_info.tooltip_text = UI.t("Child → parent. Dashed edges indicate unavailable parents.")
	graph_tools.add_child(graph_info)
	graph_tools.add_child(UI.spring())
	more_button = UI.button(UI.t("Load more"), _more)
	graph_tools.add_child(more_button)
	graph_tools.add_child(UI.button("−", func() -> void: _toolbar_zoom(1.0 / 1.25)))
	graph_tools.add_child(UI.button("+", func() -> void: _toolbar_zoom(1.25)))
	graph_tools.add_child(UI.button(UI.t("Fit view"), func() -> void: graph.fit()))
	locate_button = UI.button("⌖", _locate_dialog)
	locate_button.tooltip_text = UI.t("Locate")
	graph_tools.add_child(locate_button)
	focus_menu.app = self
	graph_tools.add_child(focus_menu)
	central.add_child(UI.panel(UI.margin(graph_tools, 14, 8, 14, 8)))
	banner = UI.wrap(UI.label("", 13, UI.ACCENT))
	banner.visible = false
	central.add_child(UI.margin(banner, 14, 8, 14, 0))
	welcome = _welcome_surface()
	welcome.size_flags_vertical = Control.SIZE_EXPAND_FILL
	central.add_child(welcome)

	view_stack = Control.new()
	view_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view_stack.clip_contents = true
	central.add_child(view_stack)
	graph = Graph.new()
	_add_view(graph, false)
	history = History.new()
	_add_view(history)
	refs = References.new()
	_add_view(refs)
	files = Files.new()
	_add_view(files)
	diff = Diff.new()
	_add_view(diff)
	spatial = Spatial.new()
	spatial.persist_workspace = not nonpersistent
	_add_view(spatial, false)

	var status := UI.row(12)
	footer_repo = UI.clip(UI.label(UI.t("No active repository"), 12, UI.MUTED))
	footer_repo.custom_minimum_size.x = 140
	footer_repo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.add_child(footer_repo)
	footer_task = UI.clip(UI.label(UI.t("Ready"), 12, UI.MUTED))
	footer_task.custom_minimum_size.x = 115
	status.add_child(footer_task)
	progress = ProgressBar.new()
	progress.show_percentage = false
	progress.custom_minimum_size = Vector2(92, 6)
	progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status.add_child(progress)
	stop_task = UI.button(UI.t("Cancel"), _cancel_active)
	stop_task.custom_minimum_size.y = 23
	status.add_child(stop_task)
	status.add_child(UI.label("●  " + UI.t("Read-only"), 12, UI.GREEN))
	shell.add_child(UI.panel(UI.margin(status, 15, 4, 15, 4), Color("#191f2b")))
	picker = FileDialog.new()
	picker.title = UI.t("Open a local Git repository")
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	picker.use_native_dialog = true
	picker.dir_selected.connect(open_repository)
	add_child(picker)

func _welcome_surface() -> CenterContainer:
	var center := CenterContainer.new()
	var column := UI.column(12)
	column.custom_minimum_size.x = 370
	var glyph := UI.label("◈", 51, UI.ACCENT)
	glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(glyph)
	for spec in [[UI.t("Explore a repository"), 29, UI.TEXT],
		[UI.t("Browse the evolution of a local Git repository."), 15, UI.MUTED],
		[UI.t("Choose a folder or drop it anywhere in this window."), 13, UI.QUIET]]:
		var text := UI.wrap(UI.label(spec[0], spec[1], spec[2]))
		text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		column.add_child(text)
	var actions := CenterContainer.new()
	open_button = UI.button(UI.t("Open folder"), _choose_folder, true)
	actions.add_child(open_button)
	column.add_child(actions)
	feedback = UI.wrap(UI.label("", 13, UI.ACCENT))
	feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(feedback)
	center.add_child(column)
	return center

func _shortcut_hints() -> void:
	open_button.text = "%s   %s" % [UI.t("Open folder"), preferences.shortcut("Open repository")]
	search_button.tooltip_text = preferences.shortcut("Search")
	journal.back_button.tooltip_text = "%s · %s" % [UI.t("Back"), preferences.shortcut("Back")]
	journal.next_button.tooltip_text = "%s · %s" % [UI.t("Forward"), preferences.shortcut("Forward")]

func _add_view(component: Control, inset := true) -> void:
	var container: Control = UI.margin(component, 14, 12, 14, 12) if inset else component
	container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sections.append(container)
	view_stack.add_child(container)

func _connect_views() -> void:
	graph.bridge = bridge
	graph.commit_picked.connect(_select)
	graph.camera_changed.connect(func(offset: Vector2, zoom: float) -> void:
		bridge.set_viewport(offset.x, offset.y, zoom)
		if view == 0:
			journal.changed(UI.t("Camera"), 0.35)
		_wake())
	graph.first_paint.connect(func(duration: int) -> void:
		first_graph_paint.emit(duration)
		if smoke:
			print("RepoVerse smoke: %d real commits, first graph draw %.2f ms" % [session.count, duration / 1000.0])
			get_tree().quit(0))
	inspector.locate_commit.connect(_navigate)
	inspector.trace_requested.connect(_trace)
	inspector.browse_files.connect(func(id: String) -> void: _show_view(3); files.open(id))
	inspector.compare_requested.connect(func(from: String, to: String) -> void: _show_view(4); diff.open(from, to))
	inspector.changed_file_requested.connect(func(from: String, to: String, index: int) -> void:
		pending_change = index
		_show_view(4)
		diff.open(from, to))
	inspector.changes_requested.connect(func(from: String, to: String) -> void: _track("changes", bridge.changes(from, to), ""))
	history.commit_picked.connect(func(id: String) -> void: _history_result(id, false))
	history.workspace_requested.connect(func(ids: Array) -> void:
		_show_view(SPATIAL_VIEW)
		spatial.workbench.extract(ids))
	history.commit_activated.connect(func(id: String) -> void: _history_result(id, true))
	history.invalidated.connect(func() -> void:
		bridge.cancel_query("history")
		jobs.erase("history")
		pending_location = {}
		spatial.player.set_search_rows(PackedInt32Array())
		_update_tasks())
	history.query.connect(func(text: String, tip: String, offset: int, criteria: Dictionary) -> void:
		journal.changed(UI.t("Search"))
		_track("history", bridge.search_history(text, tip, offset, criteria), UI.t("Searching…")))
	refs.locate.connect(_navigate)
	refs.highlight.connect(_highlight)
	refs.clear_highlight.connect(func() -> void:
		focus_menu.reset()
		selected_reference = ""
		tracing = false
		bridge.cancel_query("highlight")
		jobs.erase("highlight")
		_show_highlight(PackedInt32Array())
		_update_tasks())
	files.tree_requested.connect(func(id: String) -> void:
		jobs.erase("preview")
		if not _track("tree", bridge.tree(id), UI.t("Loading…")):
			files.show_error(UI.t("Commit hash or reference")))
	files.preview_requested.connect(func(tree: String, id: String, path: PackedByteArray) -> void:
		_track("preview", bridge.preview(tree, id, path), UI.t("Loading…")))
	files.preview_invalidated.connect(func() -> void:
		bridge.cancel_query("preview")
		jobs.erase("preview")
		_update_tasks())
	diff.compare_requested.connect(func(from: String, to: String) -> void:
		if not _track("diff", bridge.compare(from, to), UI.t("Loading…")):
			diff.set_problem(UI.t("Commit hash or reference")))
	diff.compare_path_requested.connect(func(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray) -> void:
		pending_change = -1
		if not _track("diff", bridge.compare_path(from, to, old_path, new_path), UI.t("Loading…")):
			diff.set_problem(UI.t("Commit hash or reference")))
	diff.return_requested.connect(func() -> void: _show_view(SPATIAL_VIEW))
	spatial.bridge = bridge
	spatial.layout_requested.connect(func(kind: int, real: bool, spacing: float) -> void:
		journal.changed(UI.t("Layout"))
		_track("spatial", bridge.spatial(kind, real, spacing), UI.t("Building spatial layout…")))
	spatial.slice_requested.connect(func(criteria: Dictionary) -> void:
		journal.changed(UI.t("Filters"))
		if not _track("slice", bridge.history_slice(criteria), UI.t("Calculating activity…")):
			spatial.slices.show_error(UI.t("Commit hash or reference")))
	spatial.slice_changed.connect(graph.set_slice)
	spatial.commit_picked.connect(_select)
	spatial.locate_requested.connect(_navigate)
	spatial.trace_requested.connect(func(id: String) -> void: _trace(id))
	spatial.compare_requested.connect(func(from: String, to: String, index: int) -> void:
		pending_change = index
		_show_view(4)
		diff.open(from, to))
	spatial.comparison.comparison_requested.connect(func(from: String, to: String) -> void:
		if not _track("comparison", bridge.compare_workspace(from, to), UI.t("Comparing commits…")):
			spatial.comparison.show_error(UI.t("Commit hash or reference")))
	spatial.comparison.cancel_requested.connect(func() -> void:
		if jobs.has("comparison"):
			bridge.cancel(jobs.comparison.id))
	spatial.comparison.diff_requested.connect(func(from: String, to: String, index: int) -> void:
		pending_change = index
		_show_view(4)
		diff.open(from, to))
	spatial.comparison.path_diff_requested.connect(func(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray) -> void:
		pending_change = -1
		_show_view(4)
		diff.open_path(from, to, old_path, new_path))
	spatial.related_requested.connect(func(revision: String, direction: String) -> void:
		if not _track("related", bridge.select_related(revision, direction), UI.t("Finding related commits…")):
			_problem("related", UI.t("Commit hash or reference")))
	spatial.workbench.availability_requested.connect(func(ids: PackedStringArray) -> void:
		if not _track("workspace_availability", bridge.workspace_availability(ids), ""):
			spatial.workbench.availability_problem(UI.t("Availability unknown")))
	spatial.workbench.availability_canceled.connect(func() -> void:
		bridge.cancel_query("workspace_availability")
		jobs.erase("workspace_availability")
		_update_tasks())
	spatial.changes_requested.connect(func(from: String, to: String) -> void:
		if inspector.commit_id == to:
			inspector.choose_parent(from))
	spatial.browse_requested.connect(func(id: String, path: PackedByteArray) -> void:
		_show_view(3)
		files.open_at(id, Spatial.Local.split_path(path)))
	spatial.local.page_requested.connect(func(from: String, to: String, directory: PackedByteArray, offset: int) -> void:
		if not _track("inspection", bridge.inspection_changes(from, to, directory, offset), UI.t("Reading changes…")):
			spatial.local.show_error(UI.t("Commit hash or reference")))
	spatial.local.query_canceled.connect(func() -> void:
		bridge.cancel_query("inspection")
		jobs.erase("inspection")
		_update_tasks())
	spatial.local.diff_path_requested.connect(func(from: String, to: String, old_path: PackedByteArray, new_path: PackedByteArray) -> void:
		_show_view(4)
		diff.open_path(from, to, old_path, new_path))
	spatial.cinema_changed.connect(_cinema)
	spatial.activity_changed.connect(func(active: bool) -> void:
		if view == SPATIAL_VIEW:
			spatial_active = active
			_wake())
	spatial.spatial_ready.connect(_spatial_painted)
	spatial.place_changed.connect(func(label: String) -> void: journal.changed(label))
	spatial.player.navigated.connect(func() -> void: journal.changed(UI.t("Playback position")))
	spatial.world.camera.manual_motion.connect(func() -> void: journal.changed(UI.t("Camera"), 0.35))
	spatial.world.camera.flight_capture_changed.connect(func(active: bool) -> void:
		if not active:
			journal.changed(UI.t("Camera")))
	focus_menu.changed.connect(func() -> void: journal.changed(UI.t("Focus mode")))
	spatial.appearance_changed.connect(func() -> void:
		if not nonpersistent and config.read("appearance", {}) != spatial.options:
			config.put("appearance", spatial.options.duplicate())
			config.save())

func _show_view(index: int) -> void:
	var previous := view
	if index != previous:
		pending_location = {}
	if previous == SPATIAL_VIEW and previous != index:
		last_spatial_selection = selected
	if previous == 0 and previous != index:
		last_graph_selection = selected
	if index != SPATIAL_VIEW:
		spatial_active = false
	view = index
	if index == 0 or index == SPATIAL_VIEW:
		preferred_graph = index
	bridge.set_view(index)
	for i in VIEWS.size():
		left.buttons[i].set_pressed_no_signal(i == index)
		sections[i].visible = i == index
	var active := not session.is_empty()
	spatial.activate(active and index == SPATIAL_VIEW)
	if active and (session.count > 0 or index == 2):
		_show_welcome(false)
	graph_tools.visible = active
	for child in graph_tools.get_children():
		if child != graph_info:
			child.visible = index == 0
	graph_info.text = UI.t("Commit graph") if index == 0 else UI.t(VIEWS[index])
	locate_button.visible = index in [0, SPATIAL_VIEW]
	focus_menu.visible = index in [0, SPATIAL_VIEW]
	more_button.visible = index in [0, SPATIAL_VIEW] and session.get("more", false)
	more_button.disabled = session.get("count", 0) >= 1000000
	if not active:
		return
	if previous != index:
		journal.changed(UI.t("Workspace"))
		if not journal.restoring and not selected.is_empty():
			if index == SPATIAL_VIEW and selected != last_spatial_selection and (not spatial.first_layout or session.count > 150):
				spatial.focus_commit(bridge.locate(selected).y)
			elif index == 0 and selected != last_graph_selection:
				var row := bridge.locate(selected)
				if row.y >= 0 and not Rect2(Vector2.ZERO, graph.size).has_point(graph._point(row.x, row.y)):
					graph.locate(row)
	if index == 1:
		history.run()
	elif index == 3 and files.revision.is_empty() and not selected.is_empty():
		files.open(selected)
	if view_transition:
		view_transition.kill()
		sections[previous].modulate.a = 1.0
	if sections[index].is_inside_tree() and previous != index and not spatial.options.reduced_motion and spatial.options.animation > 0:
		_wake()
		sections[index].modulate.a = 0.72
		view_transition = create_tween()
		view_transition.tween_property(sections[index], "modulate:a", 1.0, UI.TRANSITION * spatial.options.animation)

func _cinema(active: bool) -> void:
	if active and cinema_layout.is_empty():
		cinema_layout = {"left": left.visible, "right": inspector.visible}
		left.hide()
		inspector.hide()
		graph_tools.hide()
	elif not active and not cinema_layout.is_empty():
		left.visible = cinema_layout.left
		inspector.visible = cinema_layout.right
		graph_tools.visible = not session.is_empty()
		cinema_layout = {}

func _spatial_painted(stats: Dictionary) -> void:
	if focus_menu.scope == focus_menu.Scope.REGION:
		focus_menu.apply_scope()
	if smoke_spatial:
		await RenderingServer.frame_post_draw
		if stats.total != session.count or stats.submitted_nodes + stats.submitted_aggregates <= 0:
			get_tree().quit(6)
		else:
			print("RepoVerse spatial smoke: %d real commits, %d submitted nodes, %d aggregates" % [
				stats.total, stats.submitted_nodes, stats.submitted_aggregates])
			get_tree().quit(0)

func _show_welcome(show_panel: bool) -> void:
	welcome.visible = show_panel
	view_stack.visible = not show_panel
	graph_tools.visible = not show_panel
	refresh_button.disabled = show_panel
	search_button.disabled = show_panel
	for button in left.buttons:
		button.disabled = show_panel

func _choose_folder() -> void:
	picker.popup_centered_ratio(0.63)

func _files_dropped(paths: PackedStringArray) -> void:
	if paths.is_empty():
		return
	var path := paths[0]
	if FileAccess.file_exists(path):
		path = path.get_base_dir()
	open_repository(path)

func open_repository(path: String) -> void:
	if path.is_empty():
		return
	opened_at = Time.get_ticks_usec()
	pending_path = path
	_reset_repository()
	feedback.text = UI.t("Loading repository…")
	footer_repo.text = UI.t("Loading repository…")
	if not _track("snapshot", bridge.open(path, limit), UI.t("Loading repository…")):
		feedback.text = UI.t("Git unavailable")

func close_repository() -> void:
	pending_path = ""
	repo_path = ""
	bridge.close()
	_reset_repository()
	feedback.text = ""
	footer_repo.text = UI.t("No active repository")
	if not nonpersistent:
		config.put("last", "")
		config.save()

func _reset_repository() -> void:
	spatial.workbench.close_inventory()
	journal.reset()
	pending_location = {}
	rebuild_cache = false
	last_spatial_selection = ""
	last_graph_selection = ""
	focus_menu.reset()
	spatial.activate(false)
	session.clear()
	jobs.clear()
	pending_change = -1
	selected = ""
	selected_reference = ""
	tracing = false
	limit = INITIAL_LIMIT
	_show_welcome(true)
	inspector.reset()
	history.reset([])
	refs.set_entries([])
	files.reset()
	diff.reset()
	graph.set_snapshot({}, false)
	spatial.set_snapshot({}, false)
	banner.hide()
	repo_menu.text = UI.t("Open repository") + "  ▾"
	left.set_references([])

func refresh_repository() -> void:
	if not repo_path.is_empty():
		reload_camera = false
		open_repository(repo_path)

func _more() -> void:
	if jobs.has("snapshot") or not session.get("more", false) or session.get("count", 0) >= 1000000:
		return
	limit = mini(1000000, maxi(limit + 100000, limit * 2))
	_track("snapshot", bridge.load_more(limit), UI.t("Loading repository…"))

func _process(_delta: float) -> void:
	for i in range(12):
		var event := bridge.poll()
		if event.is_empty():
			break
		_on_event(event)
	_update_tasks()

func _track(kind: String, id: int, text: String) -> bool:
	if id <= 0:
		return false
	jobs[kind] = {"id": id, "text": text}
	_wake()
	_update_tasks()
	return true

func _current_job() -> Dictionary:
	var current := {}
	for job: Dictionary in jobs.values():
		if not job.text.is_empty() and (current.is_empty() or job.id > current.id):
			current = job
	return current

func _update_tasks() -> void:
	var active := not jobs.is_empty()
	if not active and is_processing():
		_wake()
	set_process(active)
	var task := _current_job()
	progress.visible = not task.is_empty()
	stop_task.visible = progress.visible
	if progress.visible:
		var amount := maxi(0, bridge.progress(task.id))
		progress.value = amount
		footer_task.text = "%s  %d%%" % [task.text, amount]
	else:
		footer_task.text = UI.t("Ready")

func _cancel_active() -> void:
	var task := _current_job()
	if not task.is_empty():
		bridge.cancel(task.id)

func _on_event(event: Dictionary) -> void:
	var kind: String = event.kind
	if not jobs.has(kind) or jobs[kind].id != event.id:
		return
	jobs.erase(kind)
	if not event.ok:
		_problem(kind, UI.t("Canceled") if event.canceled else event.error)
		return
	var data: Dictionary = event.data
	match kind:
		"snapshot": _show_snapshot(data)
		"inspector":
			if selected == data.id:
				graph.select_row(data.get("row", -1))
				inspector.show_commit(data)
				journal.restore_parent()
				spatial.local.use_commit(data)
				selection_ready.emit(data)
		"changes":
			inspector.show_changes(data)
		"inspection": spatial.local.use_page(data)
		"tree": files.show_tree(data)
		"preview": files.show_preview(data)
		"diff":
			diff.show_diff(data)
			if pending_change >= 0:
				diff.focus_change(pending_change)
				pending_change = -1
		"comparison": spatial.comparison.install(data)
		"related": spatial.install_related(data)
		"workspace_availability": spatial.workbench.install_availability(data)
		"history":
			history.show_results(data)
			var rows := PackedInt32Array()
			if not history.search.text.strip_edges().is_empty() or history.reference.selected > 0 or history.criteria.size() > 1 or history.merges.button_pressed:
				for entry: Dictionary in data.entries:
					rows.append(entry.row)
			spatial.player.set_search_rows(rows)
		"highlight": _show_highlight(event.rows)
		"spatial":
			spatial.install_layout(data)
			journal.restore_space()
		"cache":
			session.cache_bytes = data.cache_bytes
			session.cache_status = data.cache_status
			if rebuild_cache:
				refresh_repository()
			else:
				banner.text = data.cache_status
				banner.show()
		"slice": spatial.install_slice(data)
		"refs":
			if data.changed:
				_refs_moved()
	query_ready.emit(kind, data)

func _show_snapshot(data: Dictionary) -> void:
	var continued := not session.is_empty()
	var location := pending_location
	pending_location = {}
	jobs.erase("spatial")
	jobs.erase("slice")
	session = data
	repo_path = pending_path
	repo_menu.text = (data.name if not data.name.is_empty() else UI.t("Repository")) + "  ▾"
	repo_menu.tooltip_text = repo_path
	var head: String = data.head_ref
	if data.head_state == "detached":
		head = UI.t("Detached HEAD")
	elif data.head_state == "unborn":
		head += "   ·   " + UI.t("No commits yet")
	var suffix := ("   ·   " + UI.t("Shallow")) if data.shallow else ""
	suffix += ("   ·   " + UI.t("Bare")) if data.bare else ""
	footer_repo.text = "%s   ·   %s   ·   %s   ·   Git %s%s" % [head, data.count, data.format.to_upper(), data.git, suffix]
	footer_repo.tooltip_text = "%s\n%d boundary parents" % [repo_path, data.missing]
	feedback.text = ""
	if not continued:
		var entries: Array = data.refs.duplicate()
		if data.head_state == "detached":
			entries.push_front({"name": "HEAD", "full": "HEAD", "target": data.head,
				"object": data.head, "head": true, "type": "other"})
		history.reset(entries)
		refs.set_entries(entries)
		left.set_references(entries)
	history.set_scope(data.get("covered", data.count), data.get("complete", not data.more))
	graph.set_snapshot(data, continued)
	spatial.set_snapshot(data, continued)
	if continued and not selected.is_empty():
		graph.select_row(bridge.locate(selected).y)
	if not nonpersistent:
		config.remember(repo_path)
	if data.count == 0:
		feedback.text = UI.t("No commits yet")
		_show_welcome(true)
		refresh_button.disabled = false
		for i in [2]:
			left.buttons[i].disabled = false
		if smoke or smoke_spatial:
			get_tree().quit(3)
	else:
		_show_welcome(false)
		var has_space := not spatial.pending_observation.is_empty() or not spatial.workspace.active_name.is_empty()
		_show_view(view if continued else (SPATIAL_VIEW if smoke_spatial or has_space else 0))
		if not continued:
			var initial: String = data.head if not data.head.is_empty() else bridge.graph_id(0)
			if has_space and not spatial.workspace.selection.is_empty():
				initial = spatial.workspace.selection.keys()[0]
			_select(initial)
		if continued and focus_menu.scope >= 0:
			focus_menu.apply_scope()
		elif continued and not selected_reference.is_empty():
			if tracing:
				_trace(selected_reference, false)
			else:
				_highlight(selected_reference, false)
	if reload_camera:
		var saved: Variant = config.read("camera", Vector3(0, 0, 1))
		if saved is Vector3 and saved.is_finite():
			graph.offset = Vector2(saved.x, saved.y)
			graph.zoom = clampf(saved.z, 0.000001, 2.35)
			graph._changed()
		reload_camera = false
	if data.moved:
		_refs_moved()
	if not location.is_empty() and bridge.locate(location.id).y >= 0:
		if location.navigate:
			_navigate(location.id)
		else:
			_select(location.id)
	if not continued:
		journal.record(UI.t("Open repository"))
	repository_ready.emit(data)

func _refs_moved() -> void:
	banner.text = UI.t("References changed") + "  ·  ↻ " + UI.t("Refresh")
	banner.show()

func _problem(kind: String, message: String) -> void:
	match kind:
		"snapshot":
			pending_location = {}
			if session.is_empty():
				feedback.text = message
				footer_repo.text = UI.t("No active repository")
			else:
				banner.text = message
				banner.show()
			if smoke or smoke_spatial:
				get_tree().quit(4)
		"inspector": inspector.reset(message)
		"changes":
			inspector.changes_error(message)
		"inspection": spatial.local.show_error(message)
		"preview", "tree": files.show_error(message)
		"diff":
			pending_change = -1
			diff.set_problem(message)
		"comparison": spatial.comparison.show_error(message)
		"workspace_availability": spatial.workbench.availability_problem(message)
		"history": history.paging.text = message
		"spatial": spatial.layout_error(message)
		"slice": spatial.slices.show_error(message)
		"refs", "highlight", "cache", "related":
			banner.text = message
			banner.show()

func _select(id: String) -> void:
	pending_location = {}
	if id.is_empty() or id == selected:
		return
	var full_id := bridge.resolve_id(id)
	if full_id == selected and not full_id.is_empty():
		return
	var job := bridge.select_commit(full_id)
	if job == 0:
		banner.text = UI.t("Commit hash or reference")
		banner.show()
		return
	var position := bridge.locate(full_id)
	selected = full_id
	journal.changed(UI.t("Commit"))
	inspector.reset(UI.t("Reading commit…"))
	history.set_selection(selected)
	graph.select_row(position.y)
	spatial.set_selection(selected, position.y)
	jobs.erase("changes")
	_track("inspector", job, UI.t("Reading commit…"))

func _navigate(id: String) -> void:
	if bridge.locate(id).y < 0:
		banner.text = UI.t("Commit is outside the displayed graph. Search the snapshot to locate it.")
		banner.show()
		return
	_show_welcome(false)
	_show_view(preferred_graph)
	var position := bridge.locate(id)
	if preferred_graph == SPATIAL_VIEW:
		spatial.focus_commit(position.y)
	else:
		graph.locate(position)
	_select(id)
	journal.changed(UI.t("Locate"))

func _history_result(id: String, navigate: bool) -> void:
	if bridge.locate(id).y >= 0:
		pending_location = {}
		if navigate:
			_navigate(id)
		else:
			_select(id)
		return
	var row := history.result_row(id)
	if row >= 0 and row < 1000000:
		pending_location = {"id": id, "navigate": navigate}
		if limit < row + 1 or not jobs.has("snapshot"):
			limit = maxi(limit, row + 1)
			_track("snapshot", bridge.load_more(limit), UI.t("Locating commit…"))
	elif row >= 1000000:
		_select(id)
		if navigate:
			banner.text = UI.t("Inspector opened. This commit is beyond the one-million-row graph limit.")
			banner.show()

func capture_context() -> Dictionary:
	return journal.capture()

func restore_context(state: Dictionary) -> void:
	journal.restore(state)

func _manage_cache(action: String) -> void:
	rebuild_cache = action == "rebuild"
	_track("cache", bridge.manage_cache("clear" if rebuild_cache else action), UI.t("Repository index"))

func _show_highlight(rows: PackedInt32Array) -> void:
	graph.highlight(rows)
	spatial.highlight(rows)

func capture_focus() -> Dictionary:
	return focus_menu.capture()

func restore_focus(value: Dictionary) -> void:
	focus_menu.restore(value)

func _highlight(id: String, navigate := true) -> void:
	focus_menu.reset()
	tracing = false
	selected_reference = id
	_track("highlight", bridge.highlight(id), UI.t("Reachable history"))
	if navigate:
		_navigate(id)

func _trace(id: String, navigate := true) -> void:
	focus_menu.reset()
	if tracing and selected_reference == id and navigate:
		tracing = false
		selected_reference = ""
		bridge.cancel_query("highlight")
		jobs.erase("highlight")
		_show_highlight(PackedInt32Array())
		_update_tasks()
		return
	tracing = true
	selected_reference = id
	_track("highlight", bridge.trace(id), UI.t("Trace ancestry"))
	if navigate:
		_navigate(id)

func _search() -> void:
	if session.is_empty():
		return
	_show_view(1)
	history.focus_search()

func _locate_dialog() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = UI.t("Locate")
	var input := UI.field(UI.t("Commit hash or reference"))
	input.custom_minimum_size.x = 320
	dialog.add_child(input)
	dialog.confirmed.connect(func() -> void: _navigate(input.text.strip_edges()); dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	input.text_submitted.connect(func(_text: String) -> void: dialog.confirmed.emit())
	add_child(dialog)
	dialog.popup_centered()
	input.grab_focus()

func _toolbar_zoom(scale: float) -> void:
	graph.zoom = clampf(graph.zoom * scale, 0.000001, 2.35)
	graph._changed()

func _refs_view(kind: String) -> void:
	if not session.is_empty():
		refs.show_kind(kind)
		_show_welcome(false)
		_show_view(2)

func _rebuild_repo_menu() -> void:
	var popup := repo_menu.get_popup()
	popup.clear()
	popup.add_item(UI.t("Open…"), 0)
	if not session.is_empty() or not pending_path.is_empty():
		popup.add_item(UI.t("Close repository"), 100)
	popup.add_separator(UI.t("Recent repositories"))
	var recent := config.recent()
	for i in recent.size():
		var path := recent[i]
		popup.add_item(path.get_file() if not path.get_file().is_empty() else path, i + 1)
		popup.set_item_tooltip(popup.item_count - 1, path)
	if recent.is_empty():
		popup.add_item(UI.t("No recent repositories"), -1)
		popup.set_item_disabled(popup.item_count - 1, true)

func _repo_menu_action(id: int) -> void:
	if id == 0:
		_choose_folder()
	elif id == 100:
		close_repository()
	elif id > 0 and id <= config.recent().size():
		open_repository(config.recent()[id - 1])

func _settings_action(id: int) -> void:
	match id:
		20: preferences.show_dialog()
		1: left.visible = not left.visible
		2: inspector.visible = not inspector.visible
		3, 4:
			config.put("language", "en" if id == 3 else "zh_CN")
			_save_config()
			get_tree().reload_current_scene()
		10, 11, 12, 13:
			var value: float = [0.0, 1.0, 1.25, 1.5][id - 10]
			config.put("scale", value)
			_set_scale(value)
			_save_config()

func _set_scale(requested: float) -> void:
	var window := get_window()
	var screen := DisplayServer.screen_get_usable_rect()
	var scale := requested
	if requested <= 0.0:
		scale = clampf(float(DisplayServer.screen_get_dpi()) / 96.0, 1.0, 1.5)
		scale = roundf(scale * 4.0) / 4.0
	if screen.has_area():
		scale = clampf(scale, 1.0, maxf(1.0, minf(screen.size.x / 920.0, screen.size.y / 600.0)))
	window.content_scale_size = Vector2i.ZERO
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_factor = scale
	window.min_size = Vector2i(Vector2(920, 600) * scale)

func _restore_window() -> void:
	var window := get_window()
	var screen := DisplayServer.screen_get_usable_rect()
	var saved_size: Variant = config.read("size", Vector2i(1440, 900))
	if saved_size is Vector2i and screen.has_area():
		window.size = saved_size.clamp(window.min_size, screen.size.max(window.min_size))
	var saved_position: Variant = config.read("position", window.position)
	if saved_position is Vector2i and screen.has_point(saved_position + Vector2i(80, 36)):
		window.position = saved_position
	left.visible = config.read("left_visible", true)
	inspector.visible = config.read("inspector_visible", true)
	left_split.split_offset = clampi(config.read("left_offset", 0), -30, 480)
	right_split.split_offset = clampi(config.read("right_offset", 0), -500, 100)
	if config.read("maximized", false):
		window.mode = Window.MODE_MAXIMIZED

func _save_config() -> void:
	if nonpersistent:
		return
	var window := get_window()
	if window.mode == Window.MODE_WINDOWED:
		config.put("size", window.size)
		config.put("position", window.position)
	config.put("maximized", window.mode == Window.MODE_MAXIMIZED)
	config.put("left_visible", left.visible)
	config.put("inspector_visible", inspector.visible)
	config.put("left_offset", left_split.split_offset)
	config.put("right_offset", right_split.split_offset)
	config.put("camera", Vector3(graph.offset.x, graph.offset.y, graph.zoom))
	config.save()

func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and ((view == SPATIAL_VIEW and not session.is_empty()
			and spatial.workbench.handle_key(event)) or preferences.handle(event)):
		get_viewport().set_input_as_handled()

func _input(event: InputEvent) -> void:
	if not journal.restored_player.is_empty() and (event is InputEventMouseButton or event is InputEventKey) and event.is_pressed():
		journal.restored_player = {}
	if OS.low_processor_usage_mode or (idle_timer != null and not idle_timer.is_stopped()):
		_wake()

func _wake() -> void:
	OS.low_processor_usage_mode = false
	if idle_timer != null:
		idle_timer.start()
