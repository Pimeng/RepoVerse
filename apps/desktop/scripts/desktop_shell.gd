extends RefCounted
## Full-bleed canvas shell with Figma/Blender-style floating glass islands.

const UI = preload("res://scripts/ui.gd")
const Graph = preload("res://components/graph.gd")
const Inspector = preload("res://components/inspector.gd")
const History = preload("res://components/history.gd")
const References = preload("res://components/references.gd")
const Files = preload("res://components/files.gd")
const Diff = preload("res://components/diff.gd")
const Spatial = preload("res://components/spatial/explorer.gd")

class AmbientCanvas extends Control:
	const UIRef = preload("res://scripts/ui.gd")
	var glow_tex: GradientTexture2D
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		refresh_theme()
	func refresh_theme() -> void:
		var grad := Gradient.new()
		grad.colors = PackedColorArray([Color(UIRef.ACCENT, 0.085), Color(UIRef.ACCENT_ALT, 0.025), Color(UIRef.BG, 0.0)])
		grad.offsets = PackedFloat32Array([0.0, 0.42, 1.0])
		glow_tex = GradientTexture2D.new()
		glow_tex.gradient = grad
		glow_tex.fill = GradientTexture2D.FILL_RADIAL
		glow_tex.fill_from = Vector2(0.5, 0.08)
		glow_tex.fill_to = Vector2(0.5, 0.92)
		glow_tex.width = 512
		glow_tex.height = 512
		queue_redraw()
	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), UIRef.BG)
		if glow_tex != null:
			draw_texture_rect(glow_tex, Rect2(Vector2.ZERO, size), false)

static func build(app: Control) -> void:
	var backdrop := AmbientCanvas.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.backdrop = backdrop
	app.add_child(backdrop)

	# Full-bleed view stack fills 100% of the window edge-to-edge behind floating islands.
	app.view_stack = Control.new()
	app.view_stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.view_stack.clip_contents = true
	app.add_child(app.view_stack)

	app.graph = Graph.new()
	app._add_view(app.graph, false)
	app.history = History.new()
	app._add_view(app.history, true)
	app.refs = References.new()
	app._add_view(app.refs, true)
	app.files = Files.new()
	app._add_view(app.files, true)
	app.diff = Diff.new()
	app._add_view(app.diff, true)
	app.spatial = Spatial.new()
	app.spatial.persist_workspace = not app.nonpersistent
	app._add_view(app.spatial, false)
	app.code_world = preload("res://components/code_workspace.gd").new()
	app.code_world.app = app
	app._add_view(app.code_world, false)

	# Full-window welcome / empty repository surface.
	app.home_slot = VBoxContainer.new()
	app.home_slot.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.add_child(app.home_slot)
	app.empty_slot = VBoxContainer.new()
	app.empty_slot.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.add_child(app.empty_slot)
	app.welcome = welcome_surface(app)
	app.welcome.size_flags_vertical = Control.SIZE_EXPAND_FILL
	app.home_slot.add_child(app.welcome)

	# Layer 1: Floating Top Chrome (3 independent glass islands with click-through gaps).
	var top_bar := UI.row(10)
	top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top_bar.offset_left = 14
	top_bar.offset_top = 12
	top_bar.offset_right = -14
	top_bar.offset_bottom = 54
	app.add_child(top_bar)

	# Top-Left Island: Brand + Navigation Journal + Repo Switcher + Refresh.
	var left_controls := UI.row(5)
	app.brand_icon = _icon("brand", 20, UI.ACCENT)
	left_controls.add_child(app.brand_icon)
	var brand_label := UI.label("RepoVerse", 15)
	brand_label.add_theme_font_override("font", UI.font(false, true))
	app.brand_wordmark = brand_label
	left_controls.add_child(brand_label)
	left_controls.add_child(_divider())
	app.journal.app = app
	left_controls.add_child(app.journal)
	app.repo_menu = MenuButton.new()
	app.repo_menu.clip_text = true
	app.repo_menu.alignment = HORIZONTAL_ALIGNMENT_LEFT
	app.repo_menu.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	app.repo_menu.icon = UI.icon("chevron_down", 12)
	app.repo_menu.text = UI.t("Open repository")
	app.repo_menu.custom_minimum_size = Vector2(142, UI.BUTTON_HEIGHT)
	app.repo_menu.flat = false
	app.repo_menu.get_popup().id_pressed.connect(app._repo_menu_action)
	app.repo_menu.about_to_popup.connect(app._rebuild_repo_menu)
	left_controls.add_child(app.repo_menu)
	app.refresh_button = UI.icon_button("refresh", UI.t("Refresh"), app.refresh_repository)
	left_controls.add_child(app.refresh_button)
	var left_island := UI.island(left_controls, 12, 10, 5, 0.90)
	left_island.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_bar.add_child(left_island)

	top_bar.add_child(UI.spring())

	# Top-Center Island: Floating Segmented View Dock (app.left).
	app.left.build(app.VIEWS)
	app.left.view_requested.connect(app._show_view)
	app.left.references_requested.connect(app._refs_view)
	top_bar.add_child(app.left)

	top_bar.add_child(UI.spring())

	# Top-Right Island: Search + Inspector Drawer Toggle + Settings.
	var right_controls := UI.row(4)
	app.search_button = UI.button(UI.t("Search"), app._search)
	app.search_button.theme_type_variation = &"QuietButton"
	app.search_button.icon = UI.icon("search", 14)
	right_controls.add_child(app.search_button)
	app.inspector_toggle = UI.icon_button("inspector", UI.t("Toggle inspector"), func() -> void: app._settings_action(2))
	app.inspector_toggle.toggle_mode = true
	app.inspector_toggle.button_pressed = true
	right_controls.add_child(app.inspector_toggle)
	var settings := MenuButton.new()
	settings.icon = UI.icon("settings", 15)
	settings.tooltip_text = UI.t("Settings")
	settings.accessibility_name = UI.t("Settings")
	settings.custom_minimum_size = Vector2(UI.BUTTON_HEIGHT, UI.BUTTON_HEIGHT)
	var settings_menu := settings.get_popup()
	settings_menu.add_icon_item(UI.icon("settings"), UI.t("Workspace settings…"), 20)
	settings_menu.add_separator()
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
	right_controls.add_child(settings)
	var right_island := UI.island(right_controls, 12, 7, 5, 0.90)
	right_island.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_bar.add_child(right_island)

	# Layer 2: Compact Floating View Action Pill (top-left below Brand island, only on Topology & 3D).
	app.graph_tools = UI.row(4)
	app.graph_title_icon = _icon("graph", 14, UI.ACCENT)
	app.graph_tools.add_child(app.graph_title_icon)
	app.graph_info = UI.clip(UI.label(UI.t("Commit graph"), 12, UI.MUTED))
	app.graph_info.add_theme_font_override("font", UI.font(false, true))
	app.graph_info.tooltip_text = UI.t("Child → parent. Dashed edges indicate unavailable parents.")
	app.graph_tools.add_child(app.graph_info)
	app.more_button = UI.button(UI.t("Load more"), app._more)
	app.graph_tools.add_child(app.more_button)
	app.graph_tools.add_child(UI.icon_button("minus", UI.t("Zoom out"), func() -> void: app._toolbar_zoom(1.0 / 1.25)))
	app.graph_tools.add_child(UI.icon_button("plus", UI.t("Zoom in"), func() -> void: app._toolbar_zoom(1.25)))
	app.graph_tools.add_child(UI.icon_button("fit", UI.t("Fit view"), func() -> void: app.graph.fit()))
	app.locate_button = UI.icon_button("locate", UI.t("Locate"), app._locate_dialog)
	app.graph_tools.add_child(app.locate_button)
	app.focus_menu.app = app
	app.graph_tools.add_child(app.focus_menu)
	app.graph_bar = UI.island(app.graph_tools, 11, 9, 4, 0.88)
	app.graph_bar.set_anchors_preset(Control.PRESET_TOP_LEFT)
	app.graph_bar.offset_left = 14
	app.graph_bar.offset_top = 64
	app.add_child(app.graph_bar)

	# Floating Banner Toast (centered under top dock).
	app.banner = UI.wrap(UI.label("", 12, UI.ACCENT))
	app.banner.hide()
	app.banner.add_theme_stylebox_override("normal", UI.glass_box(0.94, 10, 14, 7))
	app.banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	app.banner.offset_top = 64
	app.banner.offset_left = -220
	app.banner.offset_right = 220
	app.banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	app.add_child(app.banner)

	# Layer 3: Floating Right Glass Inspector Drawer.
	app.inspector = Inspector.new()
	app.inspector.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	app.inspector.offset_left = -326
	app.inspector.offset_right = -14
	app.inspector.offset_top = 64
	app.inspector.offset_bottom = -14
	app.inspector.close_requested.connect(func() -> void: app._settings_action(2))
	app.inspector.visibility_changed.connect(func() -> void:
		if is_instance_valid(app.inspector_toggle):
			app.inspector_toggle.set_pressed_no_signal(app.inspector.visible)
		if app.inspector.is_visible_in_tree():
			UI.reveal(app.inspector)
		app._sync_floating_layout())
	app.add_child(app.inspector)

	# Layer 4: Floating Bottom-Left Status & Quick-Refs Pill.
	var status := UI.row(8)
	var live_dot := ColorRect.new()
	live_dot.color = UI.ACCENT
	live_dot.custom_minimum_size = Vector2(6, 6)
	live_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	app.live_dot = live_dot
	status.add_child(live_dot)
	app.footer_repo = UI.label(UI.t("No active repository"), 11, UI.MUTED)
	app.footer_repo.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status.add_child(app.footer_repo)
	var ref_strip := UI.row(2)
	ref_strip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status.add_child(ref_strip)
	app.left.attach_ref_strip(ref_strip)
	app.footer_task = UI.clip(UI.label(UI.t("Ready"), 11, UI.QUIET))
	app.footer_task.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status.add_child(app.footer_task)
	app.progress = ProgressBar.new()
	app.progress.show_percentage = false
	app.progress.custom_minimum_size = Vector2(76, 5)
	app.progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status.add_child(app.progress)
	app.stop_task = UI.button(UI.t("Cancel"), app._cancel_active)
	app.stop_task.custom_minimum_size.y = 22
	status.add_child(app.stop_task)
	status.add_child(UI.chip(UI.t("Read-only"), UI.GREEN))
	app.status_island = UI.island(status, 11, 10, 5, 0.88)
	app.status_island.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	app.status_island.offset_left = 14
	app.status_island.offset_bottom = -12
	app.status_island.grow_vertical = Control.GROW_DIRECTION_BEGIN
	app.add_child(app.status_island)

	# Keep responsive floating layout synced on resize.
	app.left.adjust_width(app.size.x)
	app.resized.connect(app._sync_floating_layout)

	app.picker = FileDialog.new()
	app.picker.title = UI.t("Open a local Git repository")
	app.picker.access = FileDialog.ACCESS_FILESYSTEM
	app.picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	app.picker.use_native_dialog = true
	app.picker.dir_selected.connect(app.open_repository)
	app.add_child(app.picker)

static func welcome_surface(app: Control) -> CenterContainer:
	var center := CenterContainer.new()
	var column := UI.column(10)
	column.custom_minimum_size.x = 380
	app.welcome_art = preload("res://components/welcome_art.gd").new()
	column.add_child(app.welcome_art)
	app.welcome_title = UI.wrap(UI.label(UI.t("Explore a repository"), 28))
	app.welcome_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(app.welcome_title)
	app.welcome_hint = UI.wrap(UI.label(UI.t("Browse the evolution of a local Git repository."), 14, UI.MUTED))
	app.welcome_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(app.welcome_hint)
	var actions := CenterContainer.new()
	app.open_button = UI.button(UI.t("Open folder"), app._choose_folder, true)
	app.open_button.icon = UI.icon("folder", 15)
	app.open_button.custom_minimum_size = Vector2(210, 38)
	actions.add_child(app.open_button)
	column.add_child(UI.margin(actions, 0, 12, 0, 4))
	app.feedback = UI.wrap(UI.label(UI.t("Choose a folder or drop it anywhere in this window."), 12, UI.QUIET))
	app.feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	app.feedback.max_lines_visible = 4
	app.feedback.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(app.feedback)
	var card := UI.island(UI.margin(column, 32, 26, 32, 26), 18, 0, 0, 0.84)
	center.add_child(card)
	return center

static func _divider() -> Control:
	var wrapper := UI.margin(VSeparator.new(), 4, 4, 4, 4)
	wrapper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return wrapper

static func _icon(key: String, extent: int, color: Color) -> TextureRect:
	var image := TextureRect.new()
	image.texture = UI.icon(key, extent)
	image.self_modulate = color
	image.custom_minimum_size = Vector2(extent, extent)
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return image
