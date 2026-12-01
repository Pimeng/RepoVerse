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
var dialog: AcceptDialog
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
		dialog.grab_focus()
		return
	dialog = AcceptDialog.new()
	dialog.title = UI.t("Workspace settings")
	dialog.ok_button_text = UI.t("Close")
	var body := UI.column(7)
	body.custom_minimum_size = Vector2(355, 340)
	dialog.add_child(body)
	var search := UI.field(UI.t("Find a setting or shortcut"))
	body.add_child(search)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(scroll)
	var list := UI.column(4)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	rows = {}
	for action: String in bindings:
		var line := UI.row()
		line.add_child(UI.label(UI.t(action), 13))
		line.add_child(UI.spring())
		var key := UI.button(OS.get_keycode_string(_normalized(bindings[action])), func() -> void:
			listening = action
			notice.text = UI.t("Press a shortcut. Esc cancels."))
		line.add_child(key)
		list.add_child(line)
		rows[action] = {"row": line, "key": key}
	var appearance := UI.button(UI.t("Display and camera settings…"), func() -> void:
		dialog.hide()
		dialog.queue_free()
		app.spatial._appearance_dialog())
	list.add_child(appearance)
	var cache := UI.button(UI.t("Repository index…"), func() -> void:
		dialog.hide()
		dialog.queue_free()
		show_cache())
	cache.disabled = app.session.is_empty()
	list.add_child(cache)
	search.text_changed.connect(func(term: String) -> void:
		for action: String in rows:
			rows[action].row.visible = UI.t(action).containsn(term) or action.containsn(term)
		appearance.visible = appearance.text.containsn(term)
		for setting: String in ["Camera sensitivity", "Camera inertia", "Zoom speed", "Flight speed", "Label density", "Animation strength", "Reduced motion", "Show control guide"]:
			appearance.visible = appearance.visible or UI.t(setting).containsn(term)
		cache.visible = cache.text.containsn(term) or UI.t("Clear this index").containsn(term) or UI.t("Rebuild this index").containsn(term))
	notice = UI.wrap(UI.label("", 12, UI.ACCENT))
	body.add_child(notice)
	body.add_child(UI.button(UI.t("Restore defaults"), func() -> void:
		bindings = SHORTCUTS.duplicate()
		listening = ""
		_save()
		for action: String in rows:
			rows[action].key.text = OS.get_keycode_string(_normalized(bindings[action]))
		notice.text = UI.t("Default shortcuts restored.")))
	dialog.window_input.connect(_capture_key)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	dialog.tree_exited.connect(func() -> void: listening = "")
	add_child(dialog)
	dialog.popup_centered()

func _capture_key(event: InputEvent) -> void:
	if listening.is_empty() or not event is InputEventKey or not event.pressed or event.echo:
		return
	dialog.set_input_as_handled()
	if event.keycode == KEY_ESCAPE:
		listening = ""
		notice.text = ""
		return
	if event.keycode in [KEY_META, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_NONE]:
		return
	var code: int = event.get_keycode_with_modifiers()
	for action: String in bindings:
		if action != listening and _normalized(bindings[action]) == code:
			notice.text = UI.t("Already assigned to %s") % UI.t(action)
			return
	if event.keycode in [KEY_HOME, KEY_END, KEY_TAB, KEY_ENTER] or (event.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E] and code == event.keycode):
		notice.text = UI.t("Reserved for navigation")
		return
	bindings[listening] = code
	rows[listening].key.text = OS.get_keycode_string(code)
	listening = ""
	notice.text = ""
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
		body.add_child(UI.button(UI.t(spec[0]), func() -> void:
			panel.hide()
			panel.queue_free()
			app._manage_cache(spec[1])))
	panel.confirmed.connect(panel.queue_free)
	panel.canceled.connect(panel.queue_free)
	add_child(panel)
	panel.popup_centered()
