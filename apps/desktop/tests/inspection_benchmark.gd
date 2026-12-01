extends SceneTree

var bridge: RepositoryBridge
var measured: Array[Dictionary] = []

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		push_error("Pass a local fixture with at least three commits and bulk/set-00 files.")
		quit(1)
		return
	Engine.max_fps = 240
	bridge = RepositoryBridge.new()
	create_timer(30.0).timeout.connect(func() -> void:
		push_error("Inspection measurement timed out")
		quit(1))
	var opened := await _wait(bridge.open(args[0], 3))
	if not opened.get("ok", false) or opened.data.count != 3:
		_fail(opened)
		return
	var ids := PackedStringArray([bridge.graph_id(0), bridge.graph_id(1), bridge.graph_id(2)])
	for index in 2:
		var event := await _measure("root", ids[index + 1], ids[index], PackedByteArray(), 0)
		if not event.get("ok", false) or event.data.count < 1000:
			_fail(event)
			return
	for attempt in 30:
		var index := attempt % 2
		var offset := (attempt % 12) * 64
		var event := await _measure("directory", ids[index + 1], ids[index], "bulk/set-00".to_utf8_buffer(), offset)
		if not event.get("ok", false) or event.data.entries.size() != 64:
			_fail(event)
			return
	for index in 2:
		var event := await _measure("focus", ids[index + 1], ids[index], "bulk/set-00/file-00799.txt".to_utf8_buffer(), -1)
		if not event.get("ok", false) or event.data.entries.size() != 1:
			_fail(event)
			return
	print(JSON.stringify({"rows": measured, "max_fps": Engine.max_fps, "headless": DisplayServer.get_name() == "headless"}))
	print("RepoVerse commit inspection measurement passed")
	bridge.close()
	quit()

func _measure(kind: String, from: String, to: String, path: PackedByteArray, offset: int) -> Dictionary:
	var started := Time.get_ticks_usec()
	var event := await _wait(bridge.inspection_changes(from, to, path, offset))
	if event.get("ok", false):
		measured.append({"kind": kind, "commit": to, "offset": offset,
			"elapsed_ms": (Time.get_ticks_usec() - started) / 1000.0,
			"bridge_ms": event.data.bridge_ms, "count": event.data.count,
			"retained": event.data.retained, "entries": event.data.entries.size()})
	return event

func _wait(job: int) -> Dictionary:
	if job <= 0:
		return {"error": "Bridge rejected the request"}
	while true:
		await process_frame
		var event := bridge.poll()
		if event.get("id", 0) == job:
			return event
	return {}

func _fail(event: Dictionary) -> void:
	push_error("Unexpected inspection payload: " + str(event.get("error", event.get("kind", ""))))
	bridge.close()
	quit(1)
