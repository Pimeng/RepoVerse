extends Node

const UI = preload("res://scripts/ui.gd")
const SHORTCUTS := {"Open repository": KEY_MASK_CMD_OR_CTRL | KEY_O, "Search": KEY_MASK_CMD_OR_CTRL | KEY_F,
	"Refresh": KEY_MASK_CMD_OR_CTRL | KEY_R, "Back": KEY_MASK_ALT | KEY_LEFT, "Forward": KEY_MASK_ALT | KEY_RIGHT,
	"Toggle navigation": KEY_F6, "Toggle inspector": KEY_F7, "Play or pause": KEY_SPACE,
	"Topology": KEY_MASK_CMD_OR_CTRL | KEY_1, "History": KEY_MASK_CMD_OR_CTRL | KEY_2,
	"References": KEY_MASK_CMD_OR_CTRL | KEY_3, "Files": KEY_MASK_CMD_OR_CTRL | KEY_4,
	"Diff": KEY_MASK_CMD_OR_CTRL | KEY_5, "3D Explorer": KEY_MASK_CMD_OR_CTRL | KEY_6,
	"Code World": KEY_MASK_CMD_OR_CTRL | KEY_7}
var app
var bindings := SHORTCUTS.duplicate()
var rows := {}
var listening := ""
var notice: Label
var dialog: Window
var surface: PanelContainer
var search: LineEdit
var motion_toggle: CheckButton
var restore: Button
var empty: Label
var theme_picker: ColorPickerButton
var theme_hex: LineEdit
var theme_reset: Button
var theme_swatches: Dictionary = {}
var theme_preview: Array[ColorRect] = []
var groups := {}
var candidates: Array[Dictionary] = []
var closing := false
var previous_focus: Control
signal shortcuts_changed

func _normalized(code: int) -> int:
	if code & KEY_MASK_CMD_OR_CTRL:
		code &= ~KEY_MASK_CMD_OR_CTRL
		code |= KEY_MASK_META if OS.get_name() == "macOS" else KEY_MASK_CTRL
	return code

func load_config() -> void:
	var stored: Variant = app.config.read("shortcuts", {})
	if stored is Dictionary and not app.nonpersistent:
		var candidate := SHORTCUTS.duplicate()
		var occupied := {}
		for key: String in candidate:
			var code: Variant = stored.get(key, candidate[key])
			if not code is int or code <= 0 or occupied.has(_normalized(code)):
				return
			candidate[key] = code
			occupied[_normalized(code)] = true
		bindings = candidate

func handle(event: InputEventKey) -> bool:
	if not event.pressed or event.echo:
		return false
	var focused: Control = app.get_viewport().gui_get_focus_owner()
	if focused is LineEdit or focused is TextEdit:
		return false
	var key := event.get_keycode_with_modifiers()
	for action: String in bindings:
		if _normalized(bindings[action]) != key:
			continue
		if action not in ["Open repository", "Toggle navigation", "Toggle inspector"] and app.session.is_empty():
			return false
		match action:
			"Open repository": app._choose_folder()
			"Search": app._search()
			"Refresh": app.refresh_repository()
			"Back": app.journal.travel(-1)
			"Forward": app.journal.travel(1)
			"Toggle navigation": app.left.visible = not app.left.visible
			"Toggle inspector": app.inspector.visible = not app.inspector.visible
			"Play or pause":
				if app.view == app.CODE_VIEW:
					app.code_world.player.toggle()
					return true
				if app.view != app.SPATIAL_VIEW or app.spatial.world.camera.captured:
					return false
				app.spatial.player.toggle_play()
			_: app._show_view(app.VIEWS.find(action))
		return true
	if event.keycode == KEY_HOME and app.view == 0 and not app.session.is_empty():
		app.graph.reset_camera()
	elif event.keycode == KEY_HOME and app.view == app.SPATIAL_VIEW:
		app.spatial.world.reset_camera()
	elif event.keycode == KEY_ESCAPE:
		if app.view == app.SPATIAL_VIEW and app.spatial.world.release_flight():
			return true
		if app.view == app.SPATIAL_VIEW and app.spatial.cinematic:
			app.spatial.set_cinema(false)
		elif not app.jobs.is_empty():
			app._cancel_active()
		else:
			return false
	else:
		return false
	return true

func show_dialog() -> void:
	if is_instance_valid(dialog):
		if not closing:
			search.grab_focus()
		return
	closing = false
	listening = ""
	previous_focus = app.get_viewport().gui_get_focus_owner()
	dialog = Window.new()
	dialog.title = UI.t("Workspace settings")
	dialog.transient = true
	dialog.exclusive = true
	dialog.borderless = true
	dialog.unresizable = true
	dialog.theme = app.theme
	dialog.visible = false
	surface = PanelContainer.new()
	surface.theme_type_variation = &"CardPanel"
	dialog.add_child(surface)
	surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var body := UI.column(13)
	surface.add_child(UI.margin(body, 22, 18, 22, 16))
	body.add_child(UI.label(UI.t("Workspace settings"), 23))
	search = UI.search_field(UI.t("Find a setting or shortcut"))
	body.add_child(search)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	body.add_child(scroll)
	var list := UI.column(16)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	rows.clear()
	groups.clear()
	candidates.clear()
	theme_swatches.clear()
	theme_preview.clear()
	var theme_group := _group(list, "Theme & accent")
	_build_theme_controls(theme_group)
	var appearance := _group(list, "Appearance")
	motion_toggle = CheckButton.new()
	motion_toggle.text = UI.t("Reduced motion")
	motion_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	motion_toggle.tooltip_text = UI.t("Limit interface and camera transitions.")
	motion_toggle.set_pressed_no_signal(app.spatial.options.reduced_motion)
	motion_toggle.toggled.connect(func(active: bool) -> void:
		app.spatial.options.reduced_motion = active
		app.spatial._apply_appearance())
	_setting(appearance, motion_toggle, ["Reduced motion", "Animation strength"])
	var display := UI.button(UI.t("Display and camera settings…"), func() -> void: _close(app.spatial._appearance_dialog))
	display.icon = UI.icon("settings")
	display.theme_type_variation = &"QuietButton"
	display.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_setting(appearance, display, ["Display and camera settings…", "Camera sensitivity", "Camera inertia", "Zoom speed", "Flight speed", "Label density", "Animation strength", "Show control guide"])
	var repository := _group(list, "Repository")
	var cache := UI.button(UI.t("Repository index…"), func() -> void: _close(show_cache))
	cache.icon = UI.icon("folder")
	cache.theme_type_variation = &"QuietButton"
	cache.alignment = HORIZONTAL_ALIGNMENT_LEFT
	cache.disabled = app.session.is_empty()
	_setting(repository, cache, ["Repository index", "Clear this index", "Rebuild this index"])
	var shortcuts := _group(list, "Keyboard shortcuts")
	for action: String in bindings:
		var line := UI.row(6)
		var label := UI.label(UI.t(action), 13)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(label)
		var key := UI.button(shortcut(action), func() -> void:
			listening = action
			_set_notice(UI.t("Press a shortcut. Esc cancels.")))
		key.theme_type_variation = &"KeycapButton"
		key.accessibility_name = "%s · %s" % [label.text, key.text]
		line.add_child(key)
		_setting(shortcuts, line, [action], action)
		rows[action] = {"row": line, "key": key}
	empty = UI.wrap(UI.label(UI.t("No settings match your search."), 14, UI.MUTED))
	empty.hide()
	list.add_child(empty)
	notice = UI.wrap(UI.label("", 12, UI.ACCENT))
	notice.hide()
	body.add_child(notice)
	body.add_child(UI.line())
	var footer := UI.row()
	restore = UI.button(UI.t("Restore shortcuts"), _reset_shortcuts)
	restore.theme_type_variation = &"DangerButton"
	restore.disabled = bindings == SHORTCUTS
	footer.add_child(restore)
	footer.add_child(UI.spring())
	footer.add_child(UI.button(UI.t("Close"), _close, true))
	body.add_child(footer)
	search.text_changed.connect(_filter)
	dialog.window_input.connect(_dialog_input)
	dialog.close_requested.connect(_close)
	add_child(dialog)
	app.resized.connect(_resize_dialog)
	dialog.popup_centered(_dialog_size())
	search.grab_focus()
	UI.reveal(surface)

func _swatch_icon(color: Color) -> DPITexture:
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="14" height="14"><circle cx="7" cy="7" r="5.5" fill="#%s" stroke="#ffffff44" stroke-width="1"/></svg>' % color.to_html(false)
	return DPITexture.create_from_string(svg)

func _build_theme_controls(group: VBoxContainer) -> void:
	var preset_box := UI.column(6)
	preset_box.add_child(UI.label(UI.t("Theme presets"), 12, UI.MUTED))
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 6)
	var terms: Array = ["Theme & accent", "Theme presets", "Accent color", "Orange", "Cyan"]
	for preset: Dictionary in UI.PRESETS:
		var color: Color = preset.color
		var btn := UI.button(UI.t(preset.name), func() -> void: _pick_theme(color))
		btn.icon = _swatch_icon(color)
		btn.toggle_mode = true
		btn.custom_minimum_size.y = 28
		flow.add_child(btn)
		theme_swatches[preset.id] = {"button": btn, "color": color}
		terms.append(preset.name)
	preset_box.add_child(flow)
	_setting(group, preset_box, terms)

	var custom_row := UI.row(8)
	var custom_label := UI.label(UI.t("Custom color"), 13)
	custom_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_row.add_child(custom_label)
	theme_picker = ColorPickerButton.new()
	theme_picker.edit_alpha = false
	theme_picker.color = UI.SEED
	theme_picker.custom_minimum_size = Vector2(36, 28)
	theme_picker.tooltip_text = UI.t("Custom color")
	theme_picker.color_changed.connect(func(c: Color) -> void: _pick_theme(c, false))
	custom_row.add_child(theme_picker)
	theme_hex = UI.field("#FB923C")
	theme_hex.text = UI.seed_hex()
	theme_hex.max_length = 7
	theme_hex.custom_minimum_size = Vector2(96, 28)
	theme_hex.add_theme_font_override("font", UI.font(true))
	theme_hex.add_theme_font_size_override("font_size", 12)
	theme_hex.text_changed.connect(func(raw: String) -> void:
		var parsed: Variant = UI.parse_hex(raw)
		if parsed is Color:
			_pick_theme(parsed, true, false))
	custom_row.add_child(theme_hex)
	theme_reset = UI.button(UI.t("Reset theme"), func() -> void: _pick_theme(UI.DEFAULT_SEED))
	theme_reset.theme_type_variation = &"QuietButton"
	custom_row.add_child(theme_reset)
	_setting(group, custom_row, ["Custom color", "Accent color", "Hex", "Reset theme"])

	var preview_row := UI.row(6)
	var preview_label := UI.label(UI.t("Derived palette"), 11, UI.QUIET)
	preview_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_row.add_child(preview_label)
	for i in 6:
		var swatch := ColorRect.new()
		swatch.custom_minimum_size = Vector2(22, 14)
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var frame := PanelContainer.new()
		frame.add_theme_stylebox_override("panel", UI.box(Color.TRANSPARENT, UI.LINE_STRONG, 4, 1, 1))
		frame.add_child(swatch)
		preview_row.add_child(frame)
		theme_preview.append(swatch)
	_setting(group, preview_row, ["Derived palette", "Theme & accent"])
	_sync_theme_controls()

func _pick_theme(color: Color, sync_picker := true, sync_hex := true) -> void:
	app.apply_theme(color, true)
	_sync_theme_controls(sync_picker, sync_hex)

func _sync_theme_controls(sync_picker := true, sync_hex := true) -> void:
	var current_hex := UI.seed_hex()
	if sync_picker and is_instance_valid(theme_picker):
		theme_picker.color = UI.SEED
	if sync_hex and is_instance_valid(theme_hex) and theme_hex.text.to_upper() != current_hex:
		theme_hex.text = current_hex
	if is_instance_valid(theme_reset):
		theme_reset.disabled = current_hex == "#" + UI.DEFAULT_SEED.to_html(false).to_upper()
	for id: String in theme_swatches:
		var entry: Dictionary = theme_swatches[id]
		var btn: Button = entry.button
		var preset_hex := "#" + Color(entry.color).to_html(false).to_upper()
		btn.set_pressed_no_signal(preset_hex == current_hex)
	var tones: Array[Color] = [UI.BG, UI.SURFACE, UI.RAISED, UI.LINE_STRONG, UI.ACCENT, UI.ACCENT_ALT]
	for i in mini(theme_preview.size(), tones.size()):
		if is_instance_valid(theme_preview[i]):
			theme_preview[i].color = tones[i]

func _group(list: VBoxContainer, title: String) -> VBoxContainer:
	var section := UI.column(5)
	list.add_child(section)
	section.add_child(UI.label(UI.t(title), 13, UI.MUTED))
	var card := PanelContainer.new()
	card.theme_type_variation = &"CardPanel"
	section.add_child(card)
	var controls := UI.column(3)
	card.add_child(UI.margin(controls, 9, 5, 9, 5))
	groups[controls] = {"section": section, "title": title}
	return controls

func _setting(group: VBoxContainer, row: Control, terms: Array, action := "") -> void:
	group.add_child(row)
	candidates.append({"group": group, "row": row, "terms": terms, "action": action})

func _filter(raw: String) -> void:
	var term := raw.strip_edges()
	var visible_groups := {}
	for entry: Dictionary in candidates:
		var group_title: String = groups[entry.group].title
		var match_term := term.is_empty() or group_title.containsn(term) or UI.t(group_title).containsn(term)
		for word: String in entry.terms:
			match_term = match_term or word.containsn(term) or UI.t(word).containsn(term)
		if not entry.action.is_empty():
			match_term = match_term or shortcut(entry.action).containsn(term)
		entry.row.visible = match_term
		if match_term:
			visible_groups[entry.group] = true
	for group: VBoxContainer in groups:
		groups[group].section.visible = visible_groups.has(group)
	empty.visible = visible_groups.is_empty()

func _dialog_size() -> Vector2i:
	return Vector2i(minf(530, app.size.x - 32), minf(622, app.size.y - 40))

func _resize_dialog() -> void:
	if is_instance_valid(dialog) and dialog.visible:
		dialog.size = _dialog_size()
		dialog.move_to_center()

func _set_notice(message: String) -> void:
	notice.text = message
	notice.visible = not message.is_empty()

func _reset_shortcuts() -> void:
	bindings = SHORTCUTS.duplicate()
	listening = ""
	for action: String in rows:
		rows[action].key.text = shortcut(action)
		rows[action].key.accessibility_name = "%s · %s" % [UI.t(action), shortcut(action)]
	restore.disabled = true
	_save()
	_filter(search.text)
	_set_notice(UI.t("Default shortcuts restored."))

func _close(next := Callable()) -> void:
	if closing or not is_instance_valid(dialog):
		return
	closing = true
	listening = ""
	UI.fade_out(surface, func() -> void:
		app.resized.disconnect(_resize_dialog)
		dialog.hide()
		dialog.queue_free()
		dialog = null
		rows.clear()
		groups.clear()
		candidates.clear()
		theme_swatches.clear()
		theme_preview.clear()
		if next.is_valid():
			next.call_deferred()
		elif is_instance_valid(previous_focus) and previous_focus.is_visible_in_tree():
			previous_focus.grab_focus())

func _dialog_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if not listening.is_empty():
		_capture_key(event)
	elif event.keycode == KEY_ESCAPE:
		dialog.set_input_as_handled()
		_close()

func _capture_key(event: InputEvent) -> void:
	if listening.is_empty() or not event is InputEventKey or not event.pressed or event.echo:
		return
	dialog.set_input_as_handled()
	if event.keycode == KEY_ESCAPE:
		listening = ""
		_set_notice("")
		return
	if event.keycode in [KEY_META, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_NONE]:
		return
	var code: int = event.get_keycode_with_modifiers()
	for action: String in bindings:
		if action != listening and _normalized(bindings[action]) == code:
			_set_notice(UI.t("Already assigned to %s") % UI.t(action))
			return
	if event.keycode in [KEY_HOME, KEY_END, KEY_TAB, KEY_ENTER] or (event.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E] and code == event.keycode):
		_set_notice(UI.t("Reserved for navigation"))
		return
	bindings[listening] = code
	rows[listening].key.text = OS.get_keycode_string(code)
	rows[listening].key.accessibility_name = "%s · %s" % [UI.t(listening), rows[listening].key.text]
	restore.disabled = bindings == SHORTCUTS
	_filter(search.text)
	listening = ""
	_set_notice("")
	_save()

func _save() -> void:
	shortcuts_changed.emit()
	if not app.nonpersistent:
		app.config.put("shortcuts", bindings)
		app.config.save()

func shortcut(action: String) -> String:
	return OS.get_keycode_string(_normalized(bindings[action]))

func show_cache() -> void:
	var panel := AcceptDialog.new()
	panel.title = UI.t("Repository index")
	panel.ok_button_text = UI.t("Close")
	var body := UI.column(7)
	body.custom_minimum_size.x = 350
	panel.add_child(body)
	var stored: int = app.session.get("cache_bytes", 0)
	var status: String = app.session.get("cache_status", "")
	body.add_child(UI.wrap(UI.label("%s · %s" % [status, String.humanize_size(stored)], 13, UI.MUTED)))
	for spec: Array in [["Rebuild this index", "rebuild"], ["Clear this index", "clear"], ["Clear all indexes", "all"]]:
		var action := UI.button(UI.t(spec[0]), func() -> void:
			panel.hide()
			panel.queue_free()
			app._manage_cache(spec[1]))
		if spec[1] in ["clear", "all"]:
			action.theme_type_variation = &"DangerButton"
		body.add_child(action)
	panel.confirmed.connect(panel.queue_free)
	panel.canceled.connect(panel.queue_free)
	add_child(panel)
	panel.popup_centered()
