extends Node

const UI = preload("res://scripts/ui.gd")
const Player = preload("res://components/spatial/player.gd")

signal requested(criteria: Dictionary)
signal display_changed(hide: bool)

var criteria := {}
var hide_filtered := false
var dialog: AcceptDialog
var refs: OptionButton
var author: LineEdit
var from_date: LineEdit
var through_date: LineEdit
var message: LineEdit
var path: LineEdit
var merges: CheckButton
var hidden: CheckButton
var report: RichTextLabel
var viewport_counts: Callable
var visible_count: Label

func _ready() -> void:
	dialog = AcceptDialog.new()
	dialog.title = UI.t("History slice and activity")
	dialog.ok_button_text = UI.t("Close")
	dialog.min_size = Vector2i(485, 470)
	add_child(dialog)
	var body := UI.column(8)
	dialog.add_child(body)
	refs = OptionButton.new()
	refs.fit_to_longest_item = false
	_row(body, "Reachable from", refs)
	author = _field(body, "Author", "Name or email")
	from_date = _field(body, "From UTC", "YYYY-MM-DD")
	through_date = _field(body, "Through UTC", "YYYY-MM-DD")
	message = _field(body, "Commit message", "Text in title or body")
	path = _field(body, "Changed path", "src/lib.rs or base64:c3JjLw==")
	path.tooltip_text = UI.t("Exact repository-relative file or directory, compared with the first parent.")
	var choices := UI.row(8)
	merges = CheckButton.new()
	merges.text = UI.t("Merges only")
	choices.add_child(merges)
	hidden = CheckButton.new()
	hidden.text = UI.t("Hide other commits")
	hidden.toggled.connect(func(active: bool) -> void: hide_filtered = active; display_changed.emit(active))
	choices.add_child(hidden)
	body.add_child(choices)
	var buttons := UI.row(8)
	buttons.add_child(UI.button(UI.t("Apply"), _apply))
	buttons.add_child(UI.button(UI.t("Reset filters"), _clear))
	buttons.add_child(UI.spring())
	var refresh := UI.button("↻", refresh_viewport_count)
	refresh.tooltip_text = UI.t("Refresh visible counts")
	buttons.add_child(refresh)
	body.add_child(buttons)
	body.add_child(UI.line())
	visible_count = UI.clip(UI.label("", 12, UI.BLUE))
	visible_count.tooltip_text = UI.t("Projected commit centers count once. Aggregate markers represent groups.")
	body.add_child(visible_count)
	report = RichTextLabel.new()
	report.selection_enabled = true
	report.size_flags_vertical = Control.SIZE_EXPAND_FILL
	report.custom_minimum_size.y = 155
	body.add_child(report)
	reset([])

func _row(body: VBoxContainer, label: String, input: Control) -> void:
	var row := UI.row(8)
	var caption := UI.label(UI.t(label), 13, UI.MUTED)
	caption.custom_minimum_size.x = 123
	row.add_child(caption)
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(input)
	body.add_child(row)

func _field(body: VBoxContainer, label: String, placeholder: String) -> LineEdit:
	var field := UI.field(UI.t(placeholder))
	field.text_submitted.connect(func(_value: String) -> void: _apply())
	_row(body, label, field)
	return field

func reset(entries: Array) -> void:
	dialog.hide()
	refs.clear()
	refs.add_item(UI.t("All references"))
	refs.set_item_metadata(0, "")
	for entry: Dictionary in entries:
		if not entry.target.is_empty():
			refs.add_item(entry.name)
			refs.set_item_metadata(refs.item_count - 1, entry.target)
			refs.set_item_tooltip(refs.item_count - 1, entry.full)
	_clear_fields()
	hide_filtered = false
	hidden.set_pressed_no_signal(false)
	criteria = {}
	report.text = UI.t("Apply the current conditions to show activity.")

func _clear_fields() -> void:
	refs.select(0)
	for field in [author, from_date, through_date, message, path]:
		field.clear()
	merges.set_pressed_no_signal(false)

func capture() -> Dictionary:
	return {"criteria": criteria.duplicate(), "hide": hide_filtered}

func restore(state: Dictionary) -> void:
	var saved: Dictionary = state.criteria
	if state.hide != hide_filtered:
		hidden.button_pressed = state.hide
	if saved == criteria:
		return
	_clear_fields()
	for i in refs.item_count:
		if refs.get_item_metadata(i) == saved.get("tip", ""):
			refs.select(i)
			break
	author.text = saved.get("author", "")
	message.text = saved.get("message", "")
	merges.set_pressed_no_signal(saved.get("merges", false))
	if saved.has("start"):
		from_date.text = Time.get_datetime_string_from_unix_time(saved.start) + "Z"
	if saved.has("end"):
		through_date.text = Time.get_datetime_string_from_unix_time(saved.end) + "Z"
	var raw: PackedByteArray = saved.get("path", PackedByteArray())
	if not raw.is_empty():
		path.text = "base64:" + Marshalls.raw_to_base64(raw)
	criteria = saved.duplicate()
	requested.emit(criteria)

func _clear() -> void:
	_clear_fields()
	_apply()

func has_criteria() -> bool:
	return (criteria.has("start") or criteria.has("end") or criteria.get("merges", false)
		or not criteria.get("tip", "").is_empty() or not criteria.get("author", "").is_empty()
		or not criteria.get("message", "").is_empty() or not criteria.get("path", PackedByteArray()).is_empty())

func open_panel() -> void:
	dialog.popup_centered()
	refresh_viewport_count()
	if criteria.is_empty():
		_apply()

func refresh_viewport_count() -> void:
	if dialog.visible and viewport_counts.is_valid():
		var view: Dictionary = viewport_counts.call()
		visible_count.text = UI.t("Visible commits %d · Aggregate markers %d") % [view.visible_nodes, view.aggregates]

func _apply() -> void:
	var next := {}
	var begin := from_date.text.strip_edges()
	var finish := through_date.text.strip_edges()
	for field: Array in [[begin, "start"], [finish, "end"]]:
		if not field[0].is_empty():
			var value: Variant = Player.parse_date(field[0])
			if value == null:
				show_error(UI.t("Enter a valid UTC date or date and time."))
				return
			next[field[1]] = int(value) + (86399 if field[1] == "end" and field[0].trim_suffix("Z").length() == 10 else 0)
	if next.has("start") and next.has("end") and next.start > next.end:
		show_error(UI.t("Start date must precede the end date."))
		return
	var literal := path.text
	var raw: PackedByteArray
	if literal.begins_with("base64:"):
		var encoded := literal.substr(7)
		raw = Marshalls.base64_to_raw(encoded)
		if raw.is_empty() or Marshalls.raw_to_base64(raw) != encoded:
			show_error(UI.t("Enter the exact Base64 bytes of a repository-relative path."))
			return
	else:
		raw = literal.to_utf8_buffer()
	next.tip = refs.get_item_metadata(maxi(0, refs.selected))
	next.author = author.text.strip_edges()
	next.message = message.text.strip_edges()
	next.merges = merges.button_pressed
	next.path = raw
	criteria = next
	report.text = UI.t("Calculating activity…")
	requested.emit(criteria)

func show_error(problem: String) -> void:
	report.text = problem

func show_stats(data: Dictionary) -> void:
	refresh_viewport_count()
	var lines := PackedStringArray([UI.t("%d matching commits · %d contributors") % [data.rows.size(), data.contributor_count]])
	if data.has("start"):
		lines.append("%s — %s" % [Player.format_time(data.start), Player.format_time(data.end)])
	var bins: PackedInt32Array = data.activity
	if not bins.is_empty():
		var peak := 1
		for value in bins:
			peak = maxi(peak, value)
		var chunks := ""
		for value in bins:
			chunks += " ▁▂▃▄▅▆▇█"[0 if value == 0 else 1 + roundi(7.0 * value / peak)]
		lines.append("%s  %s" % [UI.t("Committer activity"), chunks])
	if not data.contributors.is_empty():
		lines.append("")
		lines.append(UI.t("Active contributors"))
		for item: Dictionary in data.contributors:
			lines.append("  %s  ·  %d" % [item.name if not item.name.is_empty() else item.email, item.count])
	if not data.paths.is_empty():
		lines.append("")
		lines.append(UI.t("Most changed paths"))
		for item: Dictionary in data.paths:
			lines.append("  %s  ·  %d" % [item.path, item.count])
	if data.unavailable_path_parents > 0:
		lines.append(UI.t("%d candidates have an unavailable first parent.") % data.unavailable_path_parents)
	if data.paths_truncated:
		lines.append(UI.t("Path counts cover a bounded set of changed paths."))
	report.text = "\n".join(lines)
