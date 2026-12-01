extends SceneTree
## Drives the production shell in a graphical window. See docs/phase-5.1-ui-audit.md.

const Main = preload("res://scripts/main.gd")
const Scene = preload("res://scenes/main.tscn")
var app: Main
var capture_dir := ""
var failures := PackedStringArray()
var stage := "startup"

func _initialize() -> void:
	_run.call_deferred()

func _option(key: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(key)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else ""

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures.append("%s: %s" % [stage, message])
		push_error(failures[-1])

func _settle() -> void:
	await process_frame
	while not app.jobs.is_empty():
		await process_frame
	await create_timer(0.32).timeout
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw

func _shot(label_text: String) -> void:
	stage = label_text
	await _settle()
	if not capture_dir.is_empty():
		var result := root.get_texture().get_image().save_png(capture_dir.path_join(label_text + ".png"))
		_check(result == OK, "could not save rendered window")

func _click(control: Control) -> void:
	var viewport := control.get_viewport()
	var point := control.get_global_rect().get_center()
	_check(control.is_visible_in_tree() and viewport.get_visible_rect().has_point(point), "control is outside the window: " + control.get_class())
	var motion := InputEventMouseMotion.new()
	motion.position = point
	viewport.push_input(motion, true)
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		viewport.push_input(event, true)
		await process_frame

func _key(code: Key, ctrl := false) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.ctrl_pressed = ctrl
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func _type(field: LineEdit, value: String) -> void:
	field.grab_focus()
	for character in value:
		var input := InputEventKey.new()
		input.unicode = character.unicode_at(0)
		input.keycode = character.to_upper().unicode_at(0) as Key
		input.pressed = true
		field.get_viewport().push_input(input, true)
	await process_frame
	_check(field.text == value, "typed text did not reach focused input")

func _open_through_menu(repository: String) -> void:
	var menu := app.repo_menu.get_popup()
	# Only the isolated fixture path can appear in a saved capture.
	app.config.put("recent", PackedStringArray([repository]))
	await _click(app.repo_menu)
	_check(menu.visible, "repository menu did not open")
	await _shot("repository-menu")
	_check(menu.get_item_index(1) >= 0, "fixture missing from recent repositories")
	menu.hide()
	menu.id_pressed.emit(1)
	await _settle()
	_check(not app.session.is_empty() and app.repo_path == repository, "recent repository not activated")

func _run() -> void:
	var repository := _option("--repository")
	if DisplayServer.get_name() == "headless" or repository.is_empty() or "--no-restore" not in OS.get_cmdline_user_args():
		push_error("Supply a graphical renderer, --no-restore and --repository with the Code World fixture.")
		quit(1)
		return
	create_timer(90.0).timeout.connect(func() -> void: push_error("Visual shell timed out at " + stage); quit(1))
	capture_dir = _option("--capture")
	app = Scene.instantiate()
	root.add_child(app)
	app.config.data.clear()
	root.warp_mouse(Vector2(4, root.size.y - 4))
	await _shot("welcome")
	_check(app.open_button.is_visible_in_tree(), "open folder unavailable")
	_check(not app.left.is_visible_in_tree() and not app.code_world.search.visible, "welcome retained a sidebar or search dialog")
	await _open_through_menu(repository)
	if app.session.is_empty():
		quit(1)
		return
	await _shot("topology")
	_check(app.inspector.commit_id == app.session.head, "HEAD details not shown")
	var hover := InputEventMouseMotion.new()
	hover.position = app.refresh_button.get_global_rect().get_center()
	root.push_input(hover, true)
	await create_timer(0.85).timeout
	await _shot("tooltip")
	await _click(app.search_button)
	await _shot("history")
	_check(app.view == 1 and app.history.search.has_focus(), "header search did not focus history search")
	await _type(app.history.search, "phase51-no-such-title")
	await create_timer(0.45).timeout
	await _shot("search-empty")
	_check(app.history.entries.is_empty(), "no-match search retained earlier rows")
	var context := InputEventMouseButton.new()
	context.position = app.history.search.get_global_rect().get_center()
	context.global_position = context.position
	root.warp_mouse(context.position)
	await process_frame
	context.button_index = MOUSE_BUTTON_RIGHT
	context.pressed = true
	root.push_input(context, true)
	context.pressed = false
	root.push_input(context, true)
	await _shot("context-menu")
	_check(app.history.search.get_menu().visible, "search field context menu did not open")
	app.history.search.get_menu().hide()
	await _click(app.left.buttons[3])
	await _shot("files")
	await _click(app.left.buttons[4])
	app.diff.open(app.inspector.compare_from, app.inspector.commit_id)
	await _shot("diff")
	_check(app.diff.raw.contains("diff --git"), "no Git patch")
	await _click(app.left.buttons[5])
	await _shot("spatial")
	_check(app.spatial.world.render_stats().total == app.session.count, "3D snapshot count differs")
	await _click(app.left.buttons[6])
	await _shot("city")
	_check(app.code_world.data.get("commit") == app.session.head, "Code World lost selected revision")
	await _click(app.left.buttons[0])
	await _key(KEY_F7)
	_check(not app.inspector.visible, "inspector shortcut failed to collapse")
	await _key(KEY_F7)
	_check(app.inspector.visible, "inspector shortcut failed to restore")
	app.preferences.show_dialog()
	await _shot("settings")
	_check(app.preferences.dialog.visible, "settings not visible")
	app.preferences.motion_toggle.button_pressed = true
	_check(app.spatial.options.reduced_motion, "motion toggle did not update the workspace")
	app.preferences.motion_toggle.button_pressed = false
	await _type(app.preferences.search, "absent-setting-51")
	await _settle()
	_check(app.preferences.empty.visible, "no-match settings search is blank")
	app.preferences.dialog.close_requested.emit()
	await _settle()
	var original_size := root.size
	root.size = Vector2i(920, 600)
	await _settle()
	_check(app.left.buttons[0].text.is_empty(), "navigation did not compact")
	for page: int in [0, 1, 2, 3, 4, 5, 6]:
		await _click(app.left.buttons[page])
		await _settle()
		_check(app.view == page, "narrow window navigation failed")
		_check(app.sections[page].size.x > 260 and app.sections[page].size.y > 220, "central workspace too small")
	await _shot("narrow-city")
	app.preferences.show_dialog()
	await _shot("narrow-settings")
	app.preferences.dialog.close_requested.emit()
	await _settle()
	root.size = Vector2i(1800, 1080)
	app._set_scale(1.5)
	await _settle()
	_check(is_equal_approx(root.content_scale_factor, 1.5), "display cannot fit the requested 150% acceptance case")
	for page: int in [0, 1, 2, 3, 4, 6, 5]:
		await _click(app.left.buttons[page])
		await _settle()
		_check(app.view == page and app.sections[page].size.x > 260, "scaled navigation failed")
	await _shot("scale150-spatial")
	app.preferences.show_dialog()
	await _shot("scale150-settings")
	app.preferences.dialog.close_requested.emit()
	await _settle()
	app._set_scale(1.0)
	root.size = original_size
	var empty_repo := _option("--empty-repository")
	if not empty_repo.is_empty():
		root.files_dropped.emit(PackedStringArray([empty_repo]))
		_check(app.history.idle.is_stopped(), "repository switch restarted the previous search timer")
		_check(app.progress.visible and app.stop_task.visible, "loading status or cancel action missing")
		await _shot("empty-repository")
		_check(app.repo_path == empty_repo and app.session.get("count", -1) == 0 and app.welcome.visible, "empty repository state missing")
		app.open_repository(empty_repo.path_join("missing-repository"))
		await _shot("open-error")
		_check(app.session.is_empty() and not app.feedback.text.is_empty() and app.open_button.is_visible_in_tree(), "open error missing recovery action")
	app.close_repository()
	_check(app.history.idle.is_stopped(), "closing a repository queued a history search")
	await _shot("closed")
	_check(app.welcome.visible and app.session.is_empty(), "closing repository retained session")
	print("RepoVerse visual shell: ", "passed" if failures.is_empty() else str(failures))
	quit(0 if failures.is_empty() else 1)
