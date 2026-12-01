extends PanelContainer

const UI = preload("res://scripts/ui.gd")
const City = preload("res://components/code_world/city.gd")
signal locate_commit(id: String)
signal code_requested(id: String)
signal browse_files(id: String)
signal compare_requested(from: String, to: String)
signal changed_file_requested(from: String, to: String, index: int)
signal changes_requested(from: String, to: String)
signal trace_requested(id: String)

var stack: VBoxContainer
var code_details: VBoxContainer
var content: VBoxContainer
var changes: ItemList
var stats: Label
var parents := PackedStringArray()
var entries: Array = []
var commit_id := ""
var compare_from := ""
var parent_choice: OptionButton
var base_id: Label
var quick_actions: VBoxContainer
var scroller: ScrollContainer

func _ready() -> void:
	custom_minimum_size.x = 284
	var body := UI.column(10)
	add_child(UI.margin(body, 14, 13, 14, 10))
	var heading := UI.row(8)
	var glyph := TextureRect.new()
	glyph.texture = UI.icon("inspector")
	glyph.self_modulate = UI.ACCENT
	glyph.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	heading.add_child(glyph)
	heading.add_child(UI.label(UI.t("Inspector"), 17))
	body.add_child(heading)
	body.add_child(UI.line())
	scroller = ScrollContainer.new()
	scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroller.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroller.follow_focus = true
	body.add_child(scroller)
	content = UI.column(7)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack = UI.column(0)
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.add_child(stack)
	stack.add_child(content)
	code_details = UI.column(6)
	code_details.hide()
	stack.add_child(code_details)
	quick_actions = UI.column(7)
	body.add_child(quick_actions)
	quick_actions.add_child(UI.line())
	var links := UI.row(5)
	quick_actions.add_child(links)
	for action: Array in [
		["Files", "folder", func() -> void: browse_files.emit(commit_id)],
		["Code World", "city", func() -> void: code_requested.emit(commit_id)]]:
		var button := UI.button(UI.t(action[0]), action[2])
		button.icon = UI.icon(action[1])
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		links.add_child(button)
	reset()

func reset(message := "") -> void:
	commit_id = ""
	compare_from = ""
	parent_choice = null
	base_id = null
	changes = null
	stats = null
	entries = []
	parents = PackedStringArray()
	quick_actions.hide()
	UI.clear(content)
	content.add_child(UI.wrap(UI.label(message if not message.is_empty() else UI.t("Select a commit to inspect it."), 14, UI.MUTED)))

func show_commit(data: Dictionary) -> void:
	UI.clear(content)
	scroller.scroll_vertical = 0
	commit_id = data.id
	parents = data.parents
	compare_from = parents[0] if not parents.is_empty() else ""
	quick_actions.visible = content.visible
	var message: String = data.message.strip_edges()
	if message.is_empty():
		message = UI.t("Commit")
	var subject := message.get_slice("\n", 0)
	content.add_child(UI.wrap(UI.label(subject.left(400), 20)))
	var body_text := message.substr(mini(400, subject.length())).strip_edges()
	if not body_text.is_empty():
		var detail := TextEdit.new()
		detail.text = body_text
		detail.editable = false
		detail.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		detail.custom_minimum_size.y = 84
		content.add_child(detail)
	var identity := UI.row(4)
	var full := UI.field("")
	full.editable = false
	full.text = commit_id
	full.tooltip_text = commit_id
	full.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	full.add_theme_font_override("font", UI.font(true))
	full.add_theme_font_size_override("font_size", 12)
	identity.add_child(full)
	identity.add_child(UI.icon_button("copy", UI.t("Copy hash"), func() -> void: DisplayServer.clipboard_set(commit_id)))
	content.add_child(identity)
	var refs: PackedStringArray = data.get("refs", PackedStringArray())
	if not refs.is_empty():
		var label := UI.wrap(UI.label("  ·  ".join(refs), 12, UI.ACCENT))
		label.tooltip_text = "\n".join(refs)
		content.add_child(label)
	_section("People")
	if data.author == data.committer and data.author_date == data.committer_date:
		_person(UI.t("Author and committer"), data.author, data.author_date)
	else:
		_person(UI.t("Author"), data.author, data.author_date)
		_person(UI.t("Committer"), data.committer, data.committer_date)
	_section("Relationships")
	_links(UI.t("Parents"), parents)
	_links(UI.t("Children"), data.get("children", PackedStringArray()))
	var trace := UI.button(UI.t("Trace ancestry"), func() -> void: trace_requested.emit(commit_id))
	trace.theme_type_variation = &"QuietButton"
	trace.icon = UI.icon("graph")
	trace.alignment = HORIZONTAL_ALIGNMENT_LEFT
	content.add_child(trace)
	_section("Changes")
	var comparison := UI.row(5)
	var choice := OptionButton.new()
	parent_choice = choice
	choice.fit_to_longest_item = false
	choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choice.tooltip_text = compare_from
	if parents.is_empty():
		choice.add_item(UI.t("Empty tree"))
	else:
		for i in parents.size():
			choice.add_item("%s %d · %s" % [UI.t("Parent"), i + 1, parents[i].left(8)])
	choice.item_selected.connect(_parent_chosen)
	comparison.add_child(choice)
	comparison.add_child(UI.button(UI.t("Open diff"), func() -> void: compare_requested.emit(compare_from, commit_id)))
	content.add_child(comparison)
	base_id = null
	if parents.size() > 1:
		base_id = UI.wrap(UI.label(compare_from, 12, UI.MUTED))
		base_id.add_theme_font_override("font", UI.font(true))
		base_id.tooltip_text = UI.t("Changes relative to the selected parent")
		content.add_child(base_id)
	stats = UI.wrap(UI.label(UI.t("Loading…"), 12, UI.MUTED))
	content.add_child(stats)
	changes = UI.list_box()
	changes.custom_minimum_size.y = 126
	changes.item_activated.connect(func(index: int) -> void:
		if index >= 0 and index < entries.size():
			changed_file_requested.emit(compare_from, commit_id, index))
	content.add_child(changes)
	changes_requested.emit(compare_from, commit_id)

func _section(title: String) -> void:
	content.add_child(UI.margin(UI.line(), 0, 4, 0, 1))
	content.add_child(UI.label(UI.t(title), 14))

func _parent_chosen(index: int) -> void:
	compare_from = parents[index] if index < parents.size() else ""
	parent_choice.tooltip_text = compare_from
	if is_instance_valid(base_id):
		base_id.text = compare_from
	changes.clear()
	stats.text = UI.t("Loading…")
	stats.add_theme_color_override("font_color", UI.MUTED)
	changes_requested.emit(compare_from, commit_id)

func choose_parent(id: String) -> void:
	var index := parents.find(id)
	if is_instance_valid(parent_choice) and index >= 0 and id != compare_from:
		parent_choice.select(index)
		_parent_chosen(index)

func _person(label_text: String, value: String, date: Dictionary) -> void:
	var group := UI.column(2)
	group.add_child(UI.label(label_text, 12, UI.QUIET))
	group.add_child(UI.wrap(UI.label(value, 14)))
	group.add_child(UI.label(UI.date(date.time, date.offset), 12, UI.MUTED))
	content.add_child(group)

func _links(text: String, ids: PackedStringArray) -> void:
	var row := UI.row(6)
	row.add_child(UI.label(text, 12, UI.MUTED))
	row.add_child(UI.spring())
	row.add_child(UI.label(str(ids.size()), 12, UI.MUTED))
	content.add_child(row)
	if ids.is_empty():
		return
	var list := UI.list_box()
	list.add_theme_font_override("font", UI.font(true))
	list.add_theme_font_size_override("font_size", 12)
	list.custom_minimum_size.y = minf(110, 26.0 * ids.size() + 10.0)
	list.item_selected.connect(func(index: int) -> void: locate_commit.emit(ids[index]))
	for id in ids:
		list.add_item(id.left(12), UI.icon("graph"))
		list.set_item_tooltip(list.item_count - 1, id)
	content.add_child(list)

func show_changes(data: Dictionary) -> void:
	if not is_instance_valid(changes):
		return
	changes.clear()
	stats.text = (UI.t("%d changed files") % data.count) + "   +%d  −%d" % [data.added, data.deleted] if data.count > 0 else UI.t("No changes")
	changes.visible = data.count > 0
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
		stats.add_theme_color_override("font_color", UI.RED)

func show_code(active: bool) -> void:
	content.visible = not active
	quick_actions.visible = not active and not commit_id.is_empty()
	code_details.visible = active
	if not active:
		UI.clear(code_details)

func code_selection(data: Dictionary, item: Dictionary) -> void:
	UI.clear(code_details)
	if data.is_empty():
		return
	var old: bool = item.get("old", false)
	var entry: Dictionary = item.get("entry", {})
	var id: String = data.get("from", "") if old else data.commit
	var name_text: String = item.get("label", UI.t("Historical snapshot"))
	code_details.add_child(UI.wrap(UI.label(name_text, 19)))
	if not item.is_empty():
		var kind: String = item.kind
		var bytes: int = entry.get("old_size" if old else "size", -1)
		_code_field(UI.t("Entry kind"), kind)
		_code_field(UI.t("Size"), String.humanize_size(bytes) if bytes >= 0 else UI.t("Unknown"))
		_code_field(UI.t("Path"), entry.get("old_path_label" if old else "path_label", entry.path_label))
		_code_field(UI.t("Object ID"), entry.get("old_id" if old else "id", ""))
	else:
		_code_field(UI.t("Current directory"), City.contents_label(data.file_count, data.directory_count))
		if data.get("comparison", false):
			_code_field(UI.t("Changed files in subtree"), str(data.changed_files))
	code_details.add_child(UI.line())
	_code_field(UI.t("Commit"), id)
	_code_field(UI.t("Root tree"), data.old_root if old else data.root)
	if data.get("comparison", false):
		_code_field(UI.t("Comparison base"), data.from)

func _code_field(label: String, value: String) -> void:
	code_details.add_child(UI.label(label, 12, UI.MUTED))
	var text := UI.wrap(UI.label(value, 14))
	if label in [UI.t("Commit"), UI.t("Object ID"), UI.t("Root tree"), UI.t("Comparison base"), UI.t("Path")]:
		text.add_theme_font_override("font", UI.font(true))
		text.add_theme_font_size_override("font_size", 12)
	text.tooltip_text = value
	code_details.add_child(text)
