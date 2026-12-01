extends RefCounted

# The palette separates scene, shell, working surfaces and transient windows.
const BG := Color("#10151d")
const SURFACE := Color("#171e28")
const RAISED := Color("#222c39")
const FLOAT := Color("#242e3b")
const HOVER := Color("#2d3948")
const LINE := Color("#2b3542")
const LINE_STRONG := Color("#445366")
const TEXT := Color("#eef2f6")
const MUTED := Color("#b2bdc9")
const QUIET := Color("#8f9dae")
const DISABLED := Color("#798596")
const ACCENT := Color("#ffad8f")
const ACCENT_SOFT := Color("#41322f")
const SELECTED := Color("#2c3c4c")
const GREEN := Color("#8cd5b2")
const WARNING := Color("#edc786")
const RED := Color("#ff9b9c")
const BLUE := Color("#99c7f4")
const LANES := [Color("#ff9b83"), Color("#82b5fb"), Color("#77d7ad"), Color("#bfa0fb"),
	Color("#edd17f"), Color("#78d0d8"), Color("#e295bd")]

const TYPE_META := 12
const TYPE_BODY := 14
const TYPE_HEADING := 18
const TYPE_TITLE := 24
const GAP_XS := 4
const GAP_SM := 8
const GAP_MD := 12
const GAP_LG := 16
const GAP_XL := 24
const RADIUS := 5
const CARD_RADIUS := 8
const OUTLINE := 1
const ICON_SIZE := 18
const BUTTON_HEIGHT := 32
const FIELD_HEIGHT := 34
const SHADOW := Color("#06090e68")
const PRESS_TIME := 0.075
const HOVER_TIME := 0.10
const TRANSITION := 0.14
const EASING := Tween.EASE_OUT
const CURVE := Tween.TRANS_QUAD

static var _fonts := {}

static func font(mono := false, semibold := false) -> Font:
	var key := int(mono) + 2 * int(semibold)
	if not _fonts.has(key):
		var face := SystemFont.new()
		face.font_names = PackedStringArray(["Cascadia Mono", "Menlo", "DejaVu Sans Mono"] if mono else
			["Segoe UI", "Inter", "Helvetica Neue", "Noto Sans", "Microsoft YaHei UI"])
		face.font_weight = 600 if semibold else 400
		_fonts[key] = face
	return _fonts[key]

static func box(fill: Color, border := Color.TRANSPARENT, radius := RADIUS, pad := GAP_SM, vertical := GAP_XS) -> StyleBoxFlat:
	var result := StyleBoxFlat.new()
	result.bg_color = fill
	result.border_color = border
	result.set_border_width_all(0 if border.a == 0.0 else OUTLINE)
	result.set_corner_radius_all(radius)
	result.content_margin_left = pad
	result.content_margin_right = pad
	result.content_margin_top = vertical
	result.content_margin_bottom = vertical
	return result
