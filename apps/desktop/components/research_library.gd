extends Node
## The library persists in the same repository-scoped file as spatial workbenches.

const UI = preload("res://scripts/ui.gd")
const State = preload("res://components/research_state.gd")
const Workspace = preload("res://components/spatial/workspace_model.gd")
const WORDS := {
	"Research library": "研究记录库", "Recent exploration": "最近探索", "Bookmarks": "书签",
	"Research notes": "研究笔记", "Saved analyses": "已保存分析", "Research workbenches": "研究工作台",
	"Search research records": "搜索研究记录", "Add bookmark": "新建书签", "New note": "新建笔记",
	"Save analysis": "保存分析", "Open record": "打开记录", "Edit record": "编辑记录", "Delete record": "删除记录",
	"Import…": "导入…", "Export…": "导出…", "Close": "关闭", "Save": "保存", "Title": "标题",
	"Category": "分类", "Tags separated by commas": "用逗号分隔标签", "Plain text or Markdown": "纯文本或 Markdown",
	"Observation links": "观察关联", "Link": "关联", "Remove link": "移除关联",
	"No records match the current view.": "没有符合当前视图的记录。", "Unnamed place": "未命名位置",
	"Local workspace file could not be read.": "无法读取本地工作区文件。",
	"Record saved.": "已保存记录。", "Record deleted.": "已删除记录。",
	"Delete this research record?": "删除此研究记录？", "Current commit": "当前提交",
	"Current historical file": "当前历史文件", "Current workbench": "当前工作台",
	"Missing commits in the selected repository": "所选仓库中缺少的提交",
	"Checking referenced commits…": "正在检查引用的提交…", "Select a local Git repository for this study.": "为此研究选择一个本地 Git 仓库。",
	"Select local repository…": "选择本地仓库…", "Research import preview": "研究导入预览",
	"Research export preview": "研究导出预览", "Select export destination…": "选择导出位置…",
	"Open research exchange…": "打开研究交换文件…", "This study uses a different Git object format.": "此研究使用另一种 Git 对象格式。",
	"Import as new records": "导入为新记录", "Study imported. Existing records were kept.": "已导入研究并保留现有记录。",
	"Research exchange exported.": "已导出研究交换文件。",
	"Bookmark targets, raw Git paths, note text, workbench edits, and analysis settings can be shared.": "可分享书签目标、Git 原始路径、笔记文字、工作台编辑与分析设置。",
	"Source code, patches, repository URLs, and local paths are excluded.": "交换文件省略源码、补丁、仓库网址与本地路径。",
	"%d bookmarks · %d notes · %d analyses · %d workbenches": "%d 个书签 · %d 条笔记 · %d 项分析 · %d 个工作台",
	"%d of %d commits unavailable": "%d / %d 个提交不可用", "And %d additional commits": "另有 %d 个提交",
	"Selected repository": "所选仓库", "All referenced commits available.": "所有引用的提交均可读取。",
	"Unavailable records remain in the library.": "暂时不可访问的记录会保留在库中。",
	"A folder may hold up to six workbenches.": "每个仓库最多保存六个工作台。",
}

enum { BOOKMARKS, NOTES, RECENT, WORKBENCHES, ANALYSES }
const RECORD_KEYS := {BOOKMARKS: "bookmarks", NOTES: "notes", ANALYSES: "analyses"}
const TYPE_NAMES := ["Bookmarks", "Research notes", "Recent exploration", "Research workbenches", "Saved analyses"]
const BATCH := 512

var app
var codec := ResearchCodec.new()
var data := {}
var storage_error := ""
var library := AcceptDialog.new()
var category := OptionButton.new()
var search: LineEdit
var entries: ItemList
var details := TextEdit.new()
var status: Label
var open_record: Button
var edit_record: Button
var delete_record: Button
var add_bookmark: Button
var add_note: Button
var save_analysis: Button
var file_picker := FileDialog.new()
var preview := ConfirmationDialog.new()
var preview_text := TextEdit.new()
var preview_target: Button
var repo_picker := FileDialog.new()
var pending_import := {}
var pending_export := {}
var selecting_repository := false
var checking := false
var probe_id := 0
var probe_ids := PackedStringArray()
var probe_offset := 0
var probe_missing := PackedStringArray()
var probe_action: Callable


static func label(value: String) -> String:
	if TranslationServer.get_locale().begins_with("zh"):
		return WORDS.get(value, UI.t(value))
	return value


func _ready() -> void:
	library.title = label("Research library")
	library.ok_button_text = label("Close")
	library.min_size = Vector2i(470, 360)
	var content := UI.column(8)
	var options := UI.row(6)
	for type: String in TYPE_NAMES:
		category.add_item(label(type))
	category.item_selected.connect(func(_index: int) -> void: _render())
	options.add_child(category)
	search = UI.search_field(label("Search research records"))
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(_value: String) -> void: _render())
	options.add_child(search)
	content.add_child(options)
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	entries = UI.list_box()
	entries.custom_minimum_size.x = 128
	entries.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	entries.item_selected.connect(func(_index: int) -> void: _selection_changed())
	entries.item_activated.connect(func(_index: int) -> void: _open_record())
	split.add_child(entries)
	details.editable = false
	details.custom_minimum_size.x = 150
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	details.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	split.add_child(details)
	content.add_child(split)
	var actions := HFlowContainer.new()
	add_bookmark = _button("Add bookmark", func() -> void: _create(BOOKMARKS))
	add_note = _button("New note", func() -> void: _create(NOTES))
	save_analysis = _button("Save analysis", func() -> void: _create(ANALYSES))
	open_record = _button("Open record", _open_record)
	edit_record = _button("Edit record", _edit_record)
	delete_record = _button("Delete record", _delete_record)
	for button: Button in [add_bookmark, add_note, save_analysis, open_record, edit_record, delete_record,
			_button("Import…", open_import), _button("Export…", _open_export)]:
		actions.add_child(button)
	content.add_child(actions)
	status = UI.wrap(UI.label("", 12, UI.MUTED))
	content.add_child(status)
	library.add_child(content)
	add_child(library)
	file_picker.access = FileDialog.ACCESS_FILESYSTEM
	file_picker.add_filter("*.repoview", "RepoVerse")
	file_picker.file_selected.connect(_file_selected)
	add_child(file_picker)
	repo_picker.access = FileDialog.ACCESS_FILESYSTEM
	repo_picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	repo_picker.title = label("Select local repository…")
	repo_picker.dir_selected.connect(func(path: String) -> void:
		selecting_repository = true
		app.open_repository(path))
	add_child(repo_picker)
	var preview_body := UI.column(8)
	preview_text.editable = false
	preview_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	preview_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_body.add_child(preview_text)
	preview_target = _button("Select local repository…", _select_target)
	preview_body.add_child(preview_target)
	preview.min_size = Vector2i(450, 340)
	preview.add_child(preview_body)
	preview.confirmed.connect(_confirmed)
	preview.canceled.connect(func() -> void: _stop_probe())
	add_child(preview)


func reset() -> void:
	_stop_probe()
	library.hide()
	file_picker.hide()
	repo_picker.hide()
	preview.hide()
	data = {}
	storage_error = ""
	pending_export = {}
	if not selecting_repository:
		pending_import = {}


func bind_repository(session: Dictionary) -> void:
	var empty := {"format": "repoverse-research", "schema_version": 1, "object_format": session.format,
		"anchor": session.head, "bookmarks": [], "notes": [], "analyses": [], "workbenches": []}
	data = empty
	var saved: Dictionary = app.spatial.workspace.research_state()
	if saved.error != OK:
		storage_error = label("Local workspace file could not be read.")
	elif not saved.data.is_empty():
		var normalized := _normalize(saved.data)
		if normalized.ok:
			data = normalized.data
		else:
			storage_error = normalized.error
	else:
		_migrate_file_saves()
	if selecting_repository:
		selecting_repository = false
		call_deferred("_show_import")


func _migrate_file_saves() -> void:
	# Workspaces before this version omitted research. Preserve any historical
	# file entries from the previous Code World research menu as bookmarks.
	for entry: Dictionary in app.code_world.records:
		if data.bookmarks.size() == 256:
			break
		if not Workspace.valid_id(entry.commit) or entry.commit.length() != (40 if data.object_format == "sha1" else 64):
			continue
		var title: String = entry.display.strip_edges().left(96)
		var path := Marshalls.raw_to_base64(entry.path)
		data.bookmarks.append(_file_bookmark(entry.commit, path, title, ("%s\n%s" % [entry.commit, path]).sha256_text()))
	var migrated := _normalize(data)
	if migrated.ok:
		data = migrated.data
	else:
		data.bookmarks.clear()


func show_library() -> void:
	if app.session.is_empty():
		open_import()
		return
	app.spatial.world.release_flight()
	app.code_world.city.scene.camera.leave_flight_capture()
	_render()
	_status(storage_error)
	library.popup_centered(Vector2i(675, 470))
	search.grab_focus()


func save_file_entry(commit: String, raw: PackedByteArray, name: String) -> bool:
	if data.is_empty() or not storage_error.is_empty():
		return false
	var path := Marshalls.raw_to_base64(raw)
	var id := ("%s\n%s" % [commit, path]).sha256_text()
	for record: Dictionary in data.bookmarks:
		if record.id == id:
			return true
	var staged := data.duplicate(true)
	staged.bookmarks.append(_file_bookmark(commit, path, name.strip_edges().left(96), id))
	return _save(staged)


func _file_bookmark(commit: String, path: String, name: String, id: String) -> Dictionary:
	var directory := State.raw(path)
	var divider := directory.rfind(47)
	directory = directory.slice(0, divider) if divider >= 0 else PackedByteArray()
	return {"id": id, "title": name if not name.is_empty() else commit.left(12), "category": label("Current historical file"),
		"state": {"commit": commit, "view": app.CODE_VIEW, "file": {"commit": commit, "path": path},
			"code": {"commit": commit, "directory": Marshalls.raw_to_base64(directory), "selected": path}}}


func _button(text: String, action: Callable) -> Button:
	return UI.button(label(text), action)


func _status(text: String) -> void:
	status.text = text
	status.visible = not text.is_empty()
	if not library.visible and not text.is_empty():
		app._notice(text, UI.MUTED)


func _normalize(document: Dictionary) -> Dictionary:
	return codec.normalize(JSON.stringify(document, "", true, true))


func _save(staged: Dictionary, workbenches := {}) -> bool:
	if not storage_error.is_empty():
		_status(storage_error)
		return false
	var normalized := _normalize(staged)
	if not normalized.ok:
		_status(normalized.error)
		return false
	var error: int = app.spatial.workspace.save_research_state(normalized.data, workbenches, not app.nonpersistent)
	if error != OK:
		_status(label("A folder may hold up to six workbenches.") if error == ERR_PARAMETER_RANGE_ERROR else error_string(error))
		return false
	data = normalized.data
	_render()
	return true


func _put(record: Dictionary, type: int) -> bool:
	var staged := data.duplicate(true)
	var records: Array = staged[RECORD_KEYS[type]]
	for i: int in records.size():
		if records[i].id == record.id:
			records[i] = record
			return _save(staged)
	records.append(record)
	return _save(staged)


func _entry(type: int, name: String, value: Variant, search_text := "") -> void:
	var term := search.text.strip_edges().to_lower()
	if term.is_empty() or ("%s %s" % [name, search_text]).to_lower().contains(term):
		var row := entries.add_item(name)
		entries.set_item_metadata(row, {"type": type, "data": value})


func _render() -> void:
	entries.clear()
	var type := category.selected
	match type:
		RECENT:
			for index: int in range(app.journal.places.size() - 1, -1, -1):
				var place: Dictionary = app.journal.places[index]
				_entry(RECENT, "%s · %s" % [place.label, place.state.selection.left(12)], index, place.state.selection)
		WORKBENCHES:
			if not data.is_empty():
				for name: String in app.spatial.workspace.workspace_names():
					_entry(WORKBENCHES, name, name)
		_:
			for record: Dictionary in data.get(RECORD_KEYS[type], []):
				var keywords: String = record.get("category", "") + " " + record.get("body", "")
				keywords += " " + ", ".join(PackedStringArray(record.get("tags", [])))
				_entry(type, record.title, record, keywords)
	if entries.item_count > 0:
		entries.select(0)
	_selection_changed()


func _selected() -> Dictionary:
	var rows := entries.get_selected_items()
	return {} if rows.is_empty() else entries.get_item_metadata(rows[0])


func _selection_changed() -> void:
	var current := _selected()
	var type: int = current.get("type", -1)
	var editable := RECORD_KEYS.has(type) and storage_error.is_empty()
	open_record.disabled = current.is_empty()
	edit_record.disabled = not editable
	delete_record.disabled = not editable
	var ready: bool = not data.is_empty() and not app.selected.is_empty() and storage_error.is_empty()
	add_bookmark.disabled = not ready
	add_note.disabled = not ready
	save_analysis.disabled = not ready or _current_analysis().is_empty()
	if current.is_empty():
		details.text = label("No records match the current view.")
		return
	var record: Variant = current.data
	match type:
		BOOKMARKS:
			details.text = "%s\n%s\n%s" % [record.title, record.category, _position(record.state)]
		NOTES:
			var lines := PackedStringArray([record.title, ", ".join(PackedStringArray(record.tags)), record.body,
				"", Time.get_datetime_string_from_unix_time(record.modified) + " UTC", "", label("Observation links")])
			for link: Dictionary in record.links:
				lines.append(_link_name(link))
			details.text = "\n".join(lines)
		ANALYSES:
			details.text = "%s\n%s\n%s" % [record.title, record.state.metric, record.state.commit]
		WORKBENCHES:
			var space: Dictionary = app.spatial.workspace.named_workbench(record)
			details.text = "%s\n%d %s" % [record, space.members.size(), UI.t("Commit")]
		RECENT:
			var place: Dictionary = app.journal.places[record]
			details.text = "%s\n%s" % [place.label, _position({"commit": place.state.selection, "view": place.state.view})]


func _position(state: Dictionary) -> String:
	var file := State.file_link(state)
	var result: String = UI.t(app.VIEWS[state.view]) + " · " + state.commit
	if not file.is_empty():
		result += "\n" + app.bridge.workspace_path_label(State.raw(file.path))
	return result


func _current_analysis() -> Dictionary:
	return State.analysis(app.historical_tools.analytics.capture()) if "historical_tools" in app else {}


func _create(type: int) -> void:
	var title: String = label("Unnamed place") + " · " + app.selected.left(9)
	var id := _id()
	var record := {"id": id, "title": title}
	match type:
		BOOKMARKS:
			record.category = ""
			record.state = State.capture(app)
		NOTES:
			var now := int(Time.get_unix_time_from_system())
			record.merge({"body": "", "tags": [], "created": now, "modified": now, "links": []})
		ANALYSES:
			record.state = _current_analysis()
	_edit(record, type)


func _edit_record() -> void:
	var item := _selected()
	if not item.is_empty() and RECORD_KEYS.has(item.type):
		_edit(item.data, item.type)


func _edit(value: Dictionary, type: int) -> void:
	var record := value.duplicate(true)
	var dialog := ConfirmationDialog.new()
	dialog.title = label("Edit record")
	dialog.ok_button_text = label("Save")
	dialog.dialog_hide_on_ok = false
	dialog.min_size = Vector2i(415, 230)
	var content := UI.column(7)
	var title := _field("Title", record.title, 96)
	content.add_child(title)
	var qualifier := _field("Category" if type == BOOKMARKS else "Tags separated by commas",
		record.get("category", "") if type == BOOKMARKS else ", ".join(PackedStringArray(record.get("tags", []))), 752)
	if type != ANALYSES:
		content.add_child(qualifier)
	else:
		qualifier.free()
	var note := TextEdit.new()
	if type == NOTES:
		note.text = record.body
		note.placeholder_text = label("Plain text or Markdown")
		note.custom_minimum_size.y = 140
		note.size_flags_vertical = Control.SIZE_EXPAND_FILL
		note.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		content.add_child(note)
		_link_controls(content, record.links)
	else:
		note.free()
	var problem := UI.wrap(UI.label("", 12, UI.WARNING))
	content.add_child(problem)
	dialog.add_child(content)
	add_child(dialog)
	dialog.canceled.connect(dialog.queue_free)
	dialog.confirmed.connect(func() -> void:
		record.title = title.text.strip_edges()
		if type == BOOKMARKS:
			record.category = qualifier.text.strip_edges().left(64)
		elif type == NOTES:
			record.body = note.text
			record.modified = maxi(record.created, int(Time.get_unix_time_from_system()))
			record.tags = []
			for tag: String in qualifier.text.split(",", false):
				if not tag.strip_edges().is_empty():
					record.tags.append(tag.strip_edges())
		if _put(record, type):
			category.select(type)
			_render()
			_status(label("Record saved."))
			dialog.queue_free()
		else:
			problem.text = status.text)
	dialog.popup_centered(Vector2i(510, 510) if type == NOTES else Vector2i(450, 230))
	title.grab_focus()
	title.select_all()


func _field(hint: String, value: String, capacity: int) -> LineEdit:
	var field := UI.field(label(hint))
	field.max_length = capacity
	field.text = value
	return field


func _link_controls(content: VBoxContainer, links: Array) -> void:
	content.add_child(UI.label(label("Observation links"), 12, UI.MUTED))
	var existing := UI.list_box()
	existing.custom_minimum_size.y = 70
	for link: Dictionary in links:
		existing.add_item(_link_name(link))
	content.add_child(existing)
	var choices := OptionButton.new()
	choices.fit_to_longest_item = false
	choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var candidates: Array = [{"kind": "commit", "commit": app.selected}]
	var file := State.file_link(State.capture(app))
	if not file.is_empty():
		candidates.append(file)
	if not app.spatial.workspace.active_name.is_empty():
		candidates.append({"kind": "workbench", "name": app.spatial.workspace.active_name})
	for bookmark: Dictionary in data.bookmarks:
		candidates.append({"kind": "bookmark", "id": bookmark.id})
	for analysis: Dictionary in data.analyses:
		candidates.append({"kind": "analysis", "id": analysis.id})
	for link: Dictionary in candidates:
		choices.add_item(_link_name(link))
	var actions := UI.row(5)
	actions.add_child(choices)
	actions.add_child(_button("Link", func() -> void:
		var link: Dictionary = candidates[choices.selected]
		if link not in links and links.size() < 64:
			links.append(link)
			existing.add_item(_link_name(link))))
	actions.add_child(_button("Remove link", func() -> void:
		var rows := existing.get_selected_items()
		if not rows.is_empty():
			links.remove_at(rows[0])
			existing.remove_item(rows[0])))
	content.add_child(actions)


func _link_name(link: Dictionary) -> String:
	match String(link.kind):
		"commit": return label("Current commit") + " " + link.commit.left(12)
		"file": return label("Current historical file") + " · " + app.bridge.workspace_path_label(State.raw(link.path))
		"workbench": return label("Current workbench") + " · " + link.name
		"bookmark", "analysis":
			for record: Dictionary in data["bookmarks" if link.kind == "bookmark" else "analyses"]:
				if record.id == link.id:
					return record.title
	return String(link.get("id", ""))


func _delete_record() -> void:
	var selected := _selected()
	if selected.is_empty() or not RECORD_KEYS.has(selected.type):
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = label("Delete record")
	dialog.dialog_text = label("Delete this research record?") + "\n" + selected.data.title
	dialog.confirmed.connect(func() -> void:
		var staged := data.duplicate(true)
		var records: Array = staged[RECORD_KEYS[selected.type]]
		for index: int in records.size():
			if records[index].id == selected.data.id:
				records.remove_at(index)
				break
		if _save(staged):
			_status(label("Record deleted."))
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered()


func _open_record() -> void:
	var selected := _selected()
	if selected.is_empty():
		return
	match int(selected.type):
		BOOKMARKS:
			_open_bookmark(selected.data)
		NOTES:
			_open_note_links(selected.data.links)
		RECENT:
			library.hide()
			app.journal.go(selected.data)
		WORKBENCHES:
			library.hide()
			app._show_view(app.SPATIAL_VIEW)
			app.spatial.change_workspace(selected.data)
		ANALYSES:
			_open_analysis(selected.data.state)


func _open_note_links(links: Array) -> void:
	if links.is_empty():
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = label("Observation links")
	var options := OptionButton.new()
	for link: Dictionary in links:
		options.add_item(_link_name(link))
	dialog.add_child(options)
	dialog.confirmed.connect(func() -> void:
		_open_link(links[options.selected])
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(385, 140))


func _open_link(link: Dictionary) -> void:
	match String(link.kind):
		"commit":
			_open_bookmark({"state": {"commit": link.commit, "view": 1}})
		"file":
			_open_bookmark(_file_bookmark(link.commit, link.path, "", _id()))
		"workbench":
			if link.name in app.spatial.workspace.workspace_names():
				library.hide()
				app._show_view(app.SPATIAL_VIEW)
				app.spatial.change_workspace(link.name)
		"bookmark":
			for bookmark: Dictionary in data.bookmarks:
				if bookmark.id == link.id:
					_open_bookmark(bookmark)
					return
		"analysis":
			for analysis: Dictionary in data.analyses:
				if analysis.id == link.id:
					_open_analysis(analysis.state)
					return


func _open_bookmark(record: Dictionary) -> void:
	var sample := data.duplicate(false)
	sample.anchor = ""
	sample.bookmarks = [{"id": _id(), "title": "Target", "state": record.state}]
	sample.notes = []
	sample.analyses = []
	var target := _normalize(sample)
	if not target.ok:
		_status(target.error)
		return
	_probe(target.commits, func(missing: PackedStringArray) -> void:
		if not missing.is_empty():
			_status(_missing_text(missing, target.commits.size()))
			return
		library.hide()
		State.restore(app, record.state))


func _open_analysis(state: Dictionary) -> void:
	_probe(PackedStringArray([state.commit]), func(missing: PackedStringArray) -> void:
		if not missing.is_empty():
			_status(_missing_text(missing, 1))
			return
		library.hide()
		var settings := State.native_analysis(state)
		settings.panel = true
		app._select(settings.commit)
		if settings.city:
			app._show_view(app.CODE_VIEW)
			app.code_world.load_view(settings.commit, "", settings.directory, settings.offset)
		else:
			app._show_view(1)
		app.historical_tools.analytics.restore(settings))


func _id() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


func open_import() -> void:
	_stop_probe()
	pending_import = {}
	file_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_picker.title = label("Open research exchange…")
	file_picker.popup_centered_ratio(0.66)


func _open_export() -> void:
	if data.is_empty() or not storage_error.is_empty():
		_status(storage_error)
		return
	if not app.spatial.workspace.active_name.is_empty():
		app.spatial.remember_workspace()
	var document := data.duplicate(true)
	for name: String in app.spatial.workspace.workspace_names():
		document.workbenches.append(State.workbench(name, app.spatial.workspace.named_workbench(name)))
	pending_export = _normalize(document)
	if not pending_export.ok:
		_status(pending_export.error)
		pending_export = {}
		return
	preview.title = label("Research export preview")
	preview.ok_button_text = label("Select export destination…")
	preview.get_ok_button().disabled = false
	preview_target.hide()
	preview_text.text = _report(pending_export.data)
	preview.popup_centered(Vector2i(595, 390))


func _confirmed() -> void:
	if not preview_target.visible:
		file_picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		file_picker.current_file = "study.repoview"
		file_picker.title = label("Select export destination…")
		file_picker.popup_centered_ratio(0.66)
	elif not pending_import.is_empty() and not checking:
		_merge_import()


func _file_selected(path: String) -> void:
	if file_picker.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
		if pending_export.is_empty():
			return
		var roots: Array[PackedByteArray] = app.session.get("research_roots", [])
		var result: Dictionary = codec.write_exchange(path,
			JSON.stringify(pending_export.data, "", true, true), roots)
		pending_export = {}
		_status(label("Research exchange exported.") if result.ok else result.error)
		return
	var loaded: Dictionary = codec.read_exchange(path)
	if not loaded.ok:
		_status(loaded.error)
		return
	pending_import = loaded
	_show_import()


func _select_target() -> void:
	repo_picker.popup_centered_ratio(0.66)


func _show_import() -> void:
	if pending_import.is_empty():
		return
	preview.title = label("Research import preview")
	preview.ok_button_text = label("Import as new records")
	preview_target.show()
	preview.get_ok_button().disabled = true
	preview_text.text = _report(pending_import.data)
	preview.popup_centered(Vector2i(595, 480))
	if data.is_empty():
		preview_text.text += "\n\n" + label("Select a local Git repository for this study.")
		return
	preview_text.text += "\n\n" + label("Selected repository") + " · " + app.session.get("name", "")
	if pending_import.data.object_format != data.object_format:
		preview_text.text += "\n" + label("This study uses a different Git object format.")
		return
	if not storage_error.is_empty():
		preview_text.text += "\n" + storage_error
		return
	if app.spatial.workspace.workspace_names().size() + pending_import.data.workbenches.size() > Workspace.MAX_WORKSPACES:
		preview_text.text += "\n" + label("A folder may hold up to six workbenches.")
		return
	var total: int = pending_import.commits.size()
	var report := preview_text.text
	preview_text.text += "\n" + label("Checking referenced commits…")
	_probe(pending_import.commits, func(missing: PackedStringArray) -> void:
		preview_text.text = report + "\n" + _missing_text(missing, total)
		if not missing.is_empty():
			preview_text.text += "\n" + label("Unavailable records remain in the library.")
		preview.get_ok_button().disabled = false)


func _report(document: Dictionary) -> String:
	var lines := PackedStringArray([
		label("%d bookmarks · %d notes · %d analyses · %d workbenches") %
			[document.bookmarks.size(), document.notes.size(), document.analyses.size(), document.workbenches.size()],
		document.object_format.to_upper() + (" · " + document.anchor if not document.anchor.is_empty() else ""),
		label("Bookmark targets, raw Git paths, note text, workbench edits, and analysis settings can be shared."),
		label("Source code, patches, repository URLs, and local paths are excluded.")])
	for type: int in [BOOKMARKS, NOTES, ANALYSES, WORKBENCHES]:
		var key: String = "workbenches" if type == WORKBENCHES else RECORD_KEYS[type]
		if document[key].is_empty():
			continue
		lines.append("")
		lines.append(label(TYPE_NAMES[type]))
		for record: Dictionary in document[key]:
			lines.append(record.get("name", "") if type == WORKBENCHES else record.title)
	return "\n".join(lines)


func _merge_import() -> void:
	var imported: Dictionary = pending_import.data.duplicate(true)
	var staged := data.duplicate(true)
	var used_ids := {}
	for key: String in RECORD_KEYS.values():
		for record: Dictionary in staged[key]:
			used_ids[record.id] = true
	var remapped_ids := {}
	for key: String in RECORD_KEYS.values():
		for record: Dictionary in imported[key]:
			var previous: String = record.id
			while used_ids.has(record.id):
				record.id = _id()
			remapped_ids[previous] = record.id
			used_ids[record.id] = true
	var new_workbenches := {}
	var workbench_names: Array = app.spatial.workspace.workspace_names()
	var remapped_names := {}
	for workbench: Dictionary in imported.workbenches:
		var original: String = workbench.name
		var name := original.strip_edges()
		var ordinal := 2
		while name in workbench_names:
			var suffix := " (%d)" % ordinal
			name = original.strip_edges().left(64 - suffix.length()) + suffix
			ordinal += 1
		workbench_names.append(name)
		remapped_names[original] = name
		new_workbenches[name] = State.native_workbench(workbench)
	for bookmark: Dictionary in imported.bookmarks:
		var name: String = bookmark.state.workbench
		bookmark.state.workbench = remapped_names.get(name, name)
	for note: Dictionary in imported.notes:
		for link: Dictionary in note.links:
			match String(link.kind):
				"bookmark", "analysis":
					link.id = remapped_ids.get(link.id, link.id)
				"workbench":
					link.name = remapped_names.get(link.name, link.name)
	for key: String in RECORD_KEYS.values():
		staged[key].append_array(imported[key])
	if _save(staged, new_workbenches):
		pending_import = {}
		show_library()
		_status(label("Study imported. Existing records were kept."))


func _probe(ids: PackedStringArray, action: Callable) -> void:
	_stop_probe()
	probe_ids = ids
	probe_action = action
	_check_next()


func _check_next() -> void:
	if probe_offset >= probe_ids.size():
		var action := probe_action
		var missing := probe_missing
		_stop_probe()
		action.call(missing)
		return
	checking = true
	var batch := probe_ids.slice(probe_offset, mini(probe_offset + BATCH, probe_ids.size()))
	probe_id = app.bridge.workspace_availability(batch)
	if not app._track("workspace_availability", probe_id, label("Checking referenced commits…")):
		availability_problem(label("Local workspace file could not be read."))


func install_availability(results: Dictionary, id: int) -> bool:
	if not checking or id != probe_id:
		return false
	probe_id = 0
	for index: int in range(probe_offset, mini(probe_offset + BATCH, probe_ids.size())):
		if not results.get(probe_ids[index], false):
			probe_missing.append(probe_ids[index])
	probe_offset += BATCH
	_check_next()
	return true


func availability_problem(problem: String) -> bool:
	if not checking:
		return false
	_stop_probe()
	if preview.visible and not pending_import.is_empty():
		preview_text.text = preview_text.text.trim_suffix("\n" + label("Checking referenced commits…")) + "\n" + problem
	else:
		_status(problem)
	return true


func _stop_probe() -> void:
	if checking and app.jobs.get("workspace_availability", {}).get("id", 0) == probe_id and probe_id > 0:
		app.bridge.cancel(probe_id)
		app.jobs.erase("workspace_availability")
	checking = false
	probe_id = 0
	probe_offset = 0
	probe_ids = PackedStringArray()
	probe_missing = PackedStringArray()
	probe_action = Callable()


func _missing_text(missing: PackedStringArray, total: int) -> String:
	if missing.is_empty():
		return label("All referenced commits available.")
	var lines := PackedStringArray([label("Missing commits in the selected repository"),
		label("%d of %d commits unavailable") % [missing.size(), total]])
	lines.append_array(missing.slice(0, 128))
	if missing.size() > 128:
		lines.append(label("And %d additional commits") % (missing.size() - 128))
	return "\n".join(lines)
