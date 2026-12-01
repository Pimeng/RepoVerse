extends VBoxContainer

const UI = preload("res://scripts/ui.gd")
signal locate(id: String)
signal highlight(id: String)
signal clear_highlight

var entries: Array = []
var tree: Tree
var filter: LineEdit
var jump: Button
var mark: Button
var kind := ""
var no_results: Label

func _ready() -> void:
	add_theme_constant_override("separation", 10)
	filter = UI.search_field(UI.t("Filter references"))
	filter.text_changed.connect(func(_text: String) -> void: refresh())
	add_child(filter)
	tree = Tree.new()
	tree.hide_root = true
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.columns = 2
	tree.hide_folding = false
	tree.set_column_clip_content(0, true)
	tree.set_column_clip_content(1, true)
	tree.set_column_expand_ratio(0, 3)
	tree.set_column_expand_ratio(1, 1)
	tree.item_selected.connect(_selected)
	tree.item_activated.connect(func() -> void: _action(locate))
	add_child(tree)
	no_results = UI.label(UI.t("No matching references"), 14, UI.MUTED)
	no_results.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	no_results.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	no_results.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tree.add_child(no_results)
	no_results.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var actions := HFlowContainer.new()
	jump = UI.button(UI.t("Locate"), func() -> void: _action(locate))
	mark = UI.button(UI.t("Reachable history"), func() -> void: _action(highlight))
	actions.add_child(jump)
	actions.add_child(mark)
	actions.add_child(UI.button(UI.t("Clear highlight"), func() -> void: clear_highlight.emit()))
	add_child(actions)
	refresh()

func set_entries(refs: Array) -> void:
	entries = refs
	refresh()

func show_kind(value: String) -> void:
	kind = value
	refresh()

func _selected() -> void:
	var item := tree.get_selected()
	var available := item != null and item.get_metadata(0) is String and not str(item.get_metadata(0)).is_empty()
	jump.disabled = not available
	mark.disabled = not available

func _action(action: Signal) -> void:
	var item := tree.get_selected()
	if item != null and item.get_metadata(0) is String and not str(item.get_metadata(0)).is_empty():
		action.emit(item.get_metadata(0))

func refresh() -> void:
	tree.clear()
	var root := tree.create_item()
	var groups := {}
	var titles := {"local": "Local branches", "remote": "Remote branches", "tag": "Tags", "other": "Other refs"}
	var text := filter.text.to_lower()
	for entry: Dictionary in entries:
		if not kind.is_empty() and entry.type != kind:
			continue
		if not text.is_empty() and not (entry.full.to_lower().contains(text) or entry.target.begins_with(text)):
			continue
		if not groups.has(entry.type):
			var group := tree.create_item(root)
			group.set_text(0, UI.t(titles.get(entry.type, "Other refs")))
			group.set_custom_color(0, UI.MUTED)
			group.set_selectable(0, false)
			group.set_selectable(1, false)
			groups[entry.type] = group
		var child := tree.create_item(groups[entry.type])
		child.set_text(0, entry.name)
		child.set_text(1, "HEAD   " + entry.target.left(8) if entry.head else entry.object.left(8))
		child.set_custom_color(1, UI.ACCENT if entry.head else UI.QUIET)
		child.set_tooltip_text(0, entry.full)
		child.set_tooltip_text(1, entry.target if entry.head else entry.object)
		child.set_selectable(1, false)
		child.set_metadata(0, entry.target)
	no_results.visible = groups.is_empty()
	_selected()
