extends RefCounted

# Dynamic theme tokens derived from a single user-selectable seed color.
# Default seed is luminous Ember Orange; surfaces pick up subtle chromatic harmony.
const DEFAULT_SEED := Color("#fb923c")
const PRESETS := [
	{"id": "orange", "name": "Ember Orange", "color": Color("#fb923c")},
	{"id": "cyan", "name": "Electric Cyan", "color": Color("#38bdf8")},
	{"id": "emerald", "name": "Emerald Pulse", "color": Color("#34d399")},
	{"id": "violet", "name": "Nebula Violet", "color": Color("#a78bfa")},
	{"id": "gold", "name": "Solar Gold", "color": Color("#fbbf24")},
	{"id": "rose", "name": "Crimson Rose", "color": Color("#fb7185")},
	{"id": "silver", "name": "Titanium Silver", "color": Color("#94a3b8")},
]

static var SEED := DEFAULT_SEED
static var BG := Color("#0d0a08")
static var SURFACE := Color("#16110e")
static var RAISED := Color("#211a16")
static var FLOAT := Color("#271f1a")
static var HOVER := Color("#332822")
static var LINE := Color("#2c231e")
static var LINE_STRONG := Color("#46372e")
static var TEXT := Color("#f5f2ef")
static var MUTED := Color("#b0a49a")
static var QUIET := Color("#7f746b")
static var DISABLED := Color("#574f49")
static var ACCENT := Color("#fb923c")
static var ACCENT_ALT := Color("#fbbf24")
static var ACCENT_SOFT := Color("#362012")
static var SELECTED := Color("#342115")
static var GREEN := Color("#34d399")
static var WARNING := Color("#fbbf24")
static var RED := Color("#fb7185")
static var BLUE := Color("#60a5fa")
static var LANES: Array[Color] = []

const TYPE_META := 12
const TYPE_BODY := 13
const TYPE_HEADING := 16
const TYPE_TITLE := 24
const GAP_XS := 4
const GAP_SM := 8
const GAP_MD := 12
const GAP_LG := 16
const GAP_XL := 24
const RADIUS := 8
const CARD_RADIUS := 14
const OUTLINE := 1
const ICON_SIZE := 15
const BUTTON_HEIGHT := 28
const FIELD_HEIGHT := 30
const SHADOW := Color("#02030699")
const PRESS_TIME := 0.075
const HOVER_TIME := 0.10
const TRANSITION := 0.14
const EASING := Tween.EASE_OUT
const CURVE := Tween.TRANS_QUAD

static var _fonts := {}

static func _static_init() -> void:
	apply_seed(DEFAULT_SEED)

static func apply_seed(raw_seed: Color) -> void:
	SEED = Color(raw_seed.r, raw_seed.g, raw_seed.b, 1.0)
	var neutral := SEED.s < 0.10
	var h := SEED.h
	var s := 0.08 if neutral else clampf(SEED.s, 0.34, 0.88)
	var v := clampf(SEED.v, 0.72, 0.98) if not neutral else clampf(SEED.v, 0.65, 0.85)
	var surface_sat := 0.04 if neutral else minf(s * 0.22, 0.20)
	var rim_sat := 0.08 if neutral else minf(s * 0.30, 0.28)
	ACCENT = Color.from_hsv(h, s, v)
	ACCENT_ALT = Color.from_hsv(fposmod(h + 0.085, 1.0), 0.10 if neutral else clampf(s * 0.85, 0.30, 0.82), clampf(v * 0.96, 0.70, 0.96))
	BG = Color.from_hsv(h, surface_sat, 0.052)
	SURFACE = Color.from_hsv(h, surface_sat, 0.084)
	RAISED = Color.from_hsv(h, surface_sat * 0.92, 0.128)
	FLOAT = Color.from_hsv(h, surface_sat * 0.92, 0.155)
	HOVER = Color.from_hsv(h, surface_sat, 0.202)
	LINE = Color.from_hsv(h, rim_sat * 0.82, 0.185)
	LINE_STRONG = Color.from_hsv(h, rim_sat, 0.300)
	ACCENT_SOFT = Color.from_hsv(h, 0.12 if neutral else clampf(s * 0.62, 0.22, 0.56), 0.22)
	SELECTED = Color.from_hsv(h, 0.12 if neutral else clampf(s * 0.50, 0.18, 0.46), 0.21)
	TEXT = Color.from_hsv(h, 0.0 if neutral else minf(s * 0.04, 0.035), 0.96)
	MUTED = Color.from_hsv(h, 0.02 if neutral else minf(s * 0.12, 0.11), 0.70)
	QUIET = Color.from_hsv(h, 0.02 if neutral else minf(s * 0.14, 0.13), 0.51)
	DISABLED = Color.from_hsv(h, 0.02 if neutral else minf(s * 0.12, 0.11), 0.35)
	LANES = [
		ACCENT,
		Color.from_hsv(fposmod(h + 0.52, 1.0), 0.64, 0.94),
		Color.from_hsv(fposmod(h + 0.34, 1.0), 0.62, 0.88),
		Color.from_hsv(fposmod(h + 0.74, 1.0), 0.54, 0.95),
		Color.from_hsv(fposmod(h + 0.13, 1.0), 0.68, 0.95),
		Color.from_hsv(fposmod(h + 0.88, 1.0), 0.58, 0.93),
		Color.from_hsv(fposmod(h + 0.44, 1.0), 0.62, 0.90),
	]

static func seed_hex() -> String:
	return "#" + SEED.to_html(false).to_upper()

static func parse_hex(raw: String) -> Variant:
	var cleaned := raw.strip_edges().trim_prefix("#")
	if cleaned.length() == 6 and cleaned.is_valid_hex_number(false):
		return Color.html("#" + cleaned)
	return null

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

static func glass_box(alpha := 0.90, radius := CARD_RADIUS, pad_x := 8, pad_y := 6) -> StyleBoxFlat:
	var result := box(Color(SURFACE, alpha), Color(LINE_STRONG, 0.78), radius, pad_x, pad_y)
	result.shadow_color = SHADOW
	result.shadow_size = 16
	result.shadow_offset = Vector2(0, 6)
	return result
