extends VBoxContainer

const UI = preload("res://scripts/ui.gd")
const Player = preload("res://components/spatial/player.gd")
signal query(text: String, tip: String, offset: int, criteria: Dictionary)
signal invalidated
signal commit_picked(id: String)
signal commit_activated(id: String)
signal workspace_requested(ids: Array)

var search: LineEdit
var reference: OptionButton
var list: ItemList
var previous: Button
var next: Button
var paging: Label
var entries: Array = []
var offset := 0
var selected := ""
var idle: Timer
var extra: GridContainer
var fields := {}
var merges: CheckButton
var scope: Label
var criteria := {}
var covered := 0
var complete := false

func _ready() -> void:
	add_theme_constant_override("separation", 10)
	var filters := UI.row()
	search = UI.field(UI.t("Hash, message or identity"))
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filters.add_child(search)
	reference = OptionButton.new()
	reference.fit_to_longest_item = false
	reference.custom_minimum_size.x = 150
	filters.add_child(reference)
	var filter_button := UI.button(UI.t("Filters"), func() -> void: extra.visible = not extra.visible)
	filter_button.toggle_mode = true
	filters.add_child(filter_button)
	add_child(filters)
	extra = GridContainer.new()
	extra.columns = 2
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
	add_child(extra)
	extra.hide()
	scope = UI.clip(UI.label("", 12, UI.MUTED))
	add_child(scope)
	list = UI.list_box()
	list.select_mode = ItemList.SELECT_MULTI
	list.multi_selected.connect(func(index: int, active: bool) -> void:
		if active:
			commit_picked.emit(entries[index].id))
	list.item_activated.connect(func(index: int) -> void: commit_activated.emit(entries[index].id))
	add_child(list)
	var footer := UI.row()
	paging = UI.label(UI.t("Search loaded history"), 12, UI.MUTED)
	footer.add_child(paging)
	footer.add_child(UI.spring())
	footer.add_child(UI.button(UI.t("Add to workspace…"), func() -> void:
		var ids: Array = []
		for index in list.get_selected_items():
			ids.append(entries[index].id)
		if not ids.is_empty():
			workspace_requested.emit(ids)))
	previous = UI.button(UI.t("Previous"), func() -> void: offset = maxi(0, offset - 200); run())
	next = UI.button(UI.t("Next"), func() -> void: offset += 200; run())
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
	search.clear()
	selected = ""
	for field: LineEdit in fields.values():
		field.clear()
	merges.set_pressed_no_signal(false)
	criteria.clear()
	list.clear()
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

func _reset_filters() -> void:
	for field: LineEdit in fields.values():
		field.clear()
	merges.set_pressed_no_signal(false)
	reference.select(0)
	_edit()

func _edit() -> void:
	offset = 0
	entries = []
	list.clear()
	previous.disabled = true
	next.disabled = true
	paging.text = UI.t("Searching…")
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
	list.clear()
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
				paging.text = UI.t("Enter a valid UTC date or date and time.")
				return
			criteria[key] = int(date_value) + (86399 if key == "end" and term.length() == 10 else 0)
		else:
			criteria[key] = term
	if criteria.has("start") and criteria.has("end") and criteria.start > criteria.end:
		paging.text = UI.t("Start date must precede the end date.")
		return
	list.clear()
	entries = []
	paging.text = UI.t("Opening history…")
	previous.disabled = true
	next.disabled = true
	query.emit(search.text.strip_edges(), reference.get_item_metadata(reference.selected), offset, criteria)

func focus_search() -> void:
	search.grab_focus()
	search.select_all()

func set_selection(id: String) -> void:
	selected = id
	for i in entries.size():
		if entries[i].id == id:
			if not list.is_selected(i):
				list.select(i)
			list.ensure_current_is_visible()
			return
	list.deselect_all()

func show_results(data: Dictionary) -> void:
	entries = data.entries
	list.clear()
	for item: Dictionary in entries:
		var caption := "%s    %s    %s" % [item.id.left(8), item.title, item.author]
		list.add_item(caption)
		list.set_item_tooltip(list.item_count - 1, "%s\n%s\n%s" % [item.id, item.title, UI.date(item.when)])
	set_scope(data.get("covered", covered), data.get("complete", complete))
	paging.text = UI.t("No matching commits") if entries.is_empty() else "%d–%d" % [1 + offset, offset + entries.size()]
	previous.disabled = offset == 0
	next.disabled = not data.more
	if not selected.is_empty():
		set_selection(selected)
