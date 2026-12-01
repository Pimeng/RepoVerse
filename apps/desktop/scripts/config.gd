extends RefCounted

const FILE := "user://desktop.cfg"
var data := ConfigFile.new()
var file: String

func _init(path := FILE) -> void:
	file = path
	if FileAccess.file_exists(file):
		var input := FileAccess.open(file, FileAccess.READ)
		if input == null or input.get_length() > 1024 * 1024:
			push_warning("RepoVerse configuration is unreadable or exceeds 1 MiB. Using defaults.")
			return
	var error := data.load(file)
	if error != OK and error != ERR_FILE_NOT_FOUND:
		data.clear()
		push_warning("RepoVerse configuration: %s" % error_string(error))

func read(key: String, fallback: Variant) -> Variant:
	var value: Variant = data.get_value("desktop", key, fallback)
	if typeof(value) != typeof(fallback):
		return fallback
	if value is float and not is_finite(value):
		return fallback
	return value

func put(key: String, value: Variant) -> void:
	data.set_value("desktop", key, value)

func recent() -> PackedStringArray:
	var values: Variant = read("recent", PackedStringArray())
	return values if values is PackedStringArray else PackedStringArray()

func remember(path: String) -> void:
	var paths := recent()
	var position := paths.find(path)
	if position >= 0:
		paths.remove_at(position)
	paths.insert(0, path)
	paths.resize(mini(paths.size(), 12))
	put("recent", paths)
	put("last", path)
	save()

func save() -> void:
	var pending := file + ".%d.new" % OS.get_process_id()
	var error := data.save(pending)
	if error == OK:
		error = DirAccess.rename_absolute(ProjectSettings.globalize_path(pending),
			ProjectSettings.globalize_path(file))
	if error != OK:
		push_warning("RepoVerse configuration: %s" % error_string(error))
