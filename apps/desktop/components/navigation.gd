extends PanelContainer
## Floating top-center segmented glass dock for switching workspace views.

const UI = preload("res://scripts/ui.gd")
const ICONS := ["graph", "history", "refs", "files", "diff", "space", "city"]

signal view_requested(index: int)
signal references_requested(kind: String)

var buttons: Array[Button] = []
var names: Array = []
var compact_mode := false
var ref_strip: HBoxContainer
var _last_refs: Array = []

func build(view_names: Array) -> void:
	names = view_names
	theme_type_variation = &"GlassPill"
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var bar := UI.row(3)
	buttons.resize(names.size())
	_add_segment(bar, [0, 5, 6])
	var sep := UI.margin(VSeparator.new(), 4, 4, 4, 4)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(sep)
	_add_segment(bar, [1, 2, 3, 4])
	add_child(bar)

func _add_segment(bar: HBoxContainer, indices: Array) -> void:
	for index: int in indices:
		var entry := UI.button("", view_requested.emit.bind(index))
		entry.theme_type_variation = &"NavButton"
		entry.icon = UI.icon(ICONS[index], 15)
		entry.tooltip_text = UI.t(names[index])
		entry.accessibility_name = entry.tooltip_text
		entry.toggle_mode = true
		entry.custom_minimum_size = Vector2(32, 30)
		buttons[index] = entry
		bar.add_child(entry)

func adjust_width(logical_width: float) -> void:
	var compact := logical_width < 1320.0
	compact_mode = compact
	for i in buttons.size():
		var button := buttons[i]
		button.text = "" if compact else UI.t(names[i])
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size = Vector2(32, 30) if compact else Vector2(0, 30)

func attach_ref_strip(strip: HBoxContainer) -> void:
	ref_strip = strip
	set_references(_last_refs)

func set_references(entries: Array) -> void:
	_last_refs = entries
	if not is_instance_valid(ref_strip):
		return
	UI.clear(ref_strip)
	var counts := {"local": 0, "remote": 0, "tag": 0}
	for entry: Dictionary in entries:
		if counts.has(entry.type):
			counts[entry.type] += 1
	for item in [["local", "Local branches", "branch", UI.GREEN], ["remote", "Remote branches", "remote", UI.ACCENT], ["tag", "Tags", "tag", UI.WARNING]]:
		var button := UI.button(str(counts[item[0]]), references_requested.emit.bind(item[0]))
		button.theme_type_variation = &"QuietButton"
		button.icon = UI.icon(item[2], 12)
		button.add_theme_font_override("font", UI.font(true))
		button.add_theme_font_size_override("font_size", 11)
		button.add_theme_color_override("icon_normal_color", UI.DISABLED if entries.is_empty() else item[3])
		button.add_theme_color_override("icon_hover_color", item[3])
		button.custom_minimum_size = Vector2(0, 22)
		button.disabled = entries.is_empty()
		button.tooltip_text = "%s · %d" % [UI.t(item[1]), counts[item[0]]]
		button.accessibility_name = button.tooltip_text
		ref_strip.add_child(button)
