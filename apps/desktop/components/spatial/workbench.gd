extends HFlowContainer
## Desktop controls for a repository's main space and named investigation spaces.

const UI = preload("res://scripts/ui.gd")
const Tools = preload("res://components/spatial/workspace_input.gd")
const Inventory = preload("res://components/spatial/workspace_inventory.gd")
const TOOL_NAMES := ["Navigate", "Select", "Move", "Inspect"]

signal availability_requested(ids: PackedStringArray)
signal availability_canceled

var explorer: Variant
var model: Variant
var status: Label
var workspaces: MenuButton
var actions: MenuButton
var undo: Button
var redo: Button
var tool_choice: OptionButton
var constraint: OptionButton
var menu_slots := {}
var context: PopupMenu
var context_row := -1
var context_chunk := -1
var spread_points := {}
var spread_controls: HBoxContainer
var spread_slider: HSlider
var compare_from := ""
var inventory: Inventory
var inventory_dialog: ConfirmationDialog

func _ready() -> void:
	add_theme_constant_override("h_separation", 3)
	add_theme_constant_override("v_separation", 4)
	tool_choice = OptionButton.new()
	for name: String in TOOL_NAMES:
		tool_choice.add_item(UI.t(name))
	tool_choice.tooltip_text = UI.t("1–4: switch tools. Middle-drag pans in all tools.")
	tool_choice.item_selected.connect(set_tool)
	add_child(tool_choice)
	constraint = OptionButton.new()
	for name: String in ["Screen", "X", "Y", "Z", "XY", "XZ", "YZ"]:
		constraint.add_item(UI.t(name))
	constraint.tooltip_text = UI.t("Movement constraint. Hold Shift for fine movement.")
	constraint.item_selected.connect(func(index: int) -> void: explorer.world.edit_input.constraint = index)
	add_child(constraint)
	constraint.hide()
	status = UI.clip(UI.label("", 11, UI.MUTED))
	status.custom_minimum_size.x = 58
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(status)
	undo = UI.icon_button("undo", UI.t("Undo workspace edit (Ctrl+Z)"), func() -> void: model.undo())
	redo = UI.icon_button("redo", UI.t("Redo workspace edit (Ctrl+Shift+Z)"), func() -> void: model.redo())
	add_child(undo)
	add_child(redo)
	workspaces = MenuButton.new()
	workspaces.text = UI.t("Workbench")
	workspaces.about_to_popup.connect(_fill_workspaces)
	workspaces.get_popup().id_pressed.connect(_workspace_action)
	add_child(workspaces)
	actions = MenuButton.new()
	actions.text = UI.t("Arrange")
	actions.about_to_popup.connect(_fill_actions)
	actions.get_popup().id_pressed.connect(_action)
	add_child(actions)
	context = PopupMenu.new()
	add_child(context)
	context.id_pressed.connect(_context_action)
	_make_spread_controls()
	refresh()

func set_tool(tool: int) -> void:
	finish_spread(false)
	explorer.world.edit_input.cancel(explorer.world)
	explorer.world.release_flight()
	explorer.world.edit_input.tool = tool
	tool_choice.select(tool)
	constraint.visible = tool == Tools.MOVE
	explorer._update_guide()

func refresh() -> void:
	if not is_instance_valid(status):
		return
	var visibility: String = model.visibility_mode
	var text := UI.t("%d selected") % model.selection.size()
	if not model.active_name.is_empty():
		text = "%s  ·  %s  ·  %s" % [model.active_name, UI.t("%d objects") % model.members.size(), text]
	if visibility != "all":
		text += "  ·  " + UI.t({"only": "Isolated", "exclude": "Some objects hidden", "dim": "Others dimmed"}[visibility])
	for group: Dictionary in model.groups.values():
		if group.hidden:
			text += "  ·  " + UI.t("Hidden group")
			break
	status.text = text
	status.tooltip_text = text
	undo.disabled = not model.can_undo()
	redo.disabled = not model.can_redo()

func handle_key(event: InputEventKey) -> bool:
	if not event.pressed or event.echo:
		return false
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and focus.get_window() != get_window()):
		return false
	if event.ctrl_pressed or event.meta_pressed:
		match event.keycode:
			KEY_Z:
				if event.shift_pressed:
					model.redo()
				else:
					model.undo()
				return true
			KEY_Y:
				model.redo()
				return true
		return false
	if not event.alt_pressed and not explorer.world.camera.captured:
		if event.keycode == KEY_ESCAPE and spread_controls.visible:
			finish_spread(false)
			return true
		if event.keycode >= KEY_1 and event.keycode <= KEY_4:
			set_tool(event.keycode - KEY_1)
			return true
		if event.keycode == KEY_ESCAPE and not model.selection.is_empty():
			model.select([])
			return true
	return false

func _item(menu: PopupMenu, label: String, id: int, disabled := false) -> void:
	menu.add_item(UI.t(label), id)
	menu.set_item_disabled(menu.item_count - 1, disabled)

func _fill_actions() -> void:
	var menu := actions.get_popup()
	menu.clear()
	var empty: bool = model.selection.is_empty()
	_item(menu, "Spread or contract…", 0, model.selection.size() < 2)
	_item(menu, "Pin selected", 1, empty)
	_item(menu, "Unpin selected", 2, empty)
	_item(menu, "Isolate selected", 3, empty)
	_item(menu, "Dim other objects", 4, empty)
	_item(menu, "Hide selected", 5, empty)
	_item(menu, "Restore visibility", 6)
	_item(menu, "Invert isolation", 7, model.visibility_mode == "all")
	_item(menu, "Invert visible selection", 8)
	_item(menu, "Clear selection", 9, empty)
	menu.add_separator()
	_item(menu, "Select ancestors", 10, explorer.selected.is_empty())
	_item(menu, "Select descendants", 11, explorer.selected.is_empty())
	_item(menu, "Select reference history…", 12)
	_item(menu, "Select time range…", 13)
	_item(menu, "Group selected…", 14, empty)
	_item(menu, "Manage groups…", 15, model.groups.is_empty())
	_item(menu, "Restore selected positions", 16, empty)
	_item(menu, "Restore layout positions", 17)

func _action(id: int) -> void:
	var selected: Dictionary = model.selection
	match id:
		0: _spread()
		1, 2: model.set_pins(selected, id == 1)
		3: model.set_visibility("only", selected)
		4: model.set_visibility("dim", selected)
		5: model.set_visibility("exclude", selected)
		6: model.restore_visibility()
		7: model.invert_visibility()
		8: model.invert_selection(explorer.ids_for_rows(explorer.world.box_rows(Rect2(Vector2.ZERO, explorer.world.size), model.MAX_IDS)))
		9: model.select([])
		10, 11: _related(explorer.selected, "ancestors" if id == 10 else "descendants")
		12: _reference()
		13: _times()
		14: _new_group()
		15: _manage_groups()
		16:
			if not selected.is_empty():
				model.reset_offsets(selected)
		17: model.reset_offsets()

func _fill_workspaces() -> void:
	var menu := workspaces.get_popup()
	menu.clear()
	menu_slots.clear()
	var active: String = model.active_name
	var chosen: int = model.selection.size()
	_item(menu, "Repository space", 0, active.is_empty())
	for name: String in model.workspace_names():
		var id := 100 + menu_slots.size()
		menu_slots[id] = name
		menu.add_radio_check_item(name, id)
		menu.set_item_checked(menu.item_count - 1, active == name)
	menu.add_separator()
	_item(menu, "New workspace…", 1)
	_item(menu, "Extract selection to new workspace…", 2, chosen == 0)
	_item(menu, "Rename workspace…", 3, active.is_empty())
	_item(menu, "Close workspace view", 4, active.is_empty())
	_item(menu, "Locate source commit", 5, active.is_empty() or explorer.selected.is_empty())
	_item(menu, "Remove selection from workspace", 6, active.is_empty() or chosen == 0)
	_item(menu, "Add selection to workspace…", 7, chosen == 0)
	_item(menu, "Compare two selected commits", 8, chosen != 2)
	_item(menu, "Marker and notes…", 9, explorer.selected.is_empty())
	_item(menu, "Workspace objects and markers…", 10)
	_item(menu, "Save exploration", 11)
	_item(menu, "Restore saved exploration", 12)

func _workspace_action(id: int) -> void:
	if menu_slots.has(id):
		explorer.change_workspace(menu_slots[id])
		return
	match id:
		0: explorer.change_workspace("")
		1: extract([], false)
		2: extract(model.selection.keys(), false)
		3: _named("Rename workspace", model.active_name, func(name: String) -> void:
			_feedback(model.rename_workspace(name), "Workspace renamed", "Use a new, nonempty name."))
		4: explorer.change_workspace("", true)
		5: _locate_source(explorer.selected)
		6: model.remove_members(model.selection)
		7: extract(model.selection.keys(), true)
		8:
			var ids: Array = model.selection.keys()
			if ids.size() == 2:
				explorer.comparison.compare(ids[0], ids[1])
		9: _marker(explorer.selected)
		10: _inventory()
		11: explorer.save_workspace()
		12: explorer.restore_workspace()

func extract(ids: Array, allow_existing := true, changes := {}) -> void:
	var dialog := _dialog("Investigation workspace")
	var fields := UI.column()
	dialog.add_child(fields)
	var existing := OptionButton.new()
	existing.add_item(UI.t("Create new workspace"))
	if allow_existing:
		for name: String in model.workspace_names():
			existing.add_item(name)
	fields.add_child(existing)
	var name := _field("Workspace name", "")
	fields.add_child(name)
	existing.item_selected.connect(func(index: int) -> void: name.visible = index == 0)
	dialog.confirmed.connect(func() -> void:
		if existing.selected > 0:
			explorer.change_workspace(existing.get_item_text(existing.selected))
			model.add_members(ids)
			model.select(ids)
			explorer.fit_workspace()
			_add_changes(changes)
		else:
			explorer.remember_workspace()
			var success: bool = model.create_workspace(name.text, ids)
			_feedback(success, "Workspace opened", "Use a new name. At most six saved workspaces are available.")
			if success:
				explorer.workspace_switched()
				model.select(ids)
				_add_changes(changes))
	_show(dialog, name)

func _add_changes(changes: Dictionary) -> void:
	if not changes.is_empty():
		model.add_change_structure(changes.id, changes.base)

func popup(hit: Dictionary, point: Vector2) -> void:
	context_row = hit.get("row", -1)
	context_chunk = hit.get("chunk", -1)
	if context_row < 0 and context_chunk < 0:
		return
	context.clear()
	if context_chunk >= 0:
		_item(context, "Focus aggregate", 0)
	else:
		_item(context, "Inspect commit", 1)
		_item(context, "Focus", 2)
		_item(context, "Select ancestors", 3)
		_item(context, "Select descendants", 4)
		_item(context, "Unpin" if model.is_pinned(explorer.bridge.graph_id(context_row)) else "Pin", 5)
		_item(context, "Isolate", 6)
		_item(context, "Add to workspace…", 7)
		_item(context, "Set as comparison source" if compare_from.is_empty() else "Compare with saved source", 8)
		_item(context, "Marker and notes…", 9)
		_item(context, "Copy hash", 10)
		if not model.active_name.is_empty():
			_item(context, "Locate source commit", 11)
			_item(context, "Remove from workspace", 12)
	var screen: Vector2 = explorer.world.get_global_transform_with_canvas() * point
	context.position = Vector2i(screen)
	if not get_window().gui_embed_subwindows:
		context.position += get_window().position
	context.popup()

func _context_action(id: int) -> void:
	if id == 0:
		explorer.world._expand_chunk(context_chunk)
		return
	var commit: String = explorer.bridge.graph_id(context_row)
	if commit.is_empty():
		return
	match id:
		1: explorer.inspect_row(context_row)
		2: explorer.focus_commit(context_row)
		3, 4: _related(commit, "ancestors" if id == 3 else "descendants")
		5: model.set_pins([commit], not model.is_pinned(commit))
		6: model.set_visibility("only", [commit])
		7: extract([commit])
		8:
			if compare_from.is_empty():
				compare_from = commit
				explorer.message.text = UI.t("Choose a second commit to compare.")
			else:
				explorer.comparison.compare(compare_from, commit)
				compare_from = ""
				explorer.message.text = ""
		9: _marker(commit)
		10: DisplayServer.clipboard_set(commit)
		11: _locate_source(commit)
		12: model.remove_members([commit])

func _locate_source(id: String) -> void:
	explorer.change_workspace("")
	explorer.locate_requested.emit(id)

func _related(id: String, direction: String) -> void:
	if not id.is_empty():
		explorer.related_requested.emit(id, direction)

func _reference() -> void:
	var dialog := _dialog("Select reference history")
	var options := OptionButton.new()
	options.fit_to_longest_item = false
	for ref: Dictionary in explorer.session.get("refs", []):
		if not ref.target.is_empty():
			options.add_item(ref.name)
			options.set_item_metadata(options.item_count - 1, ref.target)
	dialog.add_child(options)
	dialog.confirmed.connect(func() -> void:
		if options.selected >= 0:
			_related(options.get_item_metadata(options.selected), "ancestors"))
	_show(dialog, options)

func _times() -> void:
	var dialog := _dialog("Select time range")
	var fields := UI.column()
	dialog.add_child(fields)
	var first := _field("From UTC (YYYY-MM-DD)", "")
	var last := _field("Through UTC (YYYY-MM-DD)", "")
	fields.add_child(first)
	fields.add_child(last)
	dialog.confirmed.connect(func() -> void: explorer.select_time_range(first.text, last.text))
	_show(dialog, first)

func _spread() -> void:
	explorer.world.edit_input.cancel(explorer.world)
	explorer.world.release_flight()
	spread_points = explorer.selected_positions()
	if spread_points.size() < 2:
		explorer.message.text = UI.t("Select two or more visible commits to spread.")
		return
	spread_slider.set_value_no_signal(0.0)
	spread_controls.show()
	spread_slider.grab_focus()

func _make_spread_controls() -> void:
	spread_controls = UI.row(4)
	add_child(spread_controls)
	move_child(spread_controls, status.get_index())
	spread_slider = HSlider.new()
	spread_slider.min_value = -0.9
	spread_slider.max_value = 4.0
	spread_slider.step = 0.025
	spread_slider.custom_minimum_size.x = 96
	spread_slider.tooltip_text = UI.t("Drag to preview. Pinned commits stay in place.")
	spread_controls.add_child(spread_slider)
	spread_controls.add_child(UI.button(UI.t("Apply"), finish_spread.bind(true)))
	var cancel := UI.button("×", finish_spread.bind(false))
	cancel.tooltip_text = UI.t("Cancel")
	spread_controls.add_child(cancel)
	spread_slider.value_changed.connect(func(value: float) -> void:
		explorer.preview_spread(model.spread_offsets(spread_points.keys(), spread_points, value)))
	spread_controls.hide()

func finish_spread(commit: bool) -> void:
	if not is_instance_valid(spread_controls) or not spread_controls.visible:
		return
	spread_controls.hide()
	explorer.preview_spread({})
	if commit:
		model.set_offsets(model.spread_offsets(spread_points.keys(), spread_points, spread_slider.value))
	spread_points.clear()

func _new_group() -> void:
	var dialog := _dialog("Create workspace group")
	var fields := UI.column()
	dialog.add_child(fields)
	var name := _field("Group name", "")
	var color := ColorPickerButton.new()
	color.color = UI.BLUE
	color.edit_alpha = false
	color.custom_minimum_size.y = 28
	color.tooltip_text = UI.t("Color")
	fields.add_child(name)
	fields.add_child(color)
	dialog.confirmed.connect(func() -> void:
		_feedback(model.create_group(name.text, color.color, model.selection), "Group created", "Enter a unique group name within the workspace limits."))
	_show(dialog, name)

func _manage_groups() -> void:
	var dialog := _dialog("Workspace groups")
	var fields := UI.column()
	dialog.add_child(fields)
	var options := OptionButton.new()
	for group: String in model.groups:
		options.add_item(group)
	fields.add_child(options)
	var controls := UI.row()
	fields.add_child(controls)
	for action: String in ["Select group", "Spread or contract…", "Toggle group visibility", "Dissolve group"]:
		controls.add_child(UI.button(UI.t(action), func() -> void:
			var name := options.get_item_text(options.selected)
			dialog.hide()
			dialog.queue_free()
			_group_action(action, name)))
	_show(dialog, options)

func _group_action(action: String, name: String) -> void:
	match action:
		"Select group": model.select(model.groups[name].ids)
		"Spread or contract…":
			model.select(model.groups[name].ids)
			_spread.call_deferred()
		"Toggle group visibility": model.set_group_hidden(name, not model.groups[name].hidden)
		"Dissolve group": model.remove_group(name)

func _marker(id: String) -> void:
	var existing: Dictionary = model.markers.get(id, {})
	var dialog := _dialog("Marker and notes")
	var fields := UI.column()
	dialog.add_child(fields)
	fields.add_child(UI.label(id, 12, UI.MUTED))
	var title := _field("Marker title", existing.get("title", ""))
	fields.add_child(title)
	var notes := TextEdit.new()
	notes.placeholder_text = UI.t("Research notes")
	notes.text = existing.get("notes", "")
	notes.custom_minimum_size.y = 115
	fields.add_child(notes)
	dialog.confirmed.connect(func() -> void: model.set_marker(id, title.text, notes.text))
	_show(dialog, title)

func _inventory() -> void:
	close_inventory()
	var dialog := _dialog("Workspace objects and markers")
	dialog.min_size = Vector2i(580, 370)
	inventory_dialog = dialog
	inventory = Inventory.new()
	dialog.add_child(inventory)
	dialog.tree_exiting.connect(func() -> void:
		if inventory_dialog == dialog:
			inventory = null
			inventory_dialog = null
			availability_canceled.emit())
	inventory.availability_requested.connect(availability_requested.emit)
	inventory.availability_canceled.connect(availability_canceled.emit)
	var entries := []
	for id: String in model.markers:
		var entry: Dictionary = model.markers[id]
		entries.append({"id": id, "label": "◆  %s  ·  %s" % [entry.title, id.left(12)],
			"details": "%s\n%s" % [id, entry.notes]})
	for change: Dictionary in model.changes.values():
		var entry := change.duplicate()
		var display_path: String = explorer.bridge.workspace_path_label(change.path)
		entry.id = change.commit
		entry.label = "▤  %s  ·  %s" % [change.commit.left(12), display_path if change.kind == "file" else UI.t("Changes")]
		entries.append(entry)
	for id: String in model.tracked_ids():
		if not model.markers.has(id):
			entries.append(id)
	inventory.activated.connect(func(data: Dictionary) -> void:
		close_inventory()
		if data.get("kind", "") == "file":
			explorer.open_change_structure(data.commit, data.base, data.path)
		elif data.get("kind", "") == "structure":
			explorer.open_change_structure(data.commit, data.base)
		else:
			explorer.locate_requested.emit(data.id))
	inventory.configure(entries, func(id: String) -> bool: return explorer.bridge.locate(id).y >= 0)
	_show(dialog, inventory.list)

func install_availability(data: Dictionary) -> void:
	if is_instance_valid(inventory):
		inventory.install(data)

func availability_problem(message: String) -> void:
	if is_instance_valid(inventory):
		inventory.show_problem(message)

func close_inventory() -> void:
	if is_instance_valid(inventory_dialog):
		var dialog := inventory_dialog
		inventory = null
		inventory_dialog = null
		dialog.hide()
		dialog.queue_free()
		availability_canceled.emit()

func _named(heading: String, value: String, action: Callable) -> void:
	var dialog := _dialog(heading)
	var name := _field("Name", value)
	dialog.add_child(name)
	dialog.confirmed.connect(func() -> void: action.call(name.text))
	_show(dialog, name)

func _dialog(heading: String) -> ConfirmationDialog:
	explorer.world.release_flight()
	var dialog := ConfirmationDialog.new()
	dialog.title = UI.t(heading)
	dialog.min_size = Vector2i(365, 135)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	return dialog

func _show(dialog: Window, focus: Control) -> void:
	dialog.popup_centered(dialog.min_size)
	focus.grab_focus()

func _field(hint: String, value: String) -> LineEdit:
	var field := UI.field(UI.t(hint))
	field.text = value
	field.max_length = 64
	return field

func _feedback(success: bool, yes: String, no: String) -> void:
	explorer.message.text = UI.t(yes if success else no)
