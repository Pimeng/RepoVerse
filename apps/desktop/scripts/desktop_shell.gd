extends RefCounted

const UI = preload("res://scripts/ui.gd")
const Graph = preload("res://components/graph.gd")
const Inspector = preload("res://components/inspector.gd")
const History = preload("res://components/history.gd")
const References = preload("res://components/references.gd")
const Files = preload("res://components/files.gd")
const Diff = preload("res://components/diff.gd")
const Spatial = preload("res://components/spatial/explorer.gd")

static func build(app: Control) -> void:
	var base := ColorRect.new()
	base.color = UI.BG
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.add_child(base)
	var shell := UI.column(0)
	shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.add_child(shell)
	var header := UI.row(10)
	var brand := UI.row(9)
	var symbol := UI.label("◈", 27, UI.ACCENT)
	brand.add_child(symbol)
	brand.add_child(UI.label("RepoVerse", 22))
	brand.custom_minimum_size.x = 140
	header.add_child(brand)
	app.journal.app = app
	header.add_child(app.journal)
	app.repo_menu = MenuButton.new()
	app.repo_menu.clip_text = true
	app.repo_menu.text = UI.t("Open repository") + "  ▾"
	app.repo_menu.custom_minimum_size = Vector2(174, 35)
	app.repo_menu.get_popup().id_pressed.connect(app._repo_menu_action)
	app.repo_menu.about_to_popup.connect(app._rebuild_repo_menu)
	header.add_child(app.repo_menu)
	app.refresh_button = UI.button("↻", app.refresh_repository)
	app.refresh_button.tooltip_text = UI.t("Refresh")
	header.add_child(app.refresh_button)
	header.add_child(UI.spring())
	app.search_button = UI.button("⌕  " + UI.t("Search"), app._search)
	header.add_child(app.search_button)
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
	settings_menu.id_pressed.connect(app._settings_action)
	header.add_child(settings)
	shell.add_child(UI.panel(UI.margin(header, 18, 11, 18, 11), Color("#191f2b")))

	app.left_split = HSplitContainer.new()
	app.left_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	shell.add_child(app.left_split)
	app.left.build(app.VIEWS)
	app.left.view_requested.connect(app._show_view)
	app.left.references_requested.connect(app._refs_view)
	app.left.adjust_width(app.size.x)
	app.resized.connect(func() -> void: app.left.adjust_width(app.size.x))
	app.left_split.add_child(app.left)

	app.right_split = HSplitContainer.new()
	app.right_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.left_split.add_child(app.right_split)
	var central := UI.column(0)
	central.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.right_split.add_child(central)
	app.inspector = Inspector.new()
	app.right_split.add_child(app.inspector)

	app.graph_tools = UI.row()
	app.graph_info = UI.clip(UI.label(UI.t("Commit graph"), 17))
	app.graph_info.custom_minimum_size.x = 135
	app.graph_info.tooltip_text = UI.t("Child → parent. Dashed edges indicate unavailable parents.")
	app.graph_tools.add_child(app.graph_info)
	app.graph_tools.add_child(UI.spring())
	app.more_button = UI.button(UI.t("Load more"), app._more)
	app.graph_tools.add_child(app.more_button)
	app.graph_tools.add_child(UI.button("−", func() -> void: app._toolbar_zoom(1.0 / 1.25)))
	app.graph_tools.add_child(UI.button("+", func() -> void: app._toolbar_zoom(1.25)))
	app.graph_tools.add_child(UI.button(UI.t("Fit view"), func() -> void: app.graph.fit()))
	app.locate_button = UI.button("⌖", app._locate_dialog)
	app.locate_button.tooltip_text = UI.t("Locate")
	app.graph_tools.add_child(app.locate_button)
	app.focus_menu.app = app
	app.graph_tools.add_child(app.focus_menu)
	central.add_child(UI.panel(UI.margin(app.graph_tools, 14, 8, 14, 8)))
	app.banner = UI.wrap(UI.label("", 13, UI.ACCENT))
	app.banner.visible = false
	central.add_child(UI.margin(app.banner, 14, 8, 14, 0))
	app.welcome = welcome_surface(app)
	app.welcome.size_flags_vertical = Control.SIZE_EXPAND_FILL
	central.add_child(app.welcome)

	app.view_stack = Control.new()
	app.view_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	app.view_stack.clip_contents = true
	central.add_child(app.view_stack)
	app.graph = Graph.new()
	app._add_view(app.graph, false)
	app.history = History.new()
	app._add_view(app.history)
	app.refs = References.new()
	app._add_view(app.refs)
	app.files = Files.new()
	app._add_view(app.files)
	app.diff = Diff.new()
	app._add_view(app.diff)
	app.spatial = Spatial.new()
	app.spatial.persist_workspace = not app.nonpersistent
	app._add_view(app.spatial, false)
	app.code_world = preload("res://components/code_workspace.gd").new()
	app.code_world.app = app
	app._add_view(app.code_world, false)

	var status := UI.row(12)
	app.footer_repo = UI.clip(UI.label(UI.t("No active repository"), 12, UI.MUTED))
	app.footer_repo.custom_minimum_size.x = 140
	app.footer_repo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.add_child(app.footer_repo)
	app.footer_task = UI.clip(UI.label(UI.t("Ready"), 12, UI.MUTED))
	app.footer_task.custom_minimum_size.x = 115
	status.add_child(app.footer_task)
	app.progress = ProgressBar.new()
	app.progress.show_percentage = false
	app.progress.custom_minimum_size = Vector2(92, 6)
	app.progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status.add_child(app.progress)
	app.stop_task = UI.button(UI.t("Cancel"), app._cancel_active)
	app.stop_task.custom_minimum_size.y = 23
	status.add_child(app.stop_task)
	status.add_child(UI.label("●  " + UI.t("Read-only"), 12, UI.GREEN))
	shell.add_child(UI.panel(UI.margin(status, 15, 4, 15, 4), Color("#191f2b")))
	app.picker = FileDialog.new()
	app.picker.title = UI.t("Open a local Git repository")
	app.picker.access = FileDialog.ACCESS_FILESYSTEM
	app.picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	app.picker.use_native_dialog = true
	app.picker.dir_selected.connect(app.open_repository)
	app.add_child(app.picker)

static func welcome_surface(app: Control) -> CenterContainer:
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
	app.open_button = UI.button(UI.t("Open folder"), app._choose_folder, true)
	actions.add_child(app.open_button)
	column.add_child(actions)
	app.feedback = UI.wrap(UI.label("", 13, UI.ACCENT))
	app.feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(app.feedback)
	center.add_child(column)
	return center
