extends SceneTree

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		quit(1)
		return
	var file := FileAccess.open(args[0], FileAccess.WRITE)
	if file == null:
		push_error("Cannot write Godot notices: " + error_string(FileAccess.get_open_error()))
		quit(1)
		return
	file.store_string("Godot Engine " + Engine.get_version_info().string + "\n\n")
	file.store_string(Engine.get_license_text() + "\n\n")
	var licenses := Engine.get_license_info()
	for name: String in licenses:
		file.store_string("%s\n%s\n\n" % [name, licenses[name]])
	file.store_string("Component copyright records\n\n" + JSON.stringify(Engine.get_copyright_info(), "\t"))
	file.close()
	quit(0)
