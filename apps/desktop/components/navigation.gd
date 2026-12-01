extends PanelContainer

const UI = preload("res://scripts/ui.gd")
const ICONS := ["graph", "history", "refs", "files", "diff", "space", "city"]

signal view_requested(index: int)
signal references_requested(kind: String)

var buttons: Array[Button] = []
var headings: Array[Control] = []
var names: Array
var references := UI.column(2)
var stats_panel: PanelContainer

func build(view_names: Array) -> void:
	names = view_names
	var nav := UI.column(4)
	buttons.resize(names.size())
	_group(nav, "Explore", [0, 5, 6])
	_group(nav, "Repository", [1, 2, 3, 4])
	_heading(nav, "References")
	stats_panel = PanelContainer.new()
	stats_panel.theme_type_variation = &"CardPanel"
	stats_panel.add_child(UI.margin(references, 4, 4, 4, 4))
	nav.add_child(stats_panel)
	var scroller := ScrollContainer.new()
	scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var inset := UI.margin(nav, 8, 5, 8, 12)
	inset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.add_child(inset)
	add_child(scroller)
	set_references([])

func _heading(nav: VBoxContainer, title: String) -> void:
	var label := UI.margin(UI.label(UI.t(title), 12, UI.MUTED), 8, 13, 0, 3)
	nav.add_child(label)
	headings.append(label)

func _group(nav: VBoxContainer, title: String, indices: Array) -> void:
	_heading(nav, title)
	for index: int in indices:
		var entry := UI.button("", view_requested.emit.bind(index))
		entry.theme_type_variation = &"NavButton"
		entry.icon = UI.icon(ICONS[index])
		entry.tooltip_text = UI.t(names[index])
		entry.accessibility_name = entry.tooltip_text
		entry.toggle_mode = true
		entry.custom_minimum_size.y = 36
		buttons[index] = entry
		nav.add_child(entry)

func adjust_width(logical_width: float) -> void:
	var compact := logical_width < 1180.0
	var width := 58.0 if compact else 188.0
	if is_equal_approx(custom_minimum_size.x, width):
		return
	custom_minimum_size.x = width
	for item in headings:
		item.visible = not compact
	stats_panel.visible = not compact
	for i in buttons.size():
		var button := buttons[i]
		button.text = "" if compact else UI.t(names[i])
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT

func set_references(entries: Array) -> void:
	UI.clear(references)
	var counts := {"local": 0, "remote": 0, "tag": 0}
	for entry: Dictionary in entries:
		if counts.has(entry.type):
			counts[entry.type] += 1
	for item in [["local", "Local branches", "branch"], ["remote", "Remote branches", "remote"], ["tag", "Tags", "tag"]]:
		var button := UI.button("", references_requested.emit.bind(item[0]))
		button.theme_type_variation = &"QuietButton"
		button.custom_minimum_size.y = 29
		button.disabled = entries.is_empty()
		button.tooltip_text = "%s · %d" % [UI.t(item[1]), counts[item[0]]]
		button.accessibility_name = button.tooltip_text
		var values := UI.row(6)
		values.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(values)
		values.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		values.offset_left = 4
		values.offset_right = -4
		var image := TextureRect.new()
		image.texture = UI.icon(item[2], 14)
		image.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		image.self_modulate = UI.QUIET
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		values.add_child(image)
		var label := UI.clip(UI.label(UI.t(item[1]), 12, UI.QUIET if button.disabled else UI.MUTED))
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		values.add_child(label)
		var count := UI.label(str(counts[item[0]]), 12, UI.MUTED)
		count.add_theme_font_override("font", UI.font(true))
		count.mouse_filter = Control.MOUSE_FILTER_IGNORE
		values.add_child(count)
		references.add_child(button)
