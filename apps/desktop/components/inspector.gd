extends PanelContainer

const UI = preload("res://scripts/ui.gd")
signal locate_commit(id: String)
signal browse_files(id: String)
signal compare_requested(from: String, to: String)
signal changed_file_requested(from: String, to: String, index: int)
signal changes_requested(from: String, to: String)
signal trace_requested(id: String)

var content: VBoxContainer
var changes: ItemList
var stats: Label
var parents := PackedStringArray()
var entries: Array = []
var commit_id := ""
var compare_from := ""
var parent_choice: OptionButton

func _ready() -> void:
	custom_minimum_size.x = 272
	var body := UI.column(11)
	add_child(UI.margin(body, 15, 14, 15, 12))
	var heading := UI.row()
	var glyph := UI.label("⊙", UI.ICON_SIZE, UI.ACCENT)
	heading.add_child(glyph)
	heading.add_child(UI.label(UI.t("Inspector"), 17))
	body.add_child(heading)
	body.add_child(UI.line())
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(scroll)
	content = UI.column(9)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(content)
	reset()

func reset(message := "") -> void:
	commit_id = ""
	compare_from = ""
	parent_choice = null
	changes = null
	stats = null
	UI.clear(content)
	content.add_child(UI.wrap(UI.label(message if not message.is_empty() else UI.t("Select a commit to inspect it."), 14, UI.MUTED)))

func show_commit(data: Dictionary) -> void:
	UI.clear(content)
	commit_id = data.id
	parents = data.parents
	compare_from = parents[0] if not parents.is_empty() else ""
	var message: String = data.message
	message = message.strip_edges()
	if message.is_empty():
		message = UI.t("Commit")
	var subject := message.get_slice("\n", 0)
	content.add_child(UI.wrap(UI.label(subject.left(400), 19)))
	if message.length() > subject.length():
		var detail := TextEdit.new()
		detail.text = message.substr(subject.length()).strip_edges()
		detail.editable = false
		detail.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		detail.custom_minimum_size.y = 100
		content.add_child(detail)
	elif subject.length() > 400:
		content.add_child(UI.wrap(UI.label(subject.substr(400), 13, UI.MUTED)))
	var full := UI.field("")
	full.editable = false
	full.text = commit_id
	full.tooltip_text = commit_id
	full.add_theme_font_override("font", UI.font(true))
	full.add_theme_font_size_override("font_size", 12)
	content.add_child(full)
	var actions := UI.row()
	actions.add_child(UI.button(UI.t("Copy hash"), func() -> void: DisplayServer.clipboard_set(commit_id)))
	actions.add_child(UI.button(UI.t("Browse files"), func() -> void: browse_files.emit(commit_id)))
	content.add_child(actions)
	var refs: PackedStringArray = data.get("refs", PackedStringArray())
	if not refs.is_empty():
		content.add_child(UI.wrap(UI.label("   ".join(refs), 12, UI.ACCENT)))
	content.add_child(UI.line())
	_person(UI.t("Author"), data.author, data.author_date)
	_person(UI.t("Committer"), data.committer, data.committer_date)
	_links(UI.t("Parents"), parents)
	_links(UI.t("Children"), data.get("children", PackedStringArray()))
	content.add_child(UI.button(UI.t("Trace ancestry"), func() -> void: trace_requested.emit(commit_id)))
	content.add_child(UI.line())
	var comparison := UI.row()
	var choice := OptionButton.new()
	parent_choice = choice
	choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if parents.size() > 1:
		content.add_child(UI.wrap(UI.label(UI.t("Changes relative to the selected parent"), 11, UI.MUTED)))
		choice.tooltip_text = compare_from
	if parents.is_empty():
		choice.add_item(UI.t("Empty tree"))
	else:
		for i in parents.size():
			choice.add_item("%s %s  %s" % [UI.t("Parents"), i + 1, parents[i].left(8)])
	choice.item_selected.connect(_parent_chosen)
	comparison.add_child(choice)
	comparison.add_child(UI.button(UI.t("Open diff"), func() -> void: compare_requested.emit(compare_from, commit_id)))
	content.add_child(comparison)
	stats = UI.wrap(UI.label(UI.t("Loading…"), 12, UI.MUTED))
	content.add_child(stats)
	changes = UI.list_box()
	changes.custom_minimum_size.y = 126
	changes.item_activated.connect(func(index: int) -> void:
		if index >= 0 and index < entries.size():
			changed_file_requested.emit(compare_from, commit_id, index))
	content.add_child(changes)
	changes_requested.emit(compare_from, commit_id)

func _parent_chosen(index: int) -> void:
	compare_from = parents[index] if index < parents.size() else ""
	parent_choice.tooltip_text = compare_from
	changes.clear()
	stats.text = UI.t("Loading…")
	changes_requested.emit(compare_from, commit_id)

func choose_parent(id: String) -> void:
	var index := parents.find(id)
	if is_instance_valid(parent_choice) and index >= 0 and id != compare_from:
		parent_choice.select(index)
		_parent_chosen(index)

func _person(label_text: String, value: String, date: Dictionary) -> void:
	content.add_child(UI.label(label_text, 11, UI.QUIET))
	content.add_child(UI.wrap(UI.label(value, 13)))
	content.add_child(UI.label(UI.date(date.time, date.offset), 12, UI.MUTED))

func _links(text: String, ids: PackedStringArray) -> void:
	var head := UI.label("%s   %s" % [text, ids.size()], 12, UI.QUIET)
	content.add_child(head)
	if ids.is_empty():
		return
	var list := UI.list_box()
	list.custom_minimum_size.y = minf(104, 26.0 * ids.size() + 8.0)
	list.item_selected.connect(func(index: int) -> void: locate_commit.emit(ids[index]))
	for id in ids:
		list.add_item("↗  " + id.left(12))
		list.set_item_tooltip(list.item_count - 1, id)
	content.add_child(list)

func show_changes(data: Dictionary) -> void:
	if not is_instance_valid(changes):
		return
	changes.clear()
	stats.text = "%d   +%d   −%d" % [data.count, data.added, data.deleted] if data.count > 0 else UI.t("No changes")
	entries = data.changes
	for entry: Dictionary in entries:
		var path: String = entry.get("new", entry.get("old", ""))
		var pretty := "%s  %s" % [entry.status, path]
		if entry.status == "R":
			pretty = "%s  %s → %s" % [entry.status, entry.get("old", ""), path]
		changes.add_item(pretty)
		changes.set_item_custom_fg_color(changes.item_count - 1, UI.GREEN if entry.status == "A" else (UI.RED if entry.status == "D" else UI.TEXT))

func changes_error(text: String) -> void:
	if is_instance_valid(stats):
		stats.text = text
