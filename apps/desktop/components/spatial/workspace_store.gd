extends RefCounted
## Local research data is keyed by repository identity, outside the Git directory.

const VERSION := 1
const SPATIAL_VERSION := 2
const MAX_BYTES := 48 * 1024 * 1024

var _directory: String
var _version: int
var _identity := ""
var _path := ""
var _future_version := false


func _init(directory: String, version := VERSION) -> void:
	_directory = directory
	_version = version


func load(identity: String) -> Dictionary:
	_identity = identity
	_path = "" if identity.is_empty() else _directory.path_join(identity.sha256_text() + ".json")
	_future_version = false
	if _path.is_empty() or not FileAccess.file_exists(_path):
		return {"error": OK, "data": {}}
	var input := FileAccess.open(_path, FileAccess.READ)
	if input == null:
		return {"error": FileAccess.get_open_error(), "data": {}}
	if input.get_length() > MAX_BYTES:
		return {"error": ERR_PARAMETER_RANGE_ERROR, "data": {}}
	var file: Variant = JSON.parse_string(input.get_as_text())
	if not file is Dictionary or file.get("repository") != identity:
		return {"error": ERR_FILE_CORRUPT, "data": {}}
	var version: Variant = file.get("schema_version")
	if not (version is float or version is int) or (version != VERSION and version != _version):
		_future_version = true
		return {"error": ERR_FILE_UNRECOGNIZED, "data": {}}
	# Native JSON round-trips numeric types, vectors and raw path bytes. The
	# object flag stays false so a workspace file cannot construct resources.
	var data: Variant = JSON.to_native(file.get("workspace"), false)
	if not data is Dictionary:
		return {"error": ERR_FILE_CORRUPT, "data": {}}
	return {"error": OK, "data": data}


func save(data: Dictionary) -> Error:
	if _path.is_empty():
		return ERR_UNCONFIGURED
	if _future_version:
		return ERR_FILE_UNRECOGNIZED
	var path := ProjectSettings.globalize_path(_path)
	var error := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if error != OK:
		return error
	var bytes := JSON.stringify({"schema_version": _version, "repository": _identity,
		"workspace": JSON.from_native(data, false)}, "", false).to_utf8_buffer()
	if bytes.size() > MAX_BYTES:
		return ERR_PARAMETER_RANGE_ERROR
	var pending := "%s.%d.%d.new" % [path, OS.get_process_id(), Time.get_ticks_usec()]
	var output := FileAccess.open(pending, FileAccess.WRITE)
	if output == null:
		return FileAccess.get_open_error()
	output.store_buffer(bytes)
	output.flush()
	error = output.get_error()
	output.close()
	if error == OK:
		# Replace the saved scene only once its complete image has reached disk.
		error = DirAccess.rename_absolute(pending, path)
	if error != OK:
		DirAccess.remove_absolute(pending)
	return error
