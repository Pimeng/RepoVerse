extends VBoxContainer

const UI = preload("res://scripts/ui.gd")
const PreviewSplit = preload("res://components/preview_split.gd")
const AnalysisText = preload("res://components/analysis_ui.gd")
signal tree_requested(id: String)
signal preview_requested(tree: String, id: String, path: PackedByteArray)
signal preview_invalidated
signal lifecycle_requested(revision: String, path: PackedByteArray)

var field: LineEdit
var browser: Tree
var editor: CodeEdit
var caption: Label
var filename := ""
var file_kind := ""
var revision := ""
var root_item: TreeItem
var awaiting: TreeItem
var selected_path: Array[PackedByteArray] = []
var restore_path: Array[PackedByteArray] = []
var lifecycle: Button

func _ready() -> void:
	add_theme_constant_override("separation", 10)
	var toolbar := UI.row()
	toolbar.add_child(UI.label(UI.t("Commit"), 12, UI.MUTED))
	field = UI.field(UI.t("Commit hash or reference"))
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.text_submitted.connect(func(value: String) -> void: open(value))
	toolbar.add_child(field)
	toolbar.add_child(UI.button(UI.t("Browse files"), func() -> void: open(field.text)))
	add_child(toolbar)
	var split := PreviewSplit.new()
	browser = Tree.new()
	browser.hide_root = true
	browser.custom_minimum_size.x = 178
	browser.set_column_clip_content(0, true)
	browser.item_collapsed.connect(_directory_toggled)
	browser.item_selected.connect(_selected)
	split.add_child(browser)
	var preview := UI.column(7)
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var file_tools := UI.row()
	caption = UI.clip(UI.label(UI.t("Select a file to preview it."), 13, UI.MUTED))
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	file_tools.add_child(caption)
	lifecycle = UI.icon_button("history", AnalysisText.t("File lifecycle"), _open_lifecycle)
	lifecycle.disabled = true
	file_tools.add_child(lifecycle)
	preview.add_child(file_tools)
	editor = CodeEdit.new()
	editor.editable = false
	editor.gutters_draw_line_numbers = true
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.add_child(editor)
	split.add_child(preview)
	add_child(split)

func reset() -> void:
	awaiting = null
	root_item = null
	revision = ""
	selected_path.clear()
	restore_path.clear()
	field.clear()
	browser.clear()
	editor.text = ""
	lifecycle.disabled = true
	caption.text = UI.t("Choose a commit to browse files.")

func open(id: String) -> void:
	id = id.strip_edges()
	if id.is_empty():
		return
	browser.clear()
	lifecycle.disabled = true
	restore_path = selected_path.duplicate()
	selected_path.clear()
	revision = id
	field.text = id
	caption.text = UI.t("Loading…")
	editor.text = ""
	root_item = browser.create_item()
	awaiting = root_item
	tree_requested.emit(id)

func open_at(id: String, path: Array[PackedByteArray]) -> void:
	open(id)
	restore_path = path.duplicate()

func _directory_toggled(item: TreeItem) -> void:
	var entry: Variant = item.get_metadata(0)
	if item.collapsed or not entry is Dictionary or entry.type != "tree" or entry.get("loaded", false):
		return
	if is_instance_valid(awaiting) and awaiting != item and awaiting != root_item:
		awaiting.set_collapsed(true)
	awaiting = item
	tree_requested.emit(entry.id)

func _selected() -> void:
	var item := browser.get_selected()
	var entry: Variant = item.get_metadata(0) if item != null else null
	lifecycle.disabled = not entry is Dictionary or entry.type in ["tree", "submodule"]
	if not entry is Dictionary or entry.type == "tree":
		return
	selected_path.clear()
	var part := item
	while part != root_item:
		selected_path.push_front(part.get_metadata(0).path)
		part = part.get_parent()
	filename = entry.name
	file_kind = entry.type
	editor.text = ""
	if entry.type == "submodule":
		preview_invalidated.emit()
		caption.text = "%s  ·  %s  ·  %s" % [filename, UI.t("Submodule"), entry.id]
		return
	caption.text = "%s  ·  %s" % [filename, UI.t("Loading…")]
	preview_requested.emit(entry.tree, entry.id, entry.path)

func _open_lifecycle() -> void:
	if lifecycle.disabled or selected_path.is_empty():
		return
	var raw_path := PackedByteArray()
	for part: PackedByteArray in selected_path:
		if not raw_path.is_empty():
			raw_path.append(47)
		raw_path.append_array(part)
	lifecycle_requested.emit(revision, raw_path)

func show_tree(data: Dictionary) -> void:
	if awaiting == null:
		return
	var where := awaiting
	awaiting = null
	for child in where.get_children():
		where.remove_child(child)
		child.free()
	var directory: Variant = where.get_metadata(0)
	if directory is Dictionary:
		directory.loaded = true
	if where == root_item:
		caption.text = UI.t("Select a file to preview it.") if data.count > 0 else UI.t("Empty tree")
	if data.count > data.entries.size():
		caption.text = "%s / %s" % [data.entries.size(), data.count]
	var restore: TreeItem
	for entry: Dictionary in data.entries:
		var item := browser.create_item(where)
		var icon_name: String = {"tree": "folder", "symlink": "symlink", "submodule": "submodule"}.get(entry.type, "file")
		item.set_text(0, entry.name)
		item.set_icon(0, UI.icon(icon_name))
		item.set_icon_modulate(0, UI.BLUE if entry.type == "tree" else UI.MUTED)
		item.set_tooltip_text(0, "%s\n%s" % [entry.name, entry.id])
		entry.tree = data.id
		item.set_metadata(0, entry)
		if entry.type == "tree":
			item.set_custom_color(0, UI.BLUE)
			var placeholder := browser.create_item(item)
			placeholder.set_text(0, UI.t("Loading…"))
			placeholder.set_selectable(0, false)
			item.collapsed = true
		if not restore_path.is_empty() and entry.path == restore_path[0]:
			restore = item
	if restore != null:
		restore_path.pop_front()
		if restore.get_metadata(0).type == "tree":
			restore.set_collapsed(false)
			if awaiting == null:
				_directory_toggled(restore)
		else:
			restore.select(0)
			_selected()
	else:
		restore_path.clear()

func show_preview(data: Dictionary) -> void:
	render_preview(editor, caption, filename, file_kind, data)

static func render_preview(target: CodeEdit, heading: Label, name_text: String, kind: String, data: Dictionary) -> void:
	heading.text = "%s   ·   %s" % [name_text, String.humanize_size(data.size)]
	if kind == "symlink":
		heading.text += "   ·   " + UI.t("Symbolic link")
	if data.get("limited", false):
		heading.text += "   ·   " + UI.t("Preview exceeds 512 KiB.")
	elif data.get("binary", false):
		heading.text += "   ·   " + UI.t("Binary file")
	else:
		if data.has("lines"):
			heading.text += "   ·   " + UI.t("Text lines") + " %d" % data.lines
		target.syntax_highlighter = _highlighter(name_text.get_extension().to_lower())
		target.text = data.get("text", "")
	heading.tooltip_text = heading.text

func show_error(message: String) -> void:
	caption.text = message
	caption.tooltip_text = message

static func _highlighter(extension: String) -> CodeHighlighter:
	var code := CodeHighlighter.new()
	code.function_color = UI.BLUE
	code.member_variable_color = UI.TEXT
	code.number_color = Color("#d8c294")
	code.symbol_color = UI.MUTED
	var words := ""
	match extension:
		"rs": words = "fn let mut impl struct enum pub use trait const self match mod crate where for in loop while if else return move async await unsafe"
		"gd", "py": words = "func var def for while if else elif in match extends class class_name return self import from pass await and or not signal"
		"js", "ts", "jsx", "tsx": words = "import export from function class extends const let var new async await for if else return switch case throw interface type"
		"c", "h", "cpp", "hpp", "java", "cs", "go": words = "class struct enum int void return public private if else for while const static new package import func var"
		"toml", "json", "yaml", "yml": words = "true false null"
		_: return code
	for word in (words + " true false null None").split(" ", false):
		code.add_keyword_color(word, UI.ACCENT)
	code.add_color_region('"', '"', UI.GREEN)
	code.add_color_region("'", "'", UI.GREEN)
	if extension in ["gd", "py", "toml", "yaml", "yml"]:
		code.add_color_region("#", "", UI.QUIET, true)
	elif extension != "json":
		code.add_color_region("//", "", UI.QUIET, true)
		code.add_color_region("/*", "*/", UI.QUIET)
	return code
