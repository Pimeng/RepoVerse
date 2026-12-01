extends VBoxContainer

const UI = preload("res://scripts/ui.gd")
const Ruler = preload("res://components/spatial/time_ruler.gd")
const ORDERS := ["topology", "committer", "author"]
const DAY := 86400
const GAP_LIMIT := 30 * DAY
const MAX_TIMESTAMP := 9223372036854775807
const MIN_TIMESTAMP := -MAX_TIMESTAMP - 1

signal changed(cursor: int, ranks: PackedInt32Array, future: int, active_row: int)
signal playing_changed(active: bool)
signal navigated

var resolve_row: Callable
var indexes := {}
var order := {}
var tags: Array = []
var cursor := 0
var future := 1
var direction := 1
var rate := 1.0
var gap_skip := true
var loop_start := -1
var loop_end := -1
var looping := false
var playing := false
var fraction := 0.0
var clock := 0
var slider: Ruler
var pending_scrub := -1
var pending_clock: Variant = null
var selected_row := -1
var search_rows := PackedInt32Array()
var filter_extent := {}
var play_button: Button
var reverse: Button
var basis: OptionButton
var position_label: Label
var caveat: Label
var options: PopupMenu
var camera_toggle: CheckButton

func _ready() -> void:
	add_theme_constant_override("separation", 4)
	slider = Ruler.new()
	slider.value_changed.connect(func(value: float) -> void:
		pause()
		pending_scrub = int(value)
		pending_clock = null
		set_process(true))
	slider.calendar_dragged.connect(func(seconds: int, events: int) -> void:
		pause()
		pending_scrub = events
		pending_clock = seconds
		set_process(true))
	slider.scrub_finished.connect(func() -> void: _flush_scrub(); navigated.emit())
	add_child(slider)
	var controls := HFlowContainer.new()
	controls.add_theme_constant_override("h_separation", 8)
	controls.add_theme_constant_override("v_separation", 3)
	var bar := UI.row(3)
	controls.add_child(bar)
	bar.add_child(UI.icon_button("start", UI.t("Go to the start"), func() -> void: _jump_cursor(0)))
	bar.add_child(UI.icon_button("back", UI.t("Previous event"), func() -> void: _jump_cursor(cursor - 1)))
	play_button = UI.icon_button("play", UI.t("Play or pause"), toggle_play)
	bar.add_child(play_button)
	bar.add_child(UI.icon_button("forward", UI.t("Next event"), func() -> void: _jump_cursor(cursor + 1)))
	reverse = UI.icon_button("reverse", UI.t("Play in reverse"), _reverse)
	reverse.toggle_mode = true
	bar.add_child(reverse)
	basis = OptionButton.new()
	for name in ["Topology", "Committer date", "Author date"]:
		basis.add_item(UI.t(name))
	basis.item_selected.connect(_switch_basis)
	bar.add_child(basis)
	var activity := UI.row(6)
	activity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	controls.add_child(activity)
	position_label = UI.clip(UI.label("", 12, UI.MUTED))
	position_label.custom_minimum_size.x = 72
	position_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	activity.add_child(position_label)
	if camera_toggle:
		activity.add_child(camera_toggle)
	var menu := MenuButton.new()
	menu.icon = UI.icon("more")
	menu.tooltip_text = UI.t("Playback options")
	options = menu.get_popup()
	menu.about_to_popup.connect(_fill_options)
	options.id_pressed.connect(_option)
	activity.add_child(menu)
	add_child(controls)
	caveat = UI.clip(UI.label("", 11, UI.QUIET))
	add_child(caveat)
	set_process(false)
	_refresh()

func install(data: Dictionary, entries: Array, missing: int) -> void:
	if is_same(indexes, data) and not data.is_empty():
		_emit_cursor()
		return
	pause()
	pending_scrub = -1
	var old_row := current_row()
	var was_complete := cursor == count_events()
	indexes = data
	tags = entries
	order = data.get(ORDERS[basis.selected], {})
	loop_start = -1
	loop_end = -1
	looping = false
	slider.max_value = maxi(1, count_events())
	slider.editable = count_events() > 0
	_install_ruler()
	var rank := rank_for(old_row)
	seek(count_events() if was_complete else rank + 1)
	_update_caveat(missing)

func count_events() -> int:
	return order.get("rows", PackedInt32Array()).size()

func rank_for(row: int) -> int:
	var ranks: PackedInt32Array = order.get("ranks", PackedInt32Array())
	return ranks[row] if row >= 0 and row < ranks.size() else -1

func current_row() -> int:
	var rows: PackedInt32Array = order.get("rows", PackedInt32Array())
	return rows[cursor - 1] if cursor > 0 and cursor <= rows.size() else -1

func seek_row(row: int) -> bool:
	var rank := rank_for(row)
	if rank < 0:
		return false
	_jump_cursor(rank + 1)
	return true

func _jump_cursor(value: int) -> void:
	pause()
	seek(value)
	navigated.emit()

func seek_time(timestamp: int) -> void:
	pause()
	if basis.selected == 0:
		_switch_basis(1)
	clock = timestamp
	fraction = 0.0
	seek(calendar_cursor(order.get("times", PackedInt64Array()), clock), false)
	navigated.emit()

func seek(value: int, reset_clock := true) -> void:
	pending_scrub = -1
	pending_clock = null
	cursor = clampi(value, 0, count_events())
	if reset_clock:
		var times: PackedInt64Array = order.get("times", PackedInt64Array())
		clock = times[maxi(0, cursor - 1)] if not times.is_empty() else 0
		fraction = 0.0
	slider.set_value_no_signal(cursor)
	_refresh()
	_emit_cursor()

func _emit_cursor() -> void:
	var ranks: PackedInt32Array = order.get("ranks", PackedInt32Array())
	changed.emit(cursor, ranks, future, current_row())

func _refresh() -> void:
	var count := count_events()
	play_button.disabled = count == 0
	play_button.icon = UI.icon("pause" if playing else "play")
	position_label.text = "%d / %d" % [cursor, count]
	if count > 0 and basis.selected > 0:
		position_label.text += "  ·  " + format_time(clock)
	elif cursor > 0:
		var times: PackedInt64Array = order.times
		position_label.text += "  ·  " + format_time(times[cursor - 1])
	position_label.tooltip_text = position_label.text
	slider.frame_clock = clock if basis.selected > 0 and cursor > 0 else null
	slider.loop_range = Vector2i(loop_start, loop_end)
	slider.queue_redraw()

func _install_ruler() -> void:
	slider.install(order.get("times", PackedInt64Array()), basis.selected != 0, order.get("merges", PackedInt32Array()))
	var tag_rows := PackedInt32Array()
	if resolve_row.is_valid():
		for entry: Dictionary in tags:
			if entry.get("type") == "tag" and not entry.target.is_empty():
				tag_rows.append(resolve_row.call(entry.target))
	slider.tag_ranks = _ordered_ranks(tag_rows)
	set_search_rows(search_rows)
	_update_filter_span()
	set_selection(selected_row)

func _ordered_ranks(rows: PackedInt32Array) -> PackedInt32Array:
	var result := PackedInt32Array()
	for row in rows:
		var rank := rank_for(row)
		if rank >= 0:
			result.append(rank)
	result.sort()
	return result

func set_search_rows(found: PackedInt32Array) -> void:
	search_rows = found
	slider.search_ranks = _ordered_ranks(found)
	slider.queue_redraw()

func set_filter_extent(data: Dictionary) -> void:
	filter_extent = {}
	var rows: PackedInt32Array = data.get("rows", PackedInt32Array())
	if not rows.is_empty():
		filter_extent = {"first": rows[0], "last": rows[-1], "start": data.start, "end": data.end}
		if data.has("author_start"):
			filter_extent.author_start = data.author_start
			filter_extent.author_end = data.author_end
	_update_filter_span()

func _update_filter_span() -> void:
	var extent := Vector2i(-1, -1)
	if not filter_extent.is_empty() and not order.is_empty():
		match basis.selected:
			0: extent = Vector2i(rank_for(filter_extent.last), rank_for(filter_extent.first))
			1: extent = Vector2i(calendar_cursor(order.times, filter_extent.start, false), calendar_cursor(order.times, filter_extent.end) - 1)
			2:
				if filter_extent.has("author_start"):
					extent = Vector2i(calendar_cursor(order.times, filter_extent.author_start, false), calendar_cursor(order.times, filter_extent.author_end) - 1)
	slider.filter_span = extent
	slider.queue_redraw()

func set_selection(row: int) -> void:
	selected_row = row
	slider.selected = rank_for(row)
	slider.queue_redraw()

func _flush_scrub() -> void:
	if pending_scrub >= 0:
		if pending_clock != null:
			clock = pending_clock
			seek(pending_scrub, false)
		else:
			seek(pending_scrub)
	if not playing:
		set_process(false)

func _update_caveat(missing := -1) -> void:
	if missing >= 0:
		caveat.set_meta("missing", missing)
	var conflicts: PackedInt32Array = order.get("conflicts", PackedInt32Array())
	var parts := PackedStringArray()
	if not conflicts.is_empty():
		parts.append(UI.t("%d commits precede a loaded parent by date.") % conflicts.size())
	if caveat.get_meta("missing", 0) > 0:
		parts.append(UI.t("%d unavailable parent IDs.") % caveat.get_meta("missing"))
	caveat.text = "  ·  ".join(parts)
	caveat.visible = not parts.is_empty()
	caveat.tooltip_text = caveat.text
	slider.tooltip_text = UI.t("Drag to seek · wheel to zoom · middle-drag to pan · double-click to fit") + "\n" + UI.t("Gold: tags · gray: merges · purple: search page · green: filter span · white: selection") + "\n" + UI.t("Calendar bars show the number of commits per interval. Topology ticks show event rank and recorded committer date.") + "\n" + UI.t("References and tags indicate snapshot targets.")

func _switch_basis(index: int) -> void:
	var old_row := current_row()
	var was_complete := cursor == count_events()
	pause()
	basis.select(index)
	order = indexes.get(ORDERS[index], {})
	loop_start = -1
	loop_end = -1
	looping = false
	_install_ruler()
	seek(count_events() if was_complete else rank_for(old_row) + 1)
	_update_caveat()

func _reverse() -> void:
	direction = -1 if reverse.button_pressed else 1
	fraction = 0.0

func toggle_play() -> void:
	if playing:
		pause()
		return
	if count_events() == 0:
		return
	var first := loop_start if looping else 0
	var last := loop_end if looping else count_events()
	if direction > 0 and (cursor < first or cursor >= last):
		seek(first)
	elif direction < 0 and (cursor <= first or cursor > last):
		seek(last)
	playing = true
	set_process(true)
	_refresh()
	playing_changed.emit(true)

func pause() -> void:
	if not playing:
		return
	playing = false
	set_process(false)
	_refresh()
	playing_changed.emit(false)

func _process(delta: float) -> void:
	if pending_scrub >= 0:
		_flush_scrub()
	if not playing:
		return
	var first := loop_start if looping else 0
	var last := loop_end if looping else count_events()
	if cursor < first or cursor > last:
		seek(first if direction > 0 else last)
		return
	if (direction > 0 and cursor == last) or (direction < 0 and cursor == first):
		if looping:
			seek(first if direction > 0 else last)
		else:
			pause()
		return
	var next := cursor
	if basis.selected == 0:
		fraction += delta * 24.0 * rate
		var advance := int(fraction)
		fraction -= advance
		next = cursor + advance * direction
	else:
		var times: PackedInt64Array = order.times
		var upcoming := times[cursor] if direction > 0 else times[cursor - 1]
		if gap_skip and _long_gap(upcoming):
			clock = upcoming
			fraction = 0.0
		else:
			fraction += minf(delta, 0.25) * DAY * rate
			var seconds := int(fraction)
			if seconds == 0:
				return
			fraction -= seconds
			if direction > 0:
				clock = MAX_TIMESTAMP if clock > MAX_TIMESTAMP - seconds else clock + seconds
			else:
				clock = MIN_TIMESTAMP if clock < MIN_TIMESTAMP + seconds else clock - seconds
		next = calendar_cursor(times, clock, direction > 0)
	next = clampi(next, first, last)
	if next != cursor:
		seek(next, false)
	elif basis.selected > 0:
		_refresh()

func _long_gap(upcoming: int) -> bool:
	if direction > 0:
		return clock <= MAX_TIMESTAMP - GAP_LIMIT and upcoming > clock + GAP_LIMIT
	return clock >= MIN_TIMESTAMP + GAP_LIMIT and upcoming < clock - GAP_LIMIT

static func calendar_cursor(times: PackedInt64Array, value: int, include_timestamp := true) -> int:
	var first := 0
	var end := times.size()
	while first < end:
		var mid := (first + end) >> 1
		if times[mid] < value or (include_timestamp and times[mid] == value):
			first = mid + 1
		else:
			end = mid
	return first

func _fill_options() -> void:
	options.clear()
	options.add_item(UI.t("Jump to commit or UTC date…"), 1)
	options.add_item(UI.t("Jump to tag…"), 2)
	options.add_separator(UI.t("Playback speed"))
	var speeds := [0.25, 1.0, 4.0, 16.0, 64.0, 256.0]
	for i in speeds.size():
		var speed := str(speeds[i]).trim_suffix(".0")
		var events := str(24.0 * speeds[i]).trim_suffix(".0")
		var units := "  (%s events/s)" % events if basis.selected == 0 else "  (%s days/s)" % speed
		options.add_radio_check_item("%s×%s" % [speed, units], 10 + i)
		options.set_item_checked(options.item_count - 1, rate == speeds[i])
	options.add_separator(UI.t("Future commits"))
	for i in 3:
		options.add_radio_check_item(UI.t(["Hide", "Preview", "Outline"][i]), 20 + i)
		options.set_item_checked(options.item_count - 1, future == i)
	options.add_separator()
	options.add_check_item(UI.t("Skip calendar gaps over 30 days"), 30)
	options.set_item_checked(options.item_count - 1, gap_skip)
	options.add_item(UI.t("Set loop start (%s)") % ("—" if loop_start < 0 else str(loop_start)), 31)
	options.add_item(UI.t("Set loop end (%s)") % ("—" if loop_end < 0 else str(loop_end)), 32)
	options.add_check_item(UI.t("Loop range"), 33)
	options.set_item_checked(options.item_count - 1, looping)
	options.set_item_disabled(options.item_count - 1, loop_start < 0 or loop_end <= loop_start)

func _option(id: int) -> void:
	match id:
		1: _jump_dialog()
		2: _tag_dialog()
		30: gap_skip = not gap_skip
		31:
			loop_start = cursor
			looping = looping and loop_end > loop_start
		32:
			loop_end = cursor
			looping = looping and loop_end > loop_start
		33:
			looping = not looping and loop_start >= 0 and loop_end > loop_start
			if looping and playing and (cursor < loop_start or cursor > loop_end):
				seek(loop_start if direction > 0 else loop_end)
		_:
			if id >= 10 and id <= 15:
				rate = [0.25, 1.0, 4.0, 16.0, 64.0, 256.0][id - 10]
			elif id >= 20 and id <= 22:
				future = id - 20
				_emit_cursor()
	_refresh()

func _jump_dialog() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = UI.t("Jump to commit or UTC date")
	var field := UI.field("HEAD, v1.0, 2025-06-01 or 2025-06-01T16:00:00")
	field.custom_minimum_size.x = 398
	dialog.add_child(field)
	dialog.dialog_hide_on_ok = false
	var jump := func() -> void:
		var term := field.text.strip_edges()
		var date: Variant = parse_date(term)
		if date != null:
			seek_time(date)
			dialog.queue_free()
		elif resolve_row.is_valid() and seek_row(resolve_row.call(term)):
			dialog.queue_free()
		else:
			dialog.title = UI.t("Commit or UTC date unavailable")
	dialog.confirmed.connect(jump)
	field.text_submitted.connect(func(_term: String) -> void: jump.call())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered()
	field.grab_focus()

func _tag_dialog() -> void:
	var dialog := AcceptDialog.new()
	dialog.title = UI.t("Jump to tag")
	var list := UI.list_box()
	list.custom_minimum_size = Vector2(350, 220)
	dialog.add_child(list)
	for entry: Dictionary in tags:
		if entry.type == "tag" and not entry.target.is_empty():
			list.add_item(entry.name)
			list.set_item_metadata(list.item_count - 1, entry.target)
	list.item_activated.connect(func(index: int) -> void:
		if resolve_row.is_valid() and seek_row(resolve_row.call(list.get_item_metadata(index))):
			dialog.queue_free()
		else:
			dialog.title = UI.t("Tag target is outside the loaded history"))
	if list.item_count == 0:
		dialog.title = UI.t("No tags in the snapshot")
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered()

static func format_time(timestamp: int) -> String:
	if timestamp < -62135596800 or timestamp > 253402300799:
		return "%d s (Unix)" % timestamp
	return Time.get_datetime_string_from_unix_time(timestamp, true) + "Z"

static func parse_date(term: String) -> Variant:
	var iso := term.trim_suffix("Z").replace(" ", "T")
	if iso.length() != 10 and iso.length() != 19:
		return null
	if iso[4] != "-" or iso[7] != "-":
		return null
	if iso.length() == 19 and (iso[10] != "T" or iso[13] != ":" or iso[16] != ":"):
		return null
	for index in iso.length():
		if index not in [4, 7, 10, 13, 16] and not "0123456789".contains(iso[index]):
			return null
	var year := int(iso.substr(0, 4))
	var month := int(iso.substr(5, 2))
	var day := int(iso.substr(8, 2))
	if year < 1 or month < 1 or month > 12 or day < 1:
		return null
	var leap := year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)
	var days := [31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	if day > days[month - 1]:
		return null
	if iso.length() == 19 and (int(iso.substr(11, 2)) > 23 or int(iso.substr(14, 2)) > 59 or int(iso.substr(17, 2)) > 59):
		return null
	return Time.get_unix_time_from_datetime_string(iso)
