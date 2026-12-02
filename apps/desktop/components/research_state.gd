extends RefCounted
## Translates existing exploration and workbench state into the portable field allowlist.

const Palette = preload("res://components/code_world/palette.gd")


static func _path(raw: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(raw) if not raw.is_empty() else ""


static func raw(value: String) -> PackedByteArray:
	return Marshalls.base64_to_raw(value) if not value.is_empty() else PackedByteArray()


static func _vector(value: Vector3) -> Array:
	return [value.x, value.y, value.z]


static func _xyz(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))


static func _camera(state: Dictionary) -> Dictionary:
	var result := state.duplicate()
	if not result.is_empty():
		result.pivot = _vector(result.pivot)
	return result


static func _native_camera(state: Dictionary) -> Dictionary:
	var result := state.duplicate()
	if not result.is_empty():
		result.pivot = _xyz(result.pivot)
	return result


static func _clock(state: Dictionary) -> Dictionary:
	var result := state.duplicate()
	if not result.is_empty():
		result.window = [result.window.x, result.window.y]
	return result


static func _native_clock(state: Dictionary) -> Dictionary:
	var result := state.duplicate()
	if not result.is_empty():
		result.window = Vector2(float(result.window[0]), float(result.window[1]))
	return result


static func _slice(state: Dictionary) -> Dictionary:
	var result: Dictionary = state.get("criteria", {}).duplicate()
	result.hide = state.get("hide", false)
	result.path = _path(result.get("path", PackedByteArray()))
	return result


static func _native_slice(state: Dictionary) -> Dictionary:
	var criteria := state.duplicate()
	criteria.erase("hide")
	criteria.path = raw(criteria.get("path", ""))
	return {"criteria": criteria, "hide": state.get("hide", false)}


static func _observation(state: Dictionary) -> Dictionary:
	var result := {"layout": int(state.get("layout", 0)), "spacing": float(state.get("spacing", 1.0)),
		"real": bool(state.get("real", false)), "slice": _slice(state.get("slice", {}))}
	if not state.get("camera", {}).is_empty():
		result.camera = _camera(state.camera)
	if not state.get("timeline", {}).is_empty():
		result.timeline = _clock(state.timeline)
	elif state.has("cursor"):
		result.timeline = {"cursor": int(state.cursor), "basis": int(state.basis), "clock": 0,
			"window": [0.0, 1.0], "loop_start": -1, "loop_end": -1, "looping": false,
			"direction": 1, "rate": 1.0, "future": 1}
	return result


static func _repository_file(app: Control) -> Dictionary:
	var raw_path := PackedByteArray()
	for part: PackedByteArray in app.files.selected_path:
		if not raw_path.is_empty():
			raw_path.append(47)
		raw_path.append_array(part)
	var commit: String = app.bridge.resolve_id(app.files.revision)
	return {"commit": commit, "path": _path(raw_path)} if not raw_path.is_empty() and not commit.is_empty() else {}


static func _diff(app: Control) -> Dictionary:
	var to: String = app.bridge.resolve_id(app.diff.to_field.text)
	if to.is_empty():
		return {}
	var from: String = "" if app.diff.from_field.text.is_empty() else app.bridge.resolve_id(app.diff.from_field.text)
	if from.is_empty() and not app.diff.from_field.text.is_empty():
		return {}
	return {"from": from, "to": to, "old_path": _path(app.diff.focused_old), "new_path": _path(app.diff.focused_new)}


static func _code(app: Control) -> Dictionary:
	var current: Dictionary = app.code_world.capture()
	if current.get("commit", "").is_empty():
		return {}
	var city: Dictionary = current.city
	var selected: Dictionary = app.code_world.city._active()
	return {"commit": current.commit, "from": current.from, "directory": _path(current.directory),
		"offset": current.offset, "selected": _path(selected.get("path", PackedByteArray())),
		"old_side": city.old_side, "side_by_side": city.mode == "side", "camera": _camera(city.camera)}


static func analysis(state: Dictionary) -> Dictionary:
	if state.get("commit", "").is_empty():
		return {}
	return {"commit": state.commit, "directory": _path(state.get("directory", PackedByteArray())),
		"offset": int(state.get("offset", 0)), "days": int(state.get("days", 30)),
		"start": int(state.get("start", 0)), "end": int(state.get("end", 0)), "metric": state.get("metric", "type"),
		"mapping": state.get("mapping", "linear"), "contributors": Array(state.get("contributors", [])),
		"minimum": state.get("minimum", ""), "panel": state.get("panel", true), "city": state.get("city", true),
		"committer": state.get("committer", false)}


static func native_analysis(state: Dictionary) -> Dictionary:
	var result := state.duplicate()
	result.directory = raw(result.get("directory", ""))
	result.contributors = PackedStringArray(result.get("contributors", []))
	return result


static func capture(app: Control) -> Dictionary:
	var current: Dictionary = app.journal.capture()
	var result := {"commit": current.selection, "view": current.view, "graph": _vector(current.graph),
		"observation": _observation(current), "search": current.search,
		"workbench": app.spatial.workspace.active_name, "compare": current.compare}
	var code := _code(app) if app.view == app.CODE_VIEW else {}
	var file := _repository_file(app) if app.view == 3 else {}
	var diff := _diff(app) if app.view == 4 else {}
	if not code.is_empty():
		result.code = code
	if not file.is_empty():
		result.file = file
	if not diff.is_empty():
		result.diff = diff
	if "historical_tools" in app:
		var lifecycle: Dictionary = app.historical_tools.lifecycle.capture()
		if not lifecycle.get("commit", "").is_empty() and not lifecycle.get("path", PackedByteArray()).is_empty():
			result.lifecycle = {"commit": lifecycle.commit, "path": _path(lifecycle.path),
				"cursor": maxi(0, lifecycle.get("cursor", 0)), "event": lifecycle.get("event", ""),
				"filter": lifecycle.filter, "days": lifecycle.days, "start": lifecycle.start,
				"end": lifecycle.end, "source": lifecycle.source}
		var analytics := analysis(app.historical_tools.analytics.capture())
		if not analytics.is_empty():
			result.analysis = analytics
	return result


static func restore(app: Control, saved: Dictionary) -> void:
	var name: String = saved.get("workbench", "")
	if name != app.spatial.workspace.active_name and (name.is_empty() or name in app.spatial.workspace.workspace_names()):
		app.spatial.change_workspace(name, name.is_empty())
	var state: Dictionary = app.journal.capture()
	state.selection = saved.commit
	state.view = int(saved.view)
	state.compare = saved.get("compare", "")
	state.search = saved.get("search", {"text": "", "tip": "", "terms": {}, "merges": false, "offset": 0})
	state.slice = _native_slice({})
	state.highlight = ""
	state.trace = false
	state.focus = {}
	state.code = {}
	state.diff_from = ""
	state.diff_to = ""
	if saved.has("graph"):
		state.graph = _xyz(saved.graph)
	var observation: Dictionary = saved.get("observation", {})
	if not observation.is_empty():
		state.layout = int(observation.layout)
		state.spacing = float(observation.spacing)
		state.real = bool(observation.real)
		state.camera = _native_camera(observation.get("camera", {}))
		state.timeline = _native_clock(observation.get("timeline", {}))
		state.slice = _native_slice(observation.get("slice", {}))
	else:
		state.camera = {}
		state.timeline = {}
	var code: Dictionary = saved.get("code", {})
	if not code.is_empty():
		var selection := raw(code.get("selected", ""))
		var key := "" if selection.is_empty() else Palette.key(selection)
		state.code = {"commit": code.commit, "from": code.from, "directory": raw(code.directory),
			"offset": int(code.offset), "city": {"camera": _native_camera(code.get("camera", {})),
				"active": key, "selected": {} if key.is_empty() else {key: true},
				"old_side": code.old_side, "mode": "side" if code.side_by_side else "overlay"}}
	var lifecycle: Dictionary = saved.get("lifecycle", {}).duplicate()
	if not lifecycle.is_empty():
		lifecycle.path = raw(lifecycle.path)
	state.historical = {"analytics": native_analysis(saved.analysis) if saved.has("analysis") else {},
		"lifecycle": lifecycle}
	app.journal.restore(state)
	var file: Dictionary = saved.get("file", {})
	if not file.is_empty() and state.view == app.CODE_VIEW and not saved.has("observation"):
		app.code_world.locate_file(file.commit, raw(file.path))
	if not file.is_empty() and state.view == 3:
		var parts: Array[PackedByteArray] = []
		var part := PackedByteArray()
		for byte: int in raw(file.path):
			if byte == 47:
				parts.append(part)
				part = PackedByteArray()
			else:
				part.append(byte)
		parts.append(part)
		app.files.open_at(file.commit, parts)
	var diff: Dictionary = saved.get("diff", {})
	if not diff.is_empty() and state.view == 4:
		var old_path := raw(diff.old_path)
		var new_path := raw(diff.new_path)
		if old_path.is_empty() and new_path.is_empty():
			app.diff.open(diff.from, diff.to)
		else:
			app.code_world.open_diff(diff.from, diff.to, old_path, new_path)
	app.journal.changed(app.research.label("Research library"))


static func file_link(state: Dictionary) -> Dictionary:
	if state.has("lifecycle"):
		return {"kind": "file", "commit": state.lifecycle.commit, "path": state.lifecycle.path}
	if state.has("file"):
		return {"kind": "file", "commit": state.file.commit, "path": state.file.path}
	if state.has("code") and not state.code.selected.is_empty():
		return {"kind": "file", "commit": state.code.from if state.code.old_side else state.code.commit,
			"path": state.code.selected}
	if state.has("diff"):
		if not state.diff.new_path.is_empty():
			return {"kind": "file", "commit": state.diff.to, "path": state.diff.new_path}
		if not state.diff.old_path.is_empty() and not state.diff.from.is_empty():
			return {"kind": "file", "commit": state.diff.from, "path": state.diff.old_path}
	return {}


static func workbench(name: String, state: Dictionary) -> Dictionary:
	var result := {"name": name, "members": state.members, "selection": state.selection.keys(),
		"pins": state.pins.keys(), "offsets": {}, "groups": {}, "markers": state.markers,
		"changes": [], "visibility": {"mode": state.visibility.mode, "ids": state.visibility.ids.keys()}}
	for layout: String in state.offsets:
		result.offsets[layout] = {}
		for id: String in state.offsets[layout]:
			result.offsets[layout][id] = _vector(state.offsets[layout][id])
	for group: String in state.groups:
		var entry: Dictionary = state.groups[group]
		var color: Color = entry.color
		result.groups[group] = {"color": [color.r, color.g, color.b, color.a],
			"ids": entry.ids.keys(), "hidden": entry.hidden}
	for change: Dictionary in state.changes.values():
		var entry := change.duplicate()
		entry.path = _path(entry.path)
		result.changes.append(entry)
	if not state.observation.is_empty():
		result.observation = _observation(state.observation)
	return result


static func _id_set(ids: Array) -> Dictionary:
	var result := {}
	for id: String in ids:
		result[id] = true
	return result


static func native_workbench(state: Dictionary) -> Dictionary:
	var result := {"members": state.members, "selection": _id_set(state.selection),
		"pins": _id_set(state.pins), "offsets": {}, "groups": {}, "markers": state.markers, "changes": {}}
	for layout: String in state.offsets:
		result.offsets[layout] = {}
		for id: String in state.offsets[layout]:
			result.offsets[layout][id] = _xyz(state.offsets[layout][id])
	for group: String in state.groups:
		var entry: Dictionary = state.groups[group]
		var color: Array = entry.color
		result.groups[group] = {"color": Color(color[0], color[1], color[2], color[3]),
			"ids": _id_set(entry.ids), "hidden": entry.hidden}
	for i: int in state.changes.size():
		var entry: Dictionary = state.changes[i].duplicate()
		entry.path = raw(entry.path)
		result.changes[str(i)] = entry
	if state.has("visibility"):
		result.visibility = {"mode": state.visibility.mode, "ids": _id_set(state.visibility.ids)}
	if state.has("observation"):
		var observation: Dictionary = state.observation
		var timeline: Dictionary = observation.get("timeline", {})
		result.observation = {"layout": int(observation.layout), "spacing": float(observation.spacing),
			"real": bool(observation.real), "camera": _native_camera(observation.get("camera", {})),
			"slice": _native_slice(observation.get("slice", {})),
			"cursor": int(timeline.get("cursor", 0)), "basis": int(timeline.get("basis", 0))}
	return result
