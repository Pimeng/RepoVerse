extends VBoxContainer

const UI = preload("res://scripts/ui.gd")
const Player = preload("res://components/spatial/player.gd")
const AnalysisText = preload("res://components/analysis_ui.gd")
signal query(text: String, tip: String, offset: int, criteria: Dictionary)
signal invalidated
signal commit_picked(id: String)
signal commit_activated(id: String)
signal workspace_requested(ids: Array)
signal contributors_requested(commit: String)

var search: LineEdit
var reference: OptionButton
var list: Tree
var rows := {}
var empty: Label
var add_selected: Button
var previous: Button
var next: Button
var paging: Label
var entries: Array = []
var offset := 0
var selected := ""
var idle: Timer
var extra: GridContainer
var extra_card: PanelContainer
var fields := {}
var merges: CheckButton
var scope: Label
var criteria := {}
var covered := 0
var complete := false

func _ready() -> void:
	add_theme_constant_override("separation", 10)
	var filters := UI.row()
	search = UI.search_field(UI.t("Hash, message or identity"))
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filters.add_child(search)
	reference = OptionButton.new()
	reference.fit_to_longest_item = false
	reference.custom_minimum_size.x = 136
	filters.add_child(reference)
	var filter_button := UI.icon_button("filter", UI.t("Filters"), func() -> void:
		extra_card.visible = not extra_card.visible
		if extra_card.visible:
			UI.reveal(extra_card))
	filter_button.toggle_mode = true
	filters.add_child(filter_button)
	filters.add_child(UI.icon_button("list", AnalysisText.t("Contributor activity"), func() -> void:
		contributors_requested.emit(selected)))
	add_child(filters)
	extra = GridContainer.new()
	extra.columns = 2
	extra.add_theme_constant_override("h_separation", 12)
	extra.add_theme_constant_override("v_separation", 8)
	for pair: Array in [["author", "Author"], ["committer", "Committer"], ["message", "Commit message"],
			["start", "From UTC"], ["end", "Through UTC"]]:
		extra.add_child(UI.label(UI.t(pair[1]), 12, UI.MUTED))
		var field := UI.field("YYYY-MM-DD" if pair[0] in ["start", "end"] else UI.t("Contains"))
		field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field.text_changed.connect(func(_text: String) -> void: _edit())
		fields[pair[0]] = field
		extra.add_child(field)
	merges = CheckButton.new()
	merges.text = UI.t("Merges only")
	merges.toggled.connect(func(_active: bool) -> void: _edit())
	extra.add_child(merges)
	extra.add_child(UI.button(UI.t("Reset filters"), _reset_filters))
	extra_card = PanelContainer.new()
	extra_card.theme_type_variation = &"CardPanel"
	extra_card.add_child(extra)
	add_child(extra_card)
	extra_card.hide()
	scope = UI.clip(UI.label("", 12, UI.QUIET))
	add_child(scope)
	list = Tree.new()
	list.hide_root = true
	list.hide_folding = true
	list.select_mode = Tree.SELECT_MULTI
	list.columns = 4
	list.column_titles_visible = true
	for i in list.columns:
		list.set_column_clip_content(i, true)
		list.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		list.set_column_title(i, UI.t(["Subject", "Author", "Date", "Commit"][i]))
	list.set_column_expand_ratio(0, 5)
	list.set_column_expand(1, false)
	list.set_column_custom_minimum_width(1, 156)
	list.set_column_expand(2, false)
	list.set_column_custom_minimum_width(2, 102)
	list.set_column_expand(3, false)
	list.set_column_custom_minimum_width(3, 86)
	list.multi_selected.connect(func(item: TreeItem, _column: int, active: bool) -> void:
		_tint_row(item, active)
		add_selected.disabled = list.get_next_selected(null) == null
		if active:
			commit_picked.emit(item.get_metadata(0)))
	list.item_activated.connect(func() -> void:
		if list.get_selected():
			commit_activated.emit(list.get_selected().get_metadata(0)))
	var stage := Control.new()
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(stage)
	stage.add_child(list)
	list.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	empty = UI.wrap(UI.label("", 15, UI.MUTED))
	empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(empty)
	empty.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	empty.offset_left = 16
	empty.offset_right = -16
	var footer := UI.row()
	paging = UI.clip(UI.label("", 12, UI.MUTED))
	paging.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(paging)
	add_selected = UI.button(UI.t("Add to workspace…"), func() -> void:
		var ids: Array = []
		var item := list.get_next_selected(null)
		while item:
			ids.append(item.get_metadata(0))
			item = list.get_next_selected(item)
		if not ids.is_empty():
			workspace_requested.emit(ids))
	footer.add_child(add_selected)
	previous = UI.icon_button("back", UI.t("Previous"), func() -> void: offset = maxi(0, offset - 200); run())
	next = UI.icon_button("forward", UI.t("Next"), func() -> void: offset += 200; run())
	footer.add_child(previous)
	footer.add_child(next)
	add_child(footer)
	idle = Timer.new()
	idle.one_shot = true
	idle.wait_time = 0.24
	idle.timeout.connect(run)
	add_child(idle)
	search.text_changed.connect(func(_text: String) -> void: _edit())
	search.text_submitted.connect(func(_text: String) -> void: idle.stop(); run())
	reference.item_selected.connect(func(_index: int) -> void: offset = 0; run())
	reset([])

func reset(refs: Array) -> void:
	idle.stop()
	offset = 0
	entries.clear()
	# Reset fields silently so closing or switching a repository cannot debounce a new query.
	search.text = ""
	selected = ""
	for field: LineEdit in fields.values():
		field.text = ""
	merges.set_pressed_no_signal(false)
	criteria.clear()
	_clear_results()
	reference.clear()
	reference.add_item(UI.t("All references"))
	reference.set_item_metadata(0, "")
	for ref: Dictionary in refs:
		if not ref.target.is_empty():
			reference.add_item(ref.name)
			reference.set_item_metadata(reference.item_count - 1, ref.target)
	reference.select(0)
	previous.disabled = true
	next.disabled = true
	set_scope(0, false)

func set_scope(count: int, full: bool) -> void:
	covered = count
	complete = full
	scope.text = (UI.t("Full snapshot · %d commits") if full else UI.t("Partial snapshot · %d commits searched")) % count
	scope.tooltip_text = scope.text

func _clear_results(message := "", tint := UI.MUTED) -> void:
	rows.clear()
	list.clear()
	add_selected.disabled = true
	empty.text = message
	empty.visible = not message.is_empty()
	empty.add_theme_color_override("font_color", tint)
	paging.text = ""

func show_problem(message: String) -> void:
	_clear_results(message, UI.RED)

func _reset_filters() -> void:
	for field: LineEdit in fields.values():
		field.clear()
	merges.set_pressed_no_signal(false)
	reference.select(0)
	_edit()

func _edit() -> void:
	offset = 0
	entries = []
	_clear_results(UI.t("Searching…"))
	previous.disabled = true
	next.disabled = true
	invalidated.emit()
	idle.start()

func result_row(id: String) -> int:
	for entry: Dictionary in entries:
		if entry.id == id:
			return entry.get("row", -1)
	return -1

func capture() -> Dictionary:
	var terms := {}
	for key: String in fields:
		terms[key] = fields[key].text
	return {"text": search.text, "tip": reference.get_item_metadata(maxi(0, reference.selected)), "terms": terms,
		"merges": merges.button_pressed, "offset": offset}

func restore(state: Dictionary) -> void:
	if state == capture():
		return
	idle.stop()
	invalidated.emit()
	entries = []
	_clear_results()
	search.text = state.text
	offset = state.offset
	for key: String in fields:
		fields[key].text = state.terms.get(key, "")
	merges.set_pressed_no_signal(state.merges)
	reference.select(0)
	for i in reference.item_count:
		if reference.get_item_metadata(i) == state.tip:
			reference.select(i)
			break

func run() -> void:
	idle.stop()
	invalidated.emit()
	criteria = {"merges": merges.button_pressed}
	for key: String in fields:
		var term: String = fields[key].text.strip_edges()
		if term.is_empty():
			continue
		if key in ["start", "end"]:
			var date_value: Variant = Player.parse_date(term)
			if date_value == null:
				show_problem(UI.t("Enter a valid UTC date or date and time."))
				return
			criteria[key] = int(date_value) + (86399 if key == "end" and term.length() == 10 else 0)
		else:
			criteria[key] = term
	if criteria.has("start") and criteria.has("end") and criteria.start > criteria.end:
		show_problem(UI.t("Start date must precede the end date."))
		return
	_clear_results(UI.t("Opening history…"))
	entries = []
	previous.disabled = true
	next.disabled = true
	query.emit(search.text.strip_edges(), reference.get_item_metadata(reference.selected), offset, criteria)

func focus_search() -> void:
	search.grab_focus()
	search.select_all()

func set_selection(id: String) -> void:
	selected = id
	var item: TreeItem = rows.get(id)
	if not item:
		_clear_selection()
		add_selected.disabled = true
		return
	var selected_any := false
	for column in list.columns:
		if item.is_selected(column):
			selected_any = true
			break
	if not selected_any:
		_clear_selection()
		item.select(0)
		_tint_row(item, true)
	list.scroll_to_item(item)
	add_selected.disabled = false

func _clear_selection() -> void:
	var item := list.get_next_selected(null)
	while item:
		_tint_row(item, false)
		item = list.get_next_selected(item)
	list.deselect_all()

func _tint_row(item: TreeItem, active: bool) -> void:
	# Follow native multi-selection without moving its cursor or clearing other rows.
	for column in list.columns:
		if active:
			item.set_custom_bg_color(column, UI.SELECTED)
		else:
			item.clear_custom_bg_color(column)

func show_results(data: Dictionary) -> void:
	entries = data.entries
	_clear_results(UI.t("No matching commits") if entries.is_empty() else "")
	var root := list.create_item()
	var mono := UI.font(true)
	var hash_tint := UI.BLUE.lerp(UI.MUTED, 0.45)
	for item: Dictionary in entries:
		var row := list.create_item(root)
		rows[item.id] = row
		row.set_metadata(0, item.id)
		row.set_text(0, item.title)
		row.set_text(1, item.author)
		row.set_text(2, UI.date(item.when).left(10))
		row.set_text(3, item.id.left(8))
		row.set_custom_color(1, UI.MUTED)
		row.set_custom_color(2, UI.QUIET)
		row.set_custom_font(2, mono)
		row.set_custom_font_size(2, 12)
		row.set_custom_color(3, hash_tint)
		row.set_custom_font(3, mono)
		row.set_custom_font_size(3, 12)
		var tooltip := "%s\n%s\n%s · %s" % [item.title, item.id, item.author, UI.date(item.when)]
		for i in list.columns:
			row.set_tooltip_text(i, tooltip)
	set_scope(data.get("covered", covered), data.get("complete", complete))
	paging.text = "" if entries.is_empty() else "%d–%d" % [1 + offset, offset + entries.size()]
	previous.disabled = offset == 0
	next.disabled = not data.more
	if not selected.is_empty():
		set_selection(selected)
