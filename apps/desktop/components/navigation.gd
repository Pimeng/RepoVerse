extends PanelContainer

const UI = preload("res://scripts/ui.gd")
const GLYPHS := ["⌘", "≡", "⑂", "▤", "±", "◇", "▦"]

signal view_requested(index: int)
signal references_requested(kind: String)

var buttons: Array[Button] = []
var headings: Array[Control] = []
var names: Array
var references := UI.column(6)

func build(view_names: Array) -> void:
	names = view_names
	add_theme_stylebox_override("panel", UI.box(UI.SURFACE, UI.LINE, 0, 0))
	var nav := UI.column(8)
	headings.append(UI.label(UI.t("Workspace"), 12, UI.QUIET))
	nav.add_child(headings.back())
	buttons.resize(names.size())
	for index in [0, 5, 6, 1, 2, 3, 4]:
		var entry := UI.button("", view_requested.emit.bind(index))
		entry.add_theme_stylebox_override("normal", UI.box(Color.TRANSPARENT, Color.TRANSPARENT, 5, 10))
		entry.tooltip_text = UI.t(names[index])
		entry.toggle_mode = true
		entry.custom_minimum_size.y = 38
		buttons[index] = entry
		nav.add_child(entry)
	headings.append(UI.line())
	nav.add_child(headings.back())
	headings.append(UI.label(UI.t("Repository"), 12, UI.QUIET))
	nav.add_child(headings.back())
	nav.add_child(references)
	var scroller := ScrollContainer.new()
	scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var margin := UI.margin(nav, 10, 18, 10, 13)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.add_child(margin)
	add_child(scroller)
	set_references([])

func adjust_width(logical_width: float) -> void:
	var compact := logical_width < 1180.0
	var width := 62.0 if compact else 199.0
	if is_equal_approx(custom_minimum_size.x, width):
		return
	custom_minimum_size.x = width
	for item in headings:
		item.visible = not compact
	references.visible = not compact
	for i in buttons.size():
		var button := buttons[i]
		button.text = GLYPHS[i] if compact else GLYPHS[i] + "   " + UI.t(names[i])
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT

func set_references(entries: Array) -> void:
	UI.clear(references)
	var counts := {"local": 0, "remote": 0, "tag": 0}
	for entry: Dictionary in entries:
		if counts.has(entry.type):
			counts[entry.type] += 1
	for item in [["local", "Local branches", UI.ACCENT], ["remote", "Remote branches", UI.BLUE],
			["tag", "Tags", UI.GREEN]]:
		var button := UI.button("%s  ·  %d" % [UI.t(item[1]), counts[item[0]]], references_requested.emit.bind(item[0]))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_color_override("font_color", item[2])
		button.disabled = entries.is_empty()
		references.add_child(button)
