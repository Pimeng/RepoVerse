extends Window
## Switches metrics on a scope result already projected to the visible directory page.

const UI = preload("res://scripts/ui.gd")
const Text = preload("res://components/analysis_ui.gd")
const Palette = preload("res://components/code_world/palette.gd")
const METRICS := {
	"type": "File type", "changes": "Changes", "recent": "Last change", "added": "Lines added",
	"deleted": "Lines deleted", "authors": "Unique authors", "bytes": "Snapshot bytes",
	"created": "Known creation time", "files": "File count", "average": "Changes per file",
	"contributors": "Selected identities",
}
const COLD := Color("#41668d")
const WARM := Color("#ffad8f")
const ZERO := Color("#355650")
const UNKNOWN := Color("#6a6472")
const PENDING := Color("#536173")
const RANK_PAGE := 80

signal requested(commit: String, directory: PackedByteArray, offset: int, limit: int, days: int, start: int, end: int)
signal canceled
signal overlay_changed(overlay: Dictionary)
signal path_requested(commit: String, raw: PackedByteArray, is_directory: bool)
signal commit_requested(commit: String)
signal city_requested(commit: String)
signal changed

var city_context := true
var commit := ""
var directory := PackedByteArray()
var offset := 0
var page_size := 64
var metric := "type"
var days := 90
var start := 0
var end := 0
var mapping := "linear"
var selected_authors := PackedStringArray()
var committer_mode := false
var minimum := ""
var busy := false
var data := {}
var request_scope := {}
var by_author := {}
var ranking: Array = []
var rank_rows: Array = []
var rank_page := 0
var metric_choice := OptionButton.new()
var range_choice: OptionButton
var mapping_choice := OptionButton.new()
var date_row := HBoxContainer.new()
var from_date := UI.field("YYYY-MM-DD")
var through_date := UI.field("YYYY-MM-DD")
var threshold: LineEdit
var heading: Label
var scope: Label
var status: Label
var legend: Label
var details: Label
var ranks: ItemList
var authors: ItemList
var tabs := TabContainer.new()
var inspect_rank: Button
var rank_commit: Button
var rank_back: Button
var rank_next: Button
var rank_page_label: Label
var open_commit: Button
var examples := MenuButton.new()
var paths := MenuButton.new()
var identity := OptionButton.new()
var analyze: Button
var cancel: Button
var dispatch := Timer.new()

func _init() -> void:
	visible = false

func _ready() -> void:
	title = Text.t("Repository analytics")
	transient = true
	min_size = Vector2i(450, 358)
	var body := UI.column(6)
	var panel := UI.panel(UI.margin(body, 12, 10, 12, 10))
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	heading = _line(body)
	scope = _line(body)
	status = _line(body)
	var controls := UI.row(4)
	for key: String in METRICS:
		metric_choice.add_item(Text.t(METRICS[key]))
		metric_choice.set_item_metadata(metric_choice.item_count - 1, key)
	metric_choice.fit_to_longest_item = false
	metric_choice.custom_minimum_size.x = 115
	metric_choice.tooltip_text = Text.t("Analysis")
	metric_choice.item_selected.connect(_choose_metric)
	controls.add_child(metric_choice)
	range_choice = Text.range_choices()
	range_choice.select(2)
	range_choice.item_selected.connect(_choose_range)
	controls.add_child(range_choice)
	for label: String in ["Linear", "Logarithmic"]:
		mapping_choice.add_item(Text.t(label))
	mapping_choice.fit_to_longest_item = false
	mapping_choice.custom_minimum_size.x = 64
	mapping_choice.item_selected.connect(func(i: int) -> void:
		mapping = "log" if i == 1 else "linear"
		_repaint_ranks()
		changed.emit())
	controls.add_child(mapping_choice)
	controls.add_child(UI.spring())
	analyze = UI.icon_button("refresh", Text.t("Apply range"), _reload)
	cancel = UI.icon_button("close", UI.t("Cancel"), _cancel)
	controls.add_child(analyze)
	controls.add_child(cancel)
	body.add_child(controls)
	for field: LineEdit in [from_date, through_date]:
		field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field.text_submitted.connect(func(_value: String) -> void: _reload())
		date_row.add_child(field)
	date_row.add_child(UI.button(Text.t("Apply range"), _reload))
	body.add_child(date_row)
	date_row.hide()
	body.add_child(tabs)
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var metric_body := UI.column(4)
	tabs.add_child(metric_body)
	tabs.set_tab_title(0, Text.t("Analysis"))
	_line(metric_body).text = Text.t("Visible directory page · Rank by metric")
	var tools := UI.row(4)
	threshold = UI.field(Text.t("Metric minimum"))
	threshold.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	threshold.custom_minimum_size.x = 100
	threshold.text_submitted.connect(func(value: String) -> void:
		minimum = value.strip_edges()
		_repaint_ranks()
		changed.emit())
	tools.add_child(threshold)
	inspect_rank = UI.button(Text.t("Open selected path"), _open_rank)
	tools.add_child(inspect_rank)
	rank_commit = UI.icon_button("locate", Text.t("Open example commit"), _open_rank_commit)
	tools.add_child(rank_commit)
	rank_back = UI.icon_button("back", UI.t("Previous"), func() -> void:
		rank_page -= 1
		_render_rank_page())
	tools.add_child(rank_back)
	rank_page_label = UI.label("", 12, UI.MUTED)
	tools.add_child(rank_page_label)
	rank_next = UI.icon_button("forward", UI.t("Next"), func() -> void:
		rank_page += 1
		_render_rank_page())
	tools.add_child(rank_next)
	metric_body.add_child(tools)
	ranks = UI.list_box()
	ranks.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	ranks.item_selected.connect(func(_i: int) -> void:
		inspect_rank.disabled = false
		rank_commit.disabled = _rank_examples().is_empty())
	ranks.item_activated.connect(func(_i: int) -> void: _open_rank())
	metric_body.add_child(ranks)
	legend = _line(metric_body)
	var colors := HFlowContainer.new()
	for spec: Array in [[COLD, "Lower"], [WARM, "Higher"], [ZERO, "Measured zero"], [UNKNOWN, "Unknown"], [PENDING, "Pending"]]:
		var key := UI.row(4)
		var swatch := ColorRect.new()
		swatch.color = spec[0]
		swatch.custom_minimum_size = Vector2(9, 9)
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		key.add_child(swatch)
		key.add_child(UI.label(Text.t(spec[1]), 11, UI.MUTED))
		colors.add_child(key)
	metric_body.add_child(colors)
	var author_body := UI.column(4)
	tabs.add_child(author_body)
	tabs.set_tab_title(1, Text.t("Contributor activity"))
	var author_caption := _line(author_body)
	author_caption.text = Text.t("Raw Git identities · Select one or more rows to highlight their paths")
	author_caption.tooltip_text = author_caption.text + "\n" + Text.t("Author and Committer are separate Git fields.")
	identity.add_item(UI.t("Author"))
	identity.add_item(UI.t("Committer"))
	identity.item_selected.connect(func(i: int) -> void:
		committer_mode = i == 1
		selected_authors = PackedStringArray()
		_repaint()
		changed.emit())
	author_body.add_child(identity)
	authors = UI.list_box()
	authors.select_mode = ItemList.SELECT_MULTI
	authors.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	authors.multi_selected.connect(func(_i: int, _selected: bool) -> void: _select_authors())
	authors.item_activated.connect(func(_i: int) -> void: _commit_example())
	author_body.add_child(authors)
	details = _line(author_body)
	var author_tools := UI.row(5)
	open_commit = UI.button(Text.t("Open example commit"), _commit_example)
	author_tools.add_child(open_commit)
	examples.text = Text.t("Example commits")
	examples.about_to_popup.connect(_fill_examples)
	examples.get_popup().id_pressed.connect(func(i: int) -> void:
		var ids := _author_commits()
		if i >= 0 and i < ids.size():
			commit_requested.emit(ids[i]))
	author_tools.add_child(examples)
	paths.text = Text.t("Example paths")
	paths.about_to_popup.connect(_fill_paths)
	paths.get_popup().id_pressed.connect(func(i: int) -> void:
		var examples_raw := _author_paths()
		if i >= 0 and i < examples_raw.size():
			path_requested.emit(commit, examples_raw[i], false))
	author_tools.add_child(paths)
	author_tools.add_child(UI.button(Text.t("Show files"), func() -> void:
		if not city_context:
			city_requested.emit(commit)
		else:
			tabs.current_tab = 0))
	author_body.add_child(author_tools)
	close_requested.connect(close)
	window_input.connect(func(event: InputEvent) -> void:
		if event.is_action_pressed("ui_cancel"):
			set_input_as_handled()
			close())
	dispatch.one_shot = true
	dispatch.wait_time = 0.18
	dispatch.timeout.connect(_submit)
	add_child(dispatch)
	_sync()

func _line(body: VBoxContainer) -> Label:
	var label := UI.clip(UI.label("", 12, UI.MUTED))
	body.add_child(label)
	return label

func open_city(frame: Dictionary) -> void:
	if frame.is_empty():
		return
	city_context = true
	set_city_frame(frame)
	_open()
	_reload()

func open_contributors(tip: String) -> void:
	if tip.is_empty():
		return
	city_context = false
	_context(tip, PackedByteArray(), 0, 64)
	_set_metric("contributors")
	tabs.current_tab = 1
	_open()
	_reload()

func _open() -> void:
	if not visible:
		popup_centered_clamped(Vector2i(605, 470))
	else:
		grab_focus()

func close() -> void:
	hide()
	if metric == "type":
		_cancel()
	changed.emit()

func reset() -> void:
	hide()
	_cancel()
	data = {}
	request_scope = {}
	commit = ""
	directory = PackedByteArray()
	offset = 0
	days = 90
	start = 0
	end = 0
	mapping = "linear"
	mapping_choice.select(0)
	range_choice.select(2)
	date_row.hide()
	from_date.clear()
	through_date.clear()
	selected_authors = PackedStringArray()
	committer_mode = false
	identity.select(0)
	threshold.clear()
	minimum = ""
	_set_metric("type")
	heading.text = ""
	status.text = ""
	scope.text = ""
	_repaint()

func set_city_frame(frame: Dictionary) -> void:
	if city_context and not frame.is_empty():
		_context(frame.commit, frame.directory, frame.offset, frame.get("page_size", 64))

func _context(tip: String, folder: PackedByteArray, page: int, limit: int) -> void:
	if tip == commit and folder == directory and page == offset and limit == page_size:
		return
	_cancel()
	commit = tip
	directory = folder
	offset = page
	page_size = limit
	request_scope = {}
	data = {}
	heading.text = Text.t("Snapshot %s · %s") % [commit.left(12), Palette.display_path(directory)]
	heading.tooltip_text = Text.t("Snapshot %s · %s") % [commit, Palette.display_path(directory)]
	_repaint()
	_sync()
	if (metric != "type" or visible) and not commit.is_empty():
		dispatch.start()

func capture() -> Dictionary:
	if commit.is_empty() or (metric == "type" and not visible):
		return {}
	return {"commit": commit, "directory": directory, "offset": offset, "days": days, "start": start,
		"end": end, "metric": metric, "mapping": mapping, "contributors": selected_authors, "minimum": minimum,
		"panel": visible, "city": city_context, "committer": committer_mode}

func restore(state: Dictionary) -> void:
	if state.is_empty():
		_set_metric("type")
		_repaint()
		close()
		return
	city_context = state.get("city", true)
	_context(state.commit, state.get("directory", PackedByteArray()), state.get("offset", 0), page_size)
	days = state.get("days", 90)
	start = state.get("start", 0)
	end = state.get("end", 0)
	mapping = state.get("mapping", "linear")
	mapping_choice.select(1 if mapping == "log" else 0)
	for i in range_choice.item_count:
		if range_choice.get_item_metadata(i) == days:
			range_choice.select(i)
			break
	date_row.visible = days == -1
	if days == -1:
		from_date.text = Time.get_datetime_string_from_unix_time(start) + "Z"
		through_date.text = Time.get_datetime_string_from_unix_time(end) + "Z"
	selected_authors = state.get("contributors", PackedStringArray())
	committer_mode = state.get("committer", false)
	identity.select(1 if committer_mode else 0)
	minimum = state.get("minimum", "")
	threshold.text = minimum
	_set_metric(state.get("metric", "type"))
	if state.get("panel", true):
		_open()
	_reload()

func _choose_metric(index: int) -> void:
	_set_metric(metric_choice.get_item_metadata(index))
	_repaint_ranks()
	_sync()
	_reload()
	changed.emit()

func _set_metric(key: String) -> void:
	metric = key if METRICS.has(key) else "type"
	metric_choice.select(METRICS.keys().find(metric))

func _choose_range(index: int) -> void:
	date_row.visible = range_choice.get_item_metadata(index) == -1
	if not date_row.visible:
		_reload()

func _reload() -> void:
	if commit.is_empty() or (metric == "type" and tabs.current_tab == 0 and not visible):
		return
	var selection: int = range_choice.get_item_metadata(maxi(0, range_choice.selected))
	if selection == -1:
		var custom := Text.parse_range(from_date, through_date)
		if custom.is_empty():
			problem(Text.t("Use both UTC endpoints in ascending order."))
			return
		start = custom[0]
		end = custom[1]
	days = selection
	_submit()

func _query_scope() -> Dictionary:
	return {"commit": commit, "directory": directory, "offset": offset, "limit": page_size, "days": days, "start": start if days == -1 else 0,
		"end": end if days == -1 else 0}

func _submit() -> void:
	dispatch.stop()
	var desired := _query_scope()
	if commit.is_empty() or desired == request_scope:
		return
	canceled.emit()
	request_scope = desired
	busy = true
	data = {}
	set_progress(0)
	scope.text = Text.t("First-parent route · Committer time (UTC) · Merges compared to first parent")
	scope.tooltip_text = scope.text
	_repaint()
	_sync()
	requested.emit(commit, directory, offset, page_size, days, start, end)
	changed.emit()

func _cancel() -> void:
	dispatch.stop()
	canceled.emit()
	if busy:
		busy = false
		request_scope = {}
		status.text = UI.t("Canceled")
		_repaint()
	_sync()

func set_progress(percent: int) -> void:
	if busy:
		status.text = "%s %d%%" % [Text.t("Analyzing history…"), maxi(0, percent)]

func problem(message: String) -> void:
	busy = false
	request_scope = {}
	status.text = message
	status.tooltip_text = message
	_repaint()
	_sync()

func install(result: Dictionary) -> void:
	if result.get("commit") != commit or result.get("directory") != directory or result.get("offset") != offset:
		return
	busy = false
	data = result
	var coverage: Dictionary = result.get("coverage", {})
	status.text = Text.coverage(coverage)
	var tracking := Text.t("Historical activity by raw path · Renames counted at the destination")
	status.tooltip_text = Text.coverage_details(coverage) + "\n" + tracking
	scope.text = "%s — %s" % [Text.t("All available history") if coverage.get("start") == null else Text.date(coverage.start),
		Text.date(coverage.get("end"))]
	scope.tooltip_text = scope.text + "\n" + Text.t("First-parent route · Committer time (UTC) · Merges compared to first parent") + "\n" + \
		tracking
	_repaint()
	_sync()

func _sync() -> void:
	analyze.disabled = commit.is_empty() or busy
	cancel.visible = busy
	mapping_choice.disabled = metric in ["type", "recent", "created", "contributors"]
	threshold.editable = metric not in ["type", "recent", "created", "contributors"]
	inspect_rank.disabled = ranks.get_selected_items().is_empty()
	rank_commit.disabled = _rank_examples().is_empty()
	open_commit.disabled = _example_commit().is_empty()
	examples.disabled = open_commit.disabled
	paths.disabled = _author_paths().is_empty()

func _value(entry: Dictionary) -> Variant:
	if metric == "contributors":
		if selected_authors.is_empty():
			return null
		var present: Variant = entry.get("committer_ids" if committer_mode else "contributor_ids", [])
		var matches := 0
		for id: String in selected_authors:
			if id in present:
				matches += 1
		return null if matches == 0 and entry.get("identities_limited", false) else matches
	var value: Variant = entry.get(metric)
	return value if value is int or value is float else null

func _repaint() -> void:
	_repaint_ranks()
	_repaint_authors()

func _repaint_ranks() -> void:
	var base := {"commit": commit, "directory": directory, "offset": offset, "colors": {}, "metric": metric,
		"enabled": metric != "type", "pending": busy, "pending_color": PENDING, "unknown_color": UNKNOWN}
	var ranked: Array = []
	var low := INF
	var high := -INF
	var min_value := -INF
	if metric not in ["type", "recent", "created", "contributors"] and minimum.is_valid_float() and is_finite(minimum.to_float()):
		min_value = minimum.to_float()
	for entry: Dictionary in data.get("entries", []):
		var value: Variant = _value(entry)
		if value != null:
			low = minf(float(value), low)
			high = maxf(float(value), high)
		if min_value == -INF or (value != null and float(value) >= min_value):
			ranked.append({"entry": entry, "value": value})
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.value == null:
			return false
		return b.value == null or a.value > b.value)
	var summary_values: Array = [null, null] if low == INF else [low, high]
	for record: Dictionary in ranked:
		var color := _tint(record.value, summary_values)
		base.colors[Palette.key(record.entry.path)] = color
		record["color"] = color
	rank_rows = ranked
	rank_page = 0
	_render_rank_page()
	base["filter"] = min_value != -INF
	overlay_changed.emit(base if city_context else {})
	var scale := Text.t("Logarithmic") if _log() else Text.t("Linear")
	var range_text := "%s — %s" % [_display_value(summary_values[0]), _display_value(summary_values[1])]
	legend.text = "%s · %s · %s / %s / %s" % [scale, range_text, Text.t("Measured zero"), Text.t("Unknown"), Text.t("Pending")]
	if ranked.is_empty():
		legend.text = Text.t("Pending" if busy else "No matching entries on this page")
	legend.tooltip_text = legend.text + "\n" + Text.t("Color uses page minimum and maximum with no outlier clipping.")
	if not data.get("coverage", {}).get("complete", true):
		legend.tooltip_text += "\n" + Text.t("Partial counts describe the history scanned so far.")

func _render_rank_page() -> void:
	ranks.clear()
	ranking = []
	var pages := maxi(1, ceili(float(rank_rows.size()) / RANK_PAGE))
	rank_page = clampi(rank_page, 0, pages - 1)
	for index in range(rank_page * RANK_PAGE, mini(rank_rows.size(), (rank_page + 1) * RANK_PAGE)):
		var record: Dictionary = rank_rows[index]
		var entry: Dictionary = record.entry
		var label := "%s   %s" % [_display_value(record.value), Palette.display_path(entry.path)]
		ranks.add_item(label, UI.icon("folder" if entry.directory else "file"))
		ranks.set_item_tooltip(ranks.item_count - 1, label)
		if metric != "type":
			ranks.set_item_custom_fg_color(ranks.item_count - 1, record.color.lightened(0.26))
		ranking.append(entry)
	rank_page_label.text = "%d/%d" % [rank_page + 1, pages]
	rank_page_label.visible = pages > 1
	rank_back.visible = pages > 1
	rank_back.disabled = rank_page == 0
	rank_next.visible = pages > 1
	rank_next.disabled = rank_page + 1 >= pages
	inspect_rank.disabled = true
	rank_commit.disabled = true

func _display_value(value: Variant) -> String:
	if metric == "type":
		return ""
	if value == null:
		return Text.t("Unknown")
	if metric in ["recent", "created"]:
		return Text.date(value)
	if metric == "bytes":
		return Text.bytes(value)
	if metric == "average":
		return "%.2f" % float(value)
	return str(int(value))

func _log() -> bool:
	return mapping == "log" and metric not in ["type", "recent", "created", "contributors"]

func _tint(value: Variant, bounds: Array) -> Color:
	if value == null:
		return UNKNOWN
	if value == 0 and metric not in ["recent", "created"]:
		return ZERO
	var low: float = bounds[0]
	var high: float = bounds[1]
	var point := float(value)
	if _log():
		low = log(1.0 + maxf(0, low))
		high = log(1.0 + maxf(0, high))
		point = log(1.0 + maxf(0, point))
	return COLD.lerp(WARM, clampf((point - low) / (high - low), 0, 1) if high > low else 0.5)

func _repaint_authors() -> void:
	authors.clear()
	by_author.clear()
	var records: Array = data.get("committers" if committer_mode else "contributors", [])
	for record: Dictionary in records:
		var id: String = record.id
		by_author[id] = record
		var label := "%s <%s>   ·   %s" % [record.get("name", ""), record.get("email", ""),
			Text.t("%d commits · %d files · +%s −%s") % [record.get("commits", 0), record.get("files", 0),
				Text.count(record.get("added")), Text.count(record.get("deleted"))]]
		authors.add_item(label)
		var slot := authors.item_count - 1
		authors.set_item_tooltip(slot, label)
		authors.set_item_metadata(slot, id)
		if id in selected_authors:
			authors.select(slot, false)
	var total: int = data.get("committer_count" if committer_mode else "author_count", 0)
	if total > records.size():
		details.text = Text.t("Identity list capped · %d / %d") % [records.size(), total]
	else:
		details.text = Text.t("Author and Committer are separate Git fields.") if not by_author.is_empty() else \
			Text.t("Pending" if busy else "No contributors in range")
	open_commit.disabled = _example_commit().is_empty()
	examples.disabled = open_commit.disabled
	paths.disabled = _author_paths().is_empty()

func _select_authors() -> void:
	selected_authors = PackedStringArray()
	for i in authors.get_selected_items():
		selected_authors.append(authors.get_item_metadata(i))
	if not selected_authors.is_empty():
		_set_metric("contributors")
	_repaint_ranks()
	_sync()
	changed.emit()

func _example_commit() -> String:
	var ids := _author_commits()
	return ids[0] if not ids.is_empty() else ""

func _author_commits() -> PackedStringArray:
	var ids := PackedStringArray()
	for id: String in selected_authors:
		var record: Dictionary = by_author.get(id, {})
		for example: String in record.get("examples", []):
			if not ids.has(example):
				ids.append(example)
	return ids

func _author_paths() -> Array[PackedByteArray]:
	var result: Array[PackedByteArray] = []
	var seen := {}
	for id: String in selected_authors:
		var record: Dictionary = by_author.get(id, {})
		for raw: PackedByteArray in record.get("paths", []):
			var key := Palette.key(raw)
			if not seen.has(key):
				seen[key] = true
				result.append(raw)
	return result

func _fill_examples() -> void:
	var menu := examples.get_popup()
	menu.clear()
	for id: String in _author_commits():
		menu.add_item(id)

func _fill_paths() -> void:
	var menu := paths.get_popup()
	menu.clear()
	for raw: PackedByteArray in _author_paths():
		menu.add_item(Palette.display_path(raw))

func _commit_example() -> void:
	var id := _example_commit()
	if not id.is_empty():
		commit_requested.emit(id)

func _open_rank() -> void:
	var selected := ranks.get_selected_items()
	if selected.is_empty():
		return
	var row: Dictionary = ranking[selected[0]]
	path_requested.emit(commit, row.path, row.directory)

func _rank_examples() -> PackedStringArray:
	var selected := ranks.get_selected_items()
	if selected.is_empty() or selected[0] >= ranking.size():
		return PackedStringArray()
	return ranking[selected[0]].get("commits", PackedStringArray())

func _open_rank_commit() -> void:
	var ids := _rank_examples()
	if not ids.is_empty():
		commit_requested.emit(ids[0])
