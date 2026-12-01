extends "res://scripts/visual_tokens.gd"

const Icons = preload("res://scripts/visual_icons.gd")

static func build() -> Theme:
	var theme := Theme.new()
	theme.default_font = font()
	theme.default_font_size = TYPE_BODY
	theme.set_color("font_color", "Label", TEXT)
	_buttons(theme)
	_fields(theme)
	_lists(theme)
	_containers(theme)
	_popups(theme)
	_range_controls(theme)
	_checks(theme)
	return theme

static func _focus() -> StyleBoxFlat:
	var ring := box(Color.TRANSPARENT, BLUE, RADIUS, 0, 0)
	ring.draw_center = false
	return ring

static func _buttons(theme: Theme) -> void:
	for type: String in ["Button", "OptionButton", "MenuButton", "CheckBox", "CheckButton"]:
		_button_styles(theme, type, RAISED, HOVER, SELECTED, TEXT, BLUE)
	for name_key: String in ["QuietButton", "NavButton", "PrimaryButton", "DangerButton", "KeycapButton"]:
		theme.set_type_variation(name_key, "Button")
	_button_styles(theme, "QuietButton", Color.TRANSPARENT, RAISED, SELECTED, MUTED, BLUE)
	_button_styles(theme, "NavButton", Color.TRANSPARENT, RAISED, ACCENT_SOFT, MUTED, ACCENT)
	_button_styles(theme, "PrimaryButton", ACCENT, ACCENT.lightened(0.10), ACCENT.darkened(0.16), BG, BG)
	_button_styles(theme, "DangerButton", Color.TRANSPARENT, Color("#402e35"), Color("#512f35"), RED, RED)
	_button_styles(theme, "KeycapButton", SURFACE, RAISED, ACCENT_SOFT, TEXT, ACCENT)
	theme.set_stylebox("normal", "KeycapButton", box(SURFACE, LINE_STRONG, 4, GAP_SM, 3))
	theme.set_font("font", "KeycapButton", font(true))
	theme.set_font_size("font_size", "KeycapButton", TYPE_META)
	var selected := box(ACCENT_SOFT, Color.TRANSPARENT, RADIUS, 10)
	selected.border_width_left = 2
	selected.border_color = ACCENT
	for state: String in ["pressed", "hover_pressed"]:
		theme.set_stylebox(state, "NavButton", selected)
	theme.set_icon("arrow", "OptionButton", Icons.glyph("chevron_down", 14))
	theme.set_constant("arrow_margin", "OptionButton", GAP_SM)
	theme.set_constant("modulate_arrow", "OptionButton", 1)

static func _button_styles(theme: Theme, type: String, normal: Color, hover: Color, pressed: Color,
		text: Color, selected_text: Color) -> void:
	var hover_text := BG if type == "PrimaryButton" else (RED if type == "DangerButton" else TEXT)
	var states := {"normal": normal, "hover": hover, "pressed": pressed, "hover_pressed": pressed,
		"disabled": SURFACE if normal.a > 0 else Color.TRANSPARENT}
	for state: String in states:
		var style := box(states[state], Color.TRANSPARENT, RADIUS, GAP_SM, 5)
		theme.set_stylebox(state, type, style)
		if type == "OptionButton":
			theme.set_stylebox(state + "_mirrored", type, style)
	theme.set_stylebox("focus", type, _focus())
	theme.set_constant("h_separation", type, 7)
	var colors := {"normal": text, "focus": text, "hover": hover_text, "pressed": selected_text,
		"hover_pressed": selected_text, "disabled": DISABLED}
	for state: String in colors:
		var text_key := "font_color" if state == "normal" else "font_%s_color" % state
		theme.set_color(text_key, type, colors[state])
		theme.set_color("icon_%s_color" % state, type, colors[state])

static func _fields(theme: Theme) -> void:
	for type: String in ["LineEdit", "TextEdit", "CodeEdit"]:
		theme.set_stylebox("normal", type, box(BG, LINE_STRONG, RADIUS, 10, 6))
		theme.set_stylebox("read_only", type, box(BG, LINE, RADIUS, 10, 6))
		theme.set_stylebox("focus", type, _focus())
		theme.set_color("font_color", type, TEXT)
		theme.set_color("caret_color", type, ACCENT)
		theme.set_color("selection_color", type, Color("#43566b"))
		theme.set_color("font_selected_color", type, TEXT)
	theme.set_color("font_uneditable_color", "LineEdit", MUTED)
	theme.set_color("font_placeholder_color", "LineEdit", QUIET)
	theme.set_icon("clear", "LineEdit", Icons.glyph("close", 14))
	for type: String in ["CodeEdit", "TextEdit"]:
		theme.set_color("font_readonly_color", type, TEXT)
	theme.set_color("line_number_color", "CodeEdit", QUIET)
	theme.set_color("current_line_color", "CodeEdit", RAISED)
	theme.set_font("font", "CodeEdit", font(true))

static func _lists(theme: Theme) -> void:
	for type: String in ["Tree", "ItemList"]:
		theme.set_stylebox("panel", type, box(BG, LINE, RADIUS, GAP_XS))
		theme.set_stylebox("focus", type, _focus())
		theme.set_stylebox("cursor", type, _focus())
		theme.set_stylebox("cursor_unfocused", type, StyleBoxEmpty.new())
		theme.set_color("font_color", type, MUTED)
		for key: String in ["selected", "hovered", "hovered_selected"]:
			theme.set_color("font_%s_color" % key, type, TEXT)
		for key: String in ["selected", "selected_focus", "hovered_selected", "hovered_selected_focus"]:
			theme.set_stylebox(key, type, box(SELECTED, Color.TRANSPARENT, 3, GAP_SM, 2))
		theme.set_stylebox("hovered", type, box(RAISED, Color.TRANSPARENT, 3, GAP_SM, 2))
		theme.set_color("guide_color", type, LINE)
	theme.set_constant("v_separation", "ItemList", 9)
	theme.set_constant("v_separation", "Tree", 7)
	theme.set_constant("icon_h_separation", "Tree", 6)
	theme.set_icon("arrow", "Tree", Icons.glyph("chevron_down", 12))
	theme.set_icon("arrow_collapsed", "Tree", Icons.glyph("forward", 12))
	theme.set_icon("arrow_collapsed_mirrored", "Tree", Icons.glyph("back", 12))

static func _containers(theme: Theme) -> void:
	theme.set_stylebox("panel", "PanelContainer", box(SURFACE, Color.TRANSPARENT, 0, 0, 0))
	theme.set_type_variation("CardPanel", "PanelContainer")
	theme.set_stylebox("panel", "CardPanel", box(RAISED, LINE, CARD_RADIUS, GAP_MD, GAP_MD))
	for type: String in ["HSeparator", "VSeparator", "HSplitContainer", "VSplitContainer"]:
		var line := StyleBoxLine.new()
		line.color = LINE
		line.vertical = type in ["VSeparator", "HSplitContainer"]
		line.thickness = OUTLINE
		if type.ends_with("Separator"):
			theme.set_stylebox("separator", type, line)
		else:
			theme.set_stylebox("split_bar_background", type, line)
			theme.set_constant("separation", type, 4)
			theme.set_constant("minimum_grab_thickness", type, 10)
			theme.set_constant("autohide", type, 1)
	for type: String in ["TabBar", "TabContainer"]:
		theme.set_stylebox("tab_selected", type, box(SELECTED))
		theme.set_stylebox("tab_unselected", type, box(SURFACE))
		theme.set_stylebox("tab_hovered", type, box(HOVER))
		theme.set_stylebox("tab_focus", type, _focus())
		theme.set_color("font_selected_color", type, TEXT)
		theme.set_color("font_unselected_color", type, MUTED)

static func _popups(theme: Theme) -> void:
	var floating := box(FLOAT, LINE_STRONG, RADIUS, GAP_SM, 5)
	theme.set_stylebox("panel", "PopupMenu", floating)
	theme.set_stylebox("hover", "PopupMenu", box(HOVER, Color.TRANSPARENT, 3))
	theme.set_color("font_color", "PopupMenu", TEXT)
	theme.set_color("font_hover_color", "PopupMenu", TEXT)
	theme.set_color("font_separator_color", "PopupMenu", QUIET)
	theme.set_color("font_accelerator_color", "PopupMenu", MUTED)
	theme.set_color("font_disabled_color", "PopupMenu", DISABLED)
	theme.set_constant("v_separation", "PopupMenu", 9)
	theme.set_constant("item_start_padding", "PopupMenu", GAP_XS)
	theme.set_constant("item_end_padding", "PopupMenu", GAP_XS)
	for key: String in ["separator", "labeled_separator_left", "labeled_separator_right"]:
		var rule := StyleBoxLine.new()
		rule.color = LINE_STRONG
		theme.set_stylebox(key, "PopupMenu", rule)
	theme.set_stylebox("panel", "TooltipPanel", box(FLOAT, LINE_STRONG, RADIUS, 10, 6))
	theme.set_color("font_color", "TooltipLabel", TEXT)
	theme.set_color("font_shadow_color", "TooltipLabel", Color.TRANSPARENT)
	theme.set_font_size("font_size", "TooltipLabel", TYPE_META)
	theme.set_stylebox("panel", "AcceptDialog", box(SURFACE, Color.TRANSPARENT, 0, GAP_LG, GAP_MD))
	theme.set_constant("buttons_separation", "AcceptDialog", GAP_SM)
	var frame := box(FLOAT, LINE_STRONG, CARD_RADIUS, GAP_SM)
	frame.expand_margin_top = 32
	frame.content_margin_top = 32
	frame.shadow_color = SHADOW
	frame.shadow_size = 9
	frame.shadow_offset = Vector2(0, 3)
	for key: String in ["embedded_border", "embedded_unfocused_border"]:
		theme.set_stylebox(key, "Window", frame)
	theme.set_font("title_font", "Window", font(false, true))
	theme.set_color("title_color", "Window", TEXT)
	theme.set_font_size("title_font_size", "Window", TYPE_BODY)
	theme.set_constant("title_height", "Window", 32)
	theme.set_icon("close", "Window", Icons.glyph("close", 14))
	theme.set_icon("close_pressed", "Window", Icons.glyph("close", 14))

static func _range_controls(theme: Theme) -> void:
	for type: String in ["VScrollBar", "HScrollBar"]:
		var width := 4 if type == "VScrollBar" else 0
		var height := 4 if type == "HScrollBar" else 0
		var track := box(BG, Color.TRANSPARENT, 4, width, height)
		theme.set_stylebox("scroll", type, track)
		theme.set_stylebox("scroll_focus", type, track)
		for state: String in ["grabber", "grabber_highlight", "grabber_pressed"]:
			var color: Color = {"grabber": LINE_STRONG, "grabber_highlight": QUIET, "grabber_pressed": MUTED}[state]
			theme.set_stylebox(state, type, box(color, Color.TRANSPARENT, 4, width, height))
	for type: String in ["VSlider", "HSlider"]:
		theme.set_stylebox("slider", type, box(LINE_STRONG, Color.TRANSPARENT, 2, 2, 2))
		for key: String in ["grabber_area", "grabber_area_highlight"]:
			theme.set_stylebox(key, type, box(ACCENT, Color.TRANSPARENT, 2, 2, 2))
		for key: String in ["grabber", "grabber_highlight", "grabber_disabled"]:
			var color: Color = {"grabber": ACCENT, "grabber_highlight": TEXT, "grabber_disabled": DISABLED}[key]
			var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="14" height="14"><circle cx="7" cy="7" r="5" fill="#%s"/></svg>' % color.to_html(false)
			theme.set_icon(key, type, DPITexture.create_from_string(svg))
	theme.set_stylebox("background", "ProgressBar", box(LINE, Color.TRANSPARENT, 3, 0, 0))
	theme.set_stylebox("fill", "ProgressBar", box(ACCENT, Color.TRANSPARENT, 3, 0, 0))

static func _checks(theme: Theme) -> void:
	for checked: bool in [false, true]:
		var state := "checked" if checked else "unchecked"
		for disabled: bool in [false, true]:
			var suffix := "_disabled" if disabled else ""
			var ink := DISABLED if disabled else (ACCENT if checked else QUIET)
			var mark := '<rect x="2" y="2" width="14" height="14" rx="3" fill="none" stroke="#%s" stroke-width="1.5"/>' % ink.to_html(false)
			var radio := '<circle cx="9" cy="9" r="7" fill="none" stroke="#%s" stroke-width="1.5"/>' % ink.to_html(false)
			if checked:
				mark += '<path d="m5 9 3 3 5-6" fill="none" stroke="#%s" stroke-width="1.8"/>' % ink.to_html(false)
				radio += '<circle cx="9" cy="9" r="3" fill="#%s"/>' % ink.to_html(false)
			var box_icon := _svg(18, 18, mark)
			var radio_icon := _svg(18, 18, radio)
			for type: String in ["CheckBox", "PopupMenu", "Tree"]:
				theme.set_icon(state + suffix, type, box_icon)
				if type != "Tree":
					theme.set_icon("radio_" + state + suffix, type, radio_icon)
			var track := ink if checked else LINE_STRONG
			var thumb := BG if checked else MUTED
			for mirrored: bool in [false, true]:
				var toggle := '<rect x="1" y="1" width="28" height="16" rx="8" fill="#%s"/><circle cx="%d" cy="9" r="5" fill="#%s"/>' % [
					track.to_html(false), 21 if checked != mirrored else 9, thumb.to_html(false)]
				theme.set_icon(state + suffix + ("_mirrored" if mirrored else ""), "CheckButton", _svg(30, 18, toggle))
	for type: String in ["CheckBox", "CheckButton"]:
		for key: String in ["normal", "pressed", "disabled"]:
			theme.set_stylebox(key, type, box(Color.TRANSPARENT))
		theme.set_stylebox("hover_pressed", type, box(RAISED))

static func _svg(width: int, height: int, content: String) -> DPITexture:
	return DPITexture.create_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d">%s</svg>' % [width, height, content])
