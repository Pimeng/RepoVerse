extends Window
## A first-parent event timeline. Source bodies are fetched only for selected playback positions.

const UI = preload("res://scripts/ui.gd")
const Text = preload("res://components/analysis_ui.gd")
const Palette = preload("res://components/code_world/palette.gd")
const Files = preload("res://components/files.gd")
const LIST_PAGE := 80
const PREVIEW_CACHE := 12
const KINDS := {"created": "Created", "modified": "Modified", "renamed": "Renamed",
	"deleted": "Deleted", "recreated": "Recreated", "type_changed": "Type changed", "copied": "Possible copy",
	"discontinuous": "Identity uncertain"}

signal requested(commit: String, path: PackedByteArray)
signal preview_requested(version: Dictionary)
signal diff_requested(from: String, to: String, before: PackedByteArray, after: PackedByteArray, pair: bool)
signal locate_requested(commit: String)
signal city_requested(commit: String, path: PackedByteArray)
signal canceled
signal changed

var commit := ""
var path := PackedByteArray()
var data := {}
var events: Array = []
var visible_events := PackedInt32Array()
var cursor := -1
var page := -1
var pending_event := ""
var pending_cursor := -1
var compare_base := {}
var previews := {}
var cache_order := PackedStringArray()
var preview_key := ""
var preview_pending := {}
var follow_source := false
var busy := false
var list: ItemList
var heading: Label
var scope: Label
var event_caption: Label
var detail: Label
var status: Label
var preview_caption: Label
var editor := CodeEdit.new()
var filter := OptionButton.new()
var time_range: OptionButton
var date_fields := HBoxContainer.new()
var from_date := UI.field("YYYY-MM-DD")
var through_date := UI.field("YYYY-MM-DD")
var slider := HSlider.new()
var play: Button
var actions := {}
var player := Timer.new()
var scrub := Timer.new()
var pending_scrub := -1

func _init() -> void:
	visible = false

func _ready() -> void:
	title = Text.t("File lifecycle")
	transient = true
	min_size = Vector2i(460, 355)
	var body := UI.column(6)
	var panel := UI.panel(UI.margin(body, 12, 10, 12, 10))
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	heading = UI.clip(UI.label("", 17))
	body.add_child(heading)
	scope = _caption(body)
	status = _caption(body)
	var controls := UI.row(5)
	for key: String in ["", "created", "modified", "renamed", "deleted", "recreated", "type_changed", "discontinuous", "copied"]:
		filter.add_item(Text.t(KINDS.get(key, "Any event")))
		filter.set_item_metadata(filter.item_count - 1, key)
	filter.item_selected.connect(func(_i: int) -> void: _filter())
	controls.add_child(filter)
	time_range = Text.range_choices()
	time_range.item_selected.connect(func(i: int) -> void:
		date_fields.visible = time_range.get_item_metadata(i) == -1
		_filter())
	controls.add_child(time_range)
	controls.add_child(UI.spring())
	_button(controls, "cancel", "close", "Cancel", close)
	body.add_child(controls)
	date_fields.add_child(UI.label(Text.t("UTC range"), 12, UI.MUTED))
	for field: LineEdit in [from_date, through_date]:
		field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field.custom_minimum_size.x = 92
		field.text_submitted.connect(func(_text: String) -> void: _filter())
		date_fields.add_child(field)
	date_fields.add_child(UI.button(Text.t("Apply range"), _filter))
	body.add_child(date_fields)
	date_fields.hide()
	list = UI.list_box()
	list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	list.item_selected.connect(func(i: int) -> void: _pause(); _seek(int(list.get_item_metadata(i))))
	list.item_activated.connect(func(_i: int) -> void: _show_source())
	body.add_child(list)
	var transport := UI.row(4)
	_button(transport, "first", "first", "First event", func() -> void: _pause(); _seek(visible_events.size() - 1))
	_button(transport, "back", "previous", "Previous event", func() -> void: _pause(); _seek(cursor + 1))
	play = _button(transport, "play", "play", "Play or pause", _toggle)
	_button(transport, "next", "next", "Next event", func() -> void: _pause(); _seek(cursor - 1))
	_button(transport, "last", "last", "Last event", func() -> void: _pause(); _seek(0))
	slider.step = 1.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(v: float) -> void:
		_pause()
		pending_scrub = visible_events.size() - 1 - int(v)
		if scrub.is_stopped():
			scrub.start())
	transport.add_child(slider)
	body.add_child(transport)
	event_caption = _caption(body)
	detail = _caption(body)
	var tools := UI.row(4)
	_button(tools, "source", "code", "Read source", _show_source)
	_button(tools, "diff", "diff", "Event diff", _event_diff)
	_button(tools, "previous_version", "compare", "Compare previous version", _compare_previous)
	_button(tools, "mark", "pin", "Mark as comparison base", _mark_base)
	_button(tools, "compare", "layers", "Compare with marked version", _compare_marked)
	tools.add_child(UI.spring())
	_button(tools, "commit", "locate", "Locate commit", _locate_commit)
	_button(tools, "city", "city", "Locate in Code World", _locate_file)
	body.add_child(tools)
	preview_caption = _caption(body)
	editor.editable = false
	editor.gutters_draw_line_numbers = true
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor.custom_minimum_size.y = 105
	body.add_child(editor)
	editor.hide()
	preview_caption.hide()
	player.wait_time = 0.72
	player.timeout.connect(_advance)
	add_child(player)
	scrub.wait_time = 0.016
	scrub.one_shot = true
	scrub.timeout.connect(func() -> void: _seek(pending_scrub))
	add_child(scrub)
	close_requested.connect(close)
	window_input.connect(func(event: InputEvent) -> void:
		if event.is_action_pressed("ui_cancel"):
			set_input_as_handled()
			close())
	_sync()

func _caption(body: VBoxContainer) -> Label:
	var label := UI.clip(UI.label("", 12, UI.MUTED))
	body.add_child(label)
	return label

func _button(bar: HBoxContainer, key: String, icon: String, label: String, action: Callable) -> Button:
	var button := UI.icon_button(icon, Text.t(label), action)
	bar.add_child(button)
	actions[key] = button
	return button

func open(tip: String, raw_path: PackedByteArray, restore := {}) -> void:
	if tip.is_empty() or raw_path.is_empty():
		return
	if visible and tip == commit and raw_path == path and not data.is_empty() and restore.is_empty():
		grab_focus()
		return
	canceled.emit()
	_pause()
	scrub.stop()
	commit = tip
	path = raw_path
	data = {}
	events = []
	visible_events = PackedInt32Array()
	page = -1
	cursor = -1
	compare_base = {}
	pending_event = restore.get("event", "")
	pending_cursor = restore.get("cursor", -1)
	busy = true
	follow_source = restore.get("source", false)
	preview_pending = {}
	editor.hide()
	preview_caption.hide()
	list.clear()
	filter.select(0)
	time_range.select(0)
	var event_filter: String = restore.get("filter", "")
	for i in range(filter.item_count):
		if filter.get_item_metadata(i) == event_filter:
			filter.select(i)
			break
	var days: int = restore.get("days", 0)
	for i in range(time_range.item_count):
		if time_range.get_item_metadata(i) == days:
			time_range.select(i)
			break
	date_fields.visible = days == -1
	if date_fields.visible:
		from_date.text = Time.get_datetime_string_from_unix_time(restore.get("start", 0)) + "Z"
		through_date.text = Time.get_datetime_string_from_unix_time(restore.get("end", 0)) + "Z"
	heading.text = Palette.display_path(path)
	heading.tooltip_text = heading.text + "\n" + commit
	scope.text = Text.t("First-parent route · Committer time (UTC) · Merges compared to first parent")
	scope.tooltip_text = scope.text
	set_progress(0)
	_sync()
	if not visible:
		popup_centered_clamped(Vector2i(720, 470))
	requested.emit(commit, path)
	changed.emit()

func close() -> void:
	_pause()
	scrub.stop()
	busy = false
	preview_pending = {}
	canceled.emit()
	hide()
	changed.emit()

func reopen() -> void:
	if not commit.is_empty() and not path.is_empty():
		if data.is_empty():
			open(commit, path)
		else:
			popup_centered_clamped(Vector2i(720, 470))
			changed.emit()

func reset() -> void:
	close()
	commit = ""
	path = PackedByteArray()
	data.clear()
	events = []
	visible_events = PackedInt32Array()
	previews.clear()
	cache_order.clear()
	editor.text = ""
	list.clear()

func capture() -> Dictionary:
	if not visible or commit.is_empty():
		return {}
	var days: int = time_range.get_item_metadata(time_range.selected)
	var dates: Array[int] = []
	if days == -1:
		dates = Text.parse_range(from_date, through_date)
	if days == -1 and dates.is_empty():
		days = 0
	return {"commit": commit, "path": path, "cursor": _source_index(), "event": _event().get("commit", ""),
		"filter": filter.get_item_metadata(filter.selected), "days": days, "source": follow_source,
		"start": dates[0] if not dates.is_empty() else 0, "end": dates[1] if not dates.is_empty() else 0}

func restore(state: Dictionary) -> void:
	if not state.is_empty():
		open(state.get("commit", ""), state.get("path", PackedByteArray()), state)
	elif visible:
		close()

func set_progress(percent: int) -> void:
	if busy:
		status.text = "%s %d%%" % [Text.t("Loading file history…"), maxi(0, percent)]

func problem(kind: String, message: String) -> void:
	if kind == "lifecycle_preview":
		preview_pending = {}
		if editor.visible:
			preview_caption.text = message
		return
	busy = false
	status.text = message
	status.tooltip_text = message
	_sync()

func install(payload: Dictionary) -> void:
	if not visible or payload.get("commit") != commit or payload.get("path") != path:
		return
	busy = false
	data = payload
	events = payload.get("events", [])
	var coverage: Dictionary = payload.get("coverage", {})
	status.text = Text.coverage(coverage)
	status.tooltip_text = "%s\n%s\n%s" % [Text.coverage_details(coverage), Text.t("Git rename matches · Identity is uncertain beyond an unmatched boundary"),
		Text.date(coverage.get("start")) + " — " + Text.date(coverage.get("end"))]
	_filter()

func _filter() -> void:
	_pause()
	scrub.stop()
	var kind: String = filter.get_item_metadata(maxi(0, filter.selected))
	var days: int = time_range.get_item_metadata(maxi(0, time_range.selected))
	var earliest := -9223372036854775807
	var latest := 9223372036854775807
	if days == -1:
		var bounds := Text.parse_range(from_date, through_date)
		if bounds.is_empty():
			event_caption.text = Text.t("Use both UTC endpoints in ascending order.")
			return
		earliest = bounds[0]
		latest = bounds[1]
	elif days > 0 and not events.is_empty():
		var window_end: Variant = data.get("coverage", {}).get("snapshot_time")
		latest = int(events[0].time if window_end == null else window_end)
		earliest = latest - days * 86400
	var prior := _source_index()
	if pending_cursor >= 0:
		prior = pending_cursor
	visible_events = PackedInt32Array()
	var preferred := -1
	for i in events.size():
		var event: Dictionary = events[i]
		if event.time >= earliest and event.time <= latest and (kind.is_empty() or event.kind == kind):
			if (pending_event.is_empty() and i == prior) or event.commit == pending_event:
				preferred = visible_events.size()
			visible_events.append(i)
	pending_event = ""
	pending_cursor = -1
	page = -1
	cursor = -1
	list.clear()
	if not visible_events.is_empty():
		_seek(maxi(0, preferred))
	else:
		_refresh_event()

func _source_index() -> int:
	return visible_events[cursor] if cursor >= 0 and cursor < visible_events.size() else -1

func _event() -> Dictionary:
	var index := _source_index()
	return events[index] if index >= 0 else {}

func _seek(index: int) -> void:
	if index < 0 or index >= visible_events.size() or cursor == index:
		return
	cursor = index
	var new_page := int(cursor / float(LIST_PAGE))
	if page != new_page:
		page = new_page
		_render_page()
	list.select(cursor - page * LIST_PAGE)
	list.ensure_current_is_visible()
	_refresh_event()
	if follow_source:
		_show_source()
	changed.emit()

func _render_page() -> void:
	list.clear()
	for i in range(page * LIST_PAGE, mini(visible_events.size(), (page + 1) * LIST_PAGE)):
		var event: Dictionary = events[visible_events[i]]
		var kind: String = event.kind
		var label := "%s   %s   %s" % [Text.date(event.time), _event_kind(kind), event.get("subject", "")]
		list.add_item(label, UI.icon("history"))
		var slot := list.item_count - 1
		list.set_item_metadata(slot, i)
		list.set_item_tooltip(slot, label + "\n" + event.commit)

func _event_kind(kind: String) -> String:
	if kind == "created" and data.get("coverage", {}).get("renames_limited", false):
		return Text.t("Added · Origin uncertain")
	return Text.t(KINDS.get(kind, kind))

func _refresh_event() -> void:
	var event := _event()
	if event.is_empty():
		event_caption.text = "" if busy else Text.t("No matching events")
		detail.text = ""
		editor.text = ""
	else:
		event_caption.text = Text.t("Event %d of %d · %s") % [visible_events.size() - cursor, visible_events.size(), event.commit]
		event_caption.tooltip_text = event_caption.text
		var before: PackedByteArray = event.get("old_path", PackedByteArray())
		var after: PackedByteArray = event.get("new_path", PackedByteArray())
		var location := Palette.display_path(after if not after.is_empty() else before)
		if before != after and not before.is_empty() and not after.is_empty():
			location = Palette.display_path(before) + " → " + location
		var before_size := Text.t("Absent") if before.is_empty() else Text.bytes(event.get("old_size"))
		var after_size := Text.t("Absent") if after.is_empty() else Text.bytes(event.get("new_size"))
		detail.text = "%s · %s → %s · +%s −%s · %s" % [location, before_size,
			after_size, Text.count(event.get("added")), Text.count(event.get("deleted")),
			event.get("author", "")]
		detail.tooltip_text = detail.text + "\n" + Text.t("Episode %d") % int(event.get("episode", 0)) + "\n" + \
			"%s %s\n%s %s" % [UI.t("Author"), event.get("author_email", ""), UI.t("Committer"), event.get("committer_email", "")]
		if event.get("similarity") is int:
			detail.tooltip_text += "\n" + Text.t("Git similarity %d%%") % int(event.similarity)
	_sync()

func _sync() -> void:
	var count := visible_events.size()
	var valid := cursor >= 0 and cursor < count
	var version := _version(_event())
	var step := _previous_version()
	slider.editable = count > 1
	slider.max_value = maxi(0, count - 1)
	slider.set_value_no_signal(count - 1 - cursor if valid else 0)
	actions.cancel.visible = busy
	actions.first.disabled = not valid or cursor == count - 1
	actions.back.disabled = actions.first.disabled
	actions.last.disabled = not valid or cursor == 0
	actions.next.disabled = actions.last.disabled
	actions.source.disabled = version.is_empty()
	actions.city.disabled = version.is_empty()
	actions.mark.disabled = version.is_empty()
	actions.diff.disabled = not valid
	actions.commit.disabled = not valid
	actions.previous_version.disabled = version.is_empty() or step.is_empty()
	actions.compare.disabled = version.is_empty() or compare_base.is_empty() or compare_base == version
	actions.mark.tooltip_text = Text.t("Mark as comparison base") if compare_base.is_empty() else \
		Text.t("Comparison base %s") % String(compare_base.commit).left(12)
	play.disabled = count < 2
	play.icon = UI.icon("play" if player.is_stopped() else "pause")

func _version(event: Dictionary) -> Dictionary:
	if event.is_empty():
		event = data.get("selected", {}).duplicate()
		event["commit"] = commit
	for side: String in ["new", "old"]:
		var blob: String = event.get(side + "_blob", "")
		var id: String = event.get("commit" if side == "new" else "parent", "")
		var raw_path: PackedByteArray = event.get(side + "_path", PackedByteArray())
		var kind: String = event.get(side + "_kind", "")
		if not blob.is_empty() and not id.is_empty() and not raw_path.is_empty() and kind not in ["tree", "submodule"]:
			return {"commit": id, "blob": blob, "path": raw_path, "kind": kind}
	return {}

func _previous_version() -> Dictionary:
	var index := _source_index()
	if index < 0:
		return {}
	var current := _version(events[index])
	for i in range(index + 1, events.size()):
		var candidate := _version(events[i])
		if not candidate.is_empty() and candidate != current:
			return candidate
	return {}

func _event_diff() -> void:
	var event := _event()
	if not event.is_empty():
		diff_requested.emit(event.get("parent", ""), event.commit, event.old_path, event.new_path, false)

func _compare_previous() -> void:
	_compare(_previous_version(), _version(_event()))

func _mark_base() -> void:
	compare_base = _version(_event())
	_sync()

func _compare_marked() -> void:
	_compare(compare_base, _version(_event()))

func _compare(before: Dictionary, after: Dictionary) -> void:
	if not before.is_empty() and not after.is_empty() and before != after:
		diff_requested.emit(before.commit, after.commit, before.path, after.path, true)

func _locate_commit() -> void:
	if not _event().is_empty():
		locate_requested.emit(_event().commit)

func _locate_file() -> void:
	var version := _version(_event())
	if not version.is_empty():
		city_requested.emit(version.commit, version.path)

func _toggle() -> void:
	if not player.is_stopped():
		_pause()
	elif visible_events.size() > 1:
		player.start()
		follow_source = true
		if cursor <= 0:
			_seek(visible_events.size() - 1)
		else:
			_show_source()
		_sync()

func _pause() -> void:
	player.stop()
	if is_instance_valid(play):
		play.icon = UI.icon("play")

func _advance() -> void:
	if cursor <= 0:
		_pause()
	elif preview_pending.is_empty() or _key(preview_pending) != preview_key:
		_seek(cursor - 1)

func _show_source() -> void:
	follow_source = true
	editor.show()
	preview_caption.show()
	var version := _version(_event())
	if version.is_empty():
		preview_key = ""
		editor.text = ""
		preview_caption.text = Text.t("No readable version on this event")
		return
	preview_key = _key(version)
	var name := Palette.display_path(version.path)
	if previews.has(preview_key):
		_render_preview(version, previews[preview_key])
		_prefetch()
	else:
		editor.text = ""
		preview_caption.text = name + " · " + UI.t("Loading…")
		if preview_pending != version:
			preview_pending = version
			preview_requested.emit(version)

func _key(version: Dictionary) -> String:
	return version.blob if not version.is_empty() else ""

func _prefetch() -> void:
	if player.is_stopped() or cursor <= 0 or not preview_pending.is_empty():
		return
	var next := _version(events[visible_events[cursor - 1]])
	if not next.is_empty() and not previews.has(_key(next)):
		preview_pending = next
		preview_requested.emit(next)

func install_preview(result: Dictionary) -> void:
	if not visible or preview_pending.is_empty():
		return
	var version := preview_pending
	preview_pending = {}
	var key := _key(version)
	if not previews.has(key):
		if cache_order.size() == PREVIEW_CACHE:
			previews.erase(cache_order[0])
			cache_order.remove_at(0)
		cache_order.append(key)
	previews[key] = result
	if preview_key == key:
		_render_preview(_version(_event()), result)
		_prefetch()

func _render_preview(version: Dictionary, result: Dictionary) -> void:
	if not version.is_empty():
		Files.render_preview(editor, preview_caption, Palette.display_path(version.path), version.kind, result)
