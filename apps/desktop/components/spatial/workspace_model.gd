extends RefCounted
## Sparse edits over a fixed Git snapshot. Full object IDs keep edits stable across paging.

signal changed(ids: Array, redraw_all: bool)

const Store = preload("res://components/spatial/workspace_store.gd")
const MAX_IDS := 10000
const MAX_SCOPES := 8
const MAX_OFFSETS := 20000
const MAX_WORKSPACES := 6
const MAX_GROUPS := 32
const MAX_GROUP_IDS := 20000
const MAX_MARKERS := 160
const MAX_CHANGES := 160
const MAX_PATH := 64 * 1024
const MAX_CHANGE_BYTES := 512 * 1024
const MAX_NAME := 64
const MAX_NOTES := 2048
const MAX_OFFSET := 1000000.0
const HISTORY_LENGTH := 64
const HISTORY_ENTRIES := 40000
const VISIBILITY := ["all", "only", "dim", "exclude"]

var active_name := ""
var layout := "river"
var selection: Dictionary:
	get: return _active().selection
var members: Dictionary:
	get: return _active().members
var groups: Dictionary:
	get: return _active().groups
var markers: Dictionary:
	get: return _active().markers
var changes: Dictionary:
	get: return _active().changes
var visibility_mode: String:
	get: return _active().visibility.mode

var _spaces := {"": _empty_space()}
var _histories := {}
var _hidden_groups := {}
var _store: RefCounted
var _research := {}
var _repository_error := OK


func _init(storage := "user://spatial-workspaces") -> void:
	# The next write of a legacy workspace protects its new research records
	# from older applications that only understand the version 1 envelope.
	_store = Store.new(storage, Store.SPATIAL_VERSION)


static func _empty_space() -> Dictionary:
	return {"selection": {}, "members": {}, "offsets": {}, "pins": {}, "groups": {},
		"markers": {}, "changes": {}, "visibility": {"mode": "all", "ids": {}}, "observation": {}}


func _active() -> Dictionary:
	return _spaces[active_name]


static func valid_id(id: Variant) -> bool:
	if not id is String:
		return false
	var length: int = id.length()
	return (length == 40 or length == 64) and not id.begins_with("+") \
		and not id.begins_with("-") and id == id.to_lower() and id.is_valid_hex_number(false)


static func _id_set(ids: Variant, capacity := MAX_IDS) -> Dictionary:
	if not (ids is Array or ids is PackedStringArray or ids is Dictionary):
		return {}
	var clean := {}
	for id: Variant in ids:
		if valid_id(id):
			clean[id] = true
			if clean.size() == capacity:
				break
	return clean


func select(ids: Variant, mode := "replace") -> bool:
	if mode not in ["replace", "add", "remove", "toggle"] \
		or not (ids is Array or ids is PackedStringArray or ids is Dictionary):
		return false
	var previous := selection
	var next := {} if mode == "replace" else previous.duplicate()
	var available := members
	var input: Variant = _id_set(ids) if mode == "toggle" else ids
	for id: Variant in input:
		if not valid_id(id):
			continue
		if mode == "remove" or (mode == "toggle" and next.has(id)):
			next.erase(id)
		elif next.size() < MAX_IDS and (active_name.is_empty() or available.has(id)):
			next[id] = true
		if next.size() == MAX_IDS and mode in ["replace", "add"]:
			break
	if previous == next:
		return false
	_active().selection = next
	var affected: Array = []
	for id: String in previous:
		if not next.has(id):
			affected.append(id)
	for id: String in next:
		if not previous.has(id):
			affected.append(id)
	changed.emit(affected, false)
	return true


func invert_selection(visible_ids: Variant) -> bool:
	var next := _id_set(visible_ids)
	for id: String in selection:
		next.erase(id)
	return select(next)


func set_layout(name: String) -> void:
	if name == layout or name.is_empty() or name.length() > MAX_NAME:
		return
	layout = name
	changed.emit([], true)


func offsets() -> Dictionary:
	return _active().offsets.get(layout, {})


func offset(id: String) -> Vector3:
	return offsets().get(id, Vector3.ZERO)


func is_pinned(id: String) -> bool:
	return _active().pins.has(id)


func move(ids: Variant, delta: Vector3) -> bool:
	if not delta.is_finite() or delta.is_zero_approx():
		return false
	if not (ids is Array or ids is PackedStringArray or ids is Dictionary):
		return false
	return _edit_offsets(ids, delta)


## Apply a gesture's final offsets once. Preview geometry belongs to the renderer.
func set_offsets(positions: Dictionary) -> bool:
	return _edit_offsets(positions)


func _edit_offsets(values: Variant, delta := Vector3.ZERO) -> bool:
	var space := _active()
	var scopes: Dictionary = space.offsets
	var current := offsets()
	if current.is_empty() and scopes.size() >= MAX_SCOPES:
		return false
	var count := 0
	for scope_offsets: Dictionary in scopes.values():
		count += scope_offsets.size()
	var relative := not delta.is_zero_approx()
	var before := {}
	var after := {}
	var added: Array = []
	var removed := 0
	for id: Variant in values:
		if not valid_id(id) or after.has(id) or space.pins.has(id) or (not active_name.is_empty() and not space.members.has(id)):
			continue
		var previous: Variant = current.get(id)
		var value: Variant = (Vector3.ZERO if previous == null else previous) + delta if relative else values[id]
		if not _valid_offset(value):
			continue
		if value.is_zero_approx():
			value = null
		if value == previous:
			continue
		before[id] = previous
		after[id] = value
		if previous == null:
			added.append(id)
		elif value == null:
			removed += 1
		if after.size() == MAX_IDS:
			break
	var capacity := mini(MAX_OFFSETS - count, MAX_IDS - current.size()) + removed
	for index in range(added.size() - 1, capacity - 1, -1):
		before.erase(added[index])
		after.erase(added[index])
	if after.is_empty():
		return false
	return _commit({"field": "offsets", "scope": layout, "before": before, "after": after,
		"all": false, "ids": after.keys(), "weight": after.size()})


static func _valid_offset(value: Variant) -> bool:
	return value is Vector3 and value.is_finite() \
		and maxf(maxf(absf(value.x), absf(value.y)), absf(value.z)) <= MAX_OFFSET


## Restore the underlying layout, including the position of any pinned objects.
func reset_offsets(ids: Variant = []) -> bool:
	var updates := {}
	for id: String in _id_set(ids if not ids.is_empty() else offsets()):
		updates[id] = null
	return _edit_map("offsets", updates, layout)


## Derive a continuous radial spread around the visible selection's center.
## The caller reuses the gesture's starting world positions for every preview.
func spread_offsets(ids: Variant, positions: Dictionary, amount: float) -> Dictionary:
	if not is_finite(amount):
		return {}
	amount = clampf(amount, -0.95, 10.0)
	var points := {}
	var center := Vector3.ZERO
	for id: String in _id_set(ids):
		var position: Variant = positions.get(id)
		if position is Vector3 and position.is_finite():
			center += position
			points[id] = position
	if points.size() < 2:
		return {}
	center /= float(points.size())
	var output := {}
	var phase := 0
	for id: String in points:
		phase += 1
		if is_pinned(id):
			continue
		var direction: Vector3 = points[id] - center
		# A small spiral separates coincident points without relying on Git order.
		var angle := phase * 2.399963229728653
		var separation := Vector3(cos(angle), sin(angle), 0.0) * minf(1.0, 0.2 * sqrt(phase))
		output[id] = offset(id) + (direction + separation) * amount
	return output


func set_pins(ids: Variant, enabled: bool) -> bool:
	var updates := {}
	var pins: Dictionary = _active().pins
	for id: String in _id_set(ids):
		if pins.has(id) == enabled:
			continue
		if enabled and pins.size() + updates.size() >= MAX_IDS:
			break
		if not enabled or active_name.is_empty() or members.has(id):
			updates[id] = true if enabled else null
	return _edit_map("pins", updates)


func is_visible(id: String) -> bool:
	if (not active_name.is_empty() and not members.has(id)) or _hidden_groups.has(id):
		return false
	var visibility: Dictionary = _active().visibility
	if visibility.mode == "only":
		return visibility.ids.has(id)
	if visibility.mode == "exclude":
		return not visibility.ids.has(id)
	return true


func is_dimmed(id: String) -> bool:
	var visibility: Dictionary = _active().visibility
	return visibility.mode == "dim" and not visibility.ids.has(id)


## Default appearance for ordinary commits absent from the sparse edit set.
func default_visibility() -> int:
	if not active_name.is_empty() or visibility_mode == "only":
		return 1
	return 2 if visibility_mode == "dim" else 0


func render_ids() -> Array:
	return _tracked_ids(false).keys()


func set_visibility(mode: String, ids: Variant = []) -> bool:
	if mode not in VISIBILITY:
		return false
	var available := {} if mode == "all" else _id_set(ids)
	var before: Dictionary = _active().visibility
	var after := {"mode": mode, "ids": available}
	if before == after:
		return false
	return _commit({"field": "visibility", "before": before, "after": after,
		"all": true, "ids": [], "weight": 1 + before.ids.size() + available.size()})


func invert_visibility() -> bool:
	match visibility_mode:
		"only", "dim": return set_visibility("exclude", _active().visibility.ids)
		"exclude": return set_visibility("only", _active().visibility.ids)
	return false


func restore_visibility() -> bool:
	var updates := {}
	var weight := 1
	for name: String in groups:
		if groups[name].hidden:
			var group: Dictionary = groups[name].duplicate()
			group.hidden = false
			updates[name] = group
			weight += group.ids.size()
	var before: Dictionary = _active().visibility
	if before.mode == "all" and updates.is_empty():
		return false
	var previous_groups := {}
	for name: String in updates:
		previous_groups[name] = groups[name]
	return _commit({"field": "visibility", "before": before, "after": {"mode": "all", "ids": {}},
		"groups_before": previous_groups, "groups_after": updates,
		"all": true, "ids": [], "weight": weight + before.ids.size()})


func create_group(name: String, color: Color, ids: Variant) -> bool:
	name = _name(name)
	if name.is_empty() or groups.has(name) or groups.size() >= MAX_GROUPS or not _valid_color(color):
		return false
	var count := 0
	for group: Dictionary in groups.values():
		count += group.ids.size()
	var keys := _id_set(ids)
	if keys.is_empty() or count + keys.size() > MAX_GROUP_IDS:
		return false
	return _edit_map("groups", {name: {"color": color, "ids": keys, "hidden": false}}, "", true)


func remove_group(name: String) -> bool:
	return _edit_map("groups", {name: null}, "", true)


func set_group_hidden(name: String, enabled: bool) -> bool:
	if not groups.has(name) or groups[name].hidden == enabled:
		return false
	var update: Dictionary = groups[name].duplicate()
	update.hidden = enabled
	return _edit_map("groups", {name: update}, "", true)


static func _valid_color(color: Variant) -> bool:
	return color is Color and is_finite(color.r) and is_finite(color.g) \
		and is_finite(color.b) and is_finite(color.a)


static func _name(value: Variant) -> String:
	return value.strip_edges().left(MAX_NAME) if value is String else ""


func _update_hidden_groups() -> void:
	_hidden_groups.clear()
	for group: Dictionary in groups.values():
		if group.hidden:
			_hidden_groups.merge(group.ids)


func create_workspace(name: String, ids: Variant = []) -> bool:
	name = _name(name)
	if name.is_empty() or _spaces.has(name) or _spaces.size() > MAX_WORKSPACES:
		return false
	var space := _empty_space()
	space.members = _member_insertions(ids, {})
	_spaces[name] = space
	return switch_workspace(name)


func workspace_names() -> Array:
	var names := _spaces.keys()
	names.erase("")
	return names


func rename_workspace(name: String) -> bool:
	name = _name(name)
	if name.is_empty() or active_name.is_empty() or _spaces.has(name):
		return false
	_spaces[name] = _active()
	_spaces.erase(active_name)
	if _histories.has(active_name):
		_histories[name] = _histories[active_name]
		_histories.erase(active_name)
	active_name = name
	changed.emit([], true)
	return true


func switch_workspace(name: String) -> bool:
	if name == active_name or not _spaces.has(name):
		return false
	active_name = name
	_update_hidden_groups()
	changed.emit([], true)
	return true


## Keep the named workspace data, but release the command history of the closed view.
func close_workspace() -> bool:
	if active_name.is_empty():
		return false
	_histories.erase(active_name)
	return switch_workspace("")


func add_members(ids: Variant) -> bool:
	if active_name.is_empty():
		return false
	return _edit_map("members", _member_insertions(ids, members))


## Stable slot for the workbench's base position. Removing a member leaves a hole.
func member_slot(id: String) -> int:
	return members.get(id, -1)


static func _member_insertions(ids: Variant, current: Dictionary) -> Dictionary:
	var occupied := PackedByteArray()
	occupied.resize(MAX_IDS)
	for slot: int in current.values():
		occupied[slot] = 1
	var updates := {}
	var next_slot := 0
	for id: String in _id_set(ids):
		if current.has(id):
			continue
		while next_slot < MAX_IDS and occupied[next_slot] == 1:
			next_slot += 1
		if next_slot >= MAX_IDS:
			break
		updates[id] = next_slot
		next_slot += 1
	return updates


func remove_members(ids: Variant) -> bool:
	if active_name.is_empty():
		return false
	var updates := {}
	for id: String in _id_set(ids):
		updates[id] = null
	return _edit_map("members", updates)


func set_marker(id: String, title: String, notes: String) -> bool:
	if not valid_id(id) or (not markers.has(id) and markers.size() >= MAX_MARKERS):
		return false
	title = _name(title)
	notes = notes.left(MAX_NOTES)
	var value: Variant = null if title.is_empty() and notes.is_empty() else {"title": title, "notes": notes}
	return _edit_map("markers", {id: value})


func pin_change(commit: String, base: String, raw: PackedByteArray) -> bool:
	return _add_change(commit, base, raw, "file")


func add_change_structure(commit: String, base: String) -> bool:
	return _add_change(commit, base, PackedByteArray(), "structure")


func remove_change(key: String) -> bool:
	return _edit_map("changes", {key: null}, "", true)


func _add_change(commit: String, base: String, raw: PackedByteArray, kind: String) -> bool:
	if not _valid_change(commit, base, raw, kind) or changes.size() >= MAX_CHANGES:
		return false
	var size := raw.size()
	for value: Dictionary in changes.values():
		size += value.path.size()
	if size > MAX_CHANGE_BYTES:
		return false
	return _edit_map("changes", {_change_key(commit, base, raw):
		{"commit": commit, "base": base, "path": raw.duplicate(), "kind": kind}}, "", true)


static func _valid_change(commit: Variant, base: Variant, raw: Variant, kind: Variant) -> bool:
	return valid_id(commit) and (base == "" or (valid_id(base) and commit.length() == base.length())) \
		and raw is PackedByteArray and raw.size() <= MAX_PATH \
		and ((kind == "file" and not raw.is_empty() and raw.find(0) == -1) \
		or (kind == "structure" and raw.is_empty()))


static func _change_key(commit: String, base: String, raw: PackedByteArray) -> String:
	var path := "" if raw.is_empty() else Marshalls.raw_to_base64(raw).sha256_text()
	return commit + ":" + base + ":" + path


## Supply a resolver with the semantics of the current repository window or snapshot.
func missing_ids(resolve: Callable) -> Array:
	var missing: Array = []
	for id: String in _tracked_ids(true):
		if not resolve.call(id):
			missing.append(id)
	return missing


## Full IDs from members, markers, changes and saved edits in the active workspace.
func tracked_ids() -> Array:
	return _tracked_ids(true).keys()


func _tracked_ids(all_scopes: bool) -> Dictionary:
	var space := _active()
	var tracked: Dictionary = space.members.duplicate()
	for key: String in ["markers", "pins", "selection"]:
		tracked.merge(space[key])
	if all_scopes:
		for positions: Dictionary in space.offsets.values():
			tracked.merge(positions)
	else:
		tracked.merge(offsets())
	for group: Dictionary in groups.values():
		tracked.merge(group.ids)
	tracked.merge(space.visibility.ids)
	for change: Dictionary in space.changes.values():
		tracked[change.commit] = true
		if all_scopes and not change.base.is_empty():
			tracked[change.base] = true
	return tracked


func _edit_map(field: String, updates: Dictionary, scope := "", all := false) -> bool:
	var target: Dictionary = offsets() if field == "offsets" else _active()[field]
	var before := {}
	var after := {}
	var weight := 0
	for key: String in updates:
		var previous: Variant = target.get(key)
		var next: Variant = updates[key]
		if next != previous:
			before[key] = previous
			after[key] = next
			weight += 1
			if field == "groups":
				weight += (0 if previous == null else previous.ids.size()) + (0 if next == null else next.ids.size())
	if after.is_empty():
		return false
	return _commit({"field": field, "scope": scope, "before": before, "after": after,
		"all": all, "ids": [] if all else after.keys(), "weight": weight})


func _history() -> Dictionary:
	if not _histories.has(active_name):
		_histories[active_name] = {"undo": [], "redo": [], "entries": 0}
	return _histories[active_name]


func _commit(edit: Dictionary) -> bool:
	var history := _history()
	for previous: Dictionary in history.redo:
		history.entries -= previous.weight
	history.redo.clear()
	while not history.undo.is_empty() and (history.undo.size() >= HISTORY_LENGTH \
		or history.entries + edit.weight > HISTORY_ENTRIES):
		var previous: Dictionary = history.undo.pop_front()
		history.entries -= previous.weight
	history.undo.append(edit)
	history.entries += edit.weight
	_apply(edit, "after")
	return true


func _apply(edit: Dictionary, direction: String) -> void:
	var space := _active()
	match edit.field:
		"visibility":
			space.visibility = edit[direction]
			if edit.has("groups_" + direction):
				space.groups.merge(edit["groups_" + direction], true)
				_update_hidden_groups()
		"offsets":
			var target: Dictionary = space.offsets.get(edit.scope, {})
			_patch(target, edit[direction])
			if target.is_empty():
				space.offsets.erase(edit.scope)
			else:
				space.offsets[edit.scope] = target
		_:
			_patch(space[edit.field], edit[direction])
			if edit.field == "groups":
				_update_hidden_groups()
			elif edit.field == "members":
				for id: String in edit.ids:
					if not members.has(id):
						selection.erase(id)
	changed.emit(edit.ids, edit.all)


static func _patch(target: Dictionary, entries: Dictionary) -> void:
	for key: String in entries:
		if entries[key] == null:
			target.erase(key)
		else:
			target[key] = entries[key]


func can_undo() -> bool:
	return _histories.has(active_name) and not _histories[active_name].undo.is_empty()


func can_redo() -> bool:
	return _histories.has(active_name) and not _histories[active_name].redo.is_empty()


func undo() -> bool:
	if not can_undo():
		return false
	var history := _history()
	var edit: Dictionary = history.undo.pop_back()
	history.redo.append(edit)
	_apply(edit, "before")
	return true


func redo() -> bool:
	if not can_redo():
		return false
	var history := _history()
	var edit: Dictionary = history.redo.pop_back()
	history.undo.append(edit)
	_apply(edit, "after")
	return true


func observation() -> Dictionary:
	return _active().observation.duplicate(true)


func set_observation(state: Dictionary) -> void:
	_active().observation = state.duplicate(true)


func save_repository(state: Dictionary = {}) -> Error:
	if not state.is_empty():
		set_observation(state)
	return _store.save({"spaces": _spaces, "active": active_name, "layout": layout, "research": _research})


func research_state() -> Dictionary:
	return {"data": _research.duplicate(true), "error": _repository_error}


func named_workbench(name: String) -> Dictionary:
	return _spaces.get(name, {}).duplicate(true) if not name.is_empty() else {}


## Records and imported workbenches share one replacement of the local workspace file.
func save_research_state(data: Dictionary, imported: Dictionary, persist: bool) -> Error:
	if _repository_error != OK:
		return _repository_error
	if _spaces.size() - 1 + imported.size() > MAX_WORKSPACES:
		return ERR_PARAMETER_RANGE_ERROR
	var previous := _spaces
	var staged := previous.duplicate()
	for name: String in imported:
		if name.is_empty() or _name(name) != name or staged.has(name):
			return ERR_ALREADY_EXISTS
		staged[name] = _restore_space(imported[name], false)
	var prior_research := _research
	_research = data.duplicate(true)
	_spaces = staged
	var error := save_repository() if persist else OK
	if error != OK:
		_research = prior_research
		_spaces = previous
	elif not imported.is_empty():
		changed.emit([], true)
	return error


func load_repository(identity: String, preserve_on_error := false) -> Error:
	var result: Dictionary = _store.load(identity)
	if result.error != OK and preserve_on_error:
		return result.error
	_spaces = {"": _empty_space()}
	_histories.clear()
	_research = {}
	_repository_error = result.error
	active_name = ""
	layout = "river"
	if not result.data.is_empty():
		_restore(result.data)
	_update_hidden_groups()
	changed.emit([], true)
	return result.error


func _restore(data: Dictionary) -> void:
	if data.get("research") is Dictionary:
		_research = data.research
	if data.get("spaces") is Dictionary:
		for key: Variant in data.spaces:
			var name := _name(key)
			if not (key is String and key == name) or (not name.is_empty() and _spaces.size() > MAX_WORKSPACES):
				continue
			if data.spaces[key] is Dictionary:
				_spaces[name] = _restore_space(data.spaces[key], name.is_empty())
	if data.get("active") is String and _spaces.has(data.active):
		active_name = data.active
	if data.get("layout") is String and not _name(data.layout).is_empty():
		layout = _name(data.layout)


func _restore_space(saved: Dictionary, main: bool) -> Dictionary:
	var space := _empty_space()
	space.members = {} if main else _restore_members(saved.get("members"))
	space.selection = _id_set(saved.get("selection"))
	if not main:
		for id: String in space.selection.keys():
			if not space.members.has(id):
				space.selection.erase(id)
	space.pins = _id_set(saved.get("pins"))
	var visibility: Variant = saved.get("visibility")
	if visibility is Dictionary and visibility.get("mode") in VISIBILITY:
		space.visibility = {"mode": visibility.mode, "ids": _id_set(visibility.get("ids"))}
	if saved.get("observation") is Dictionary:
		space.observation = saved.observation
	_restore_offsets(saved.get("offsets"), space.offsets)
	_restore_groups(saved.get("groups"), space.groups)
	_restore_changes(saved.get("changes"), space.changes)
	if saved.get("markers") is Dictionary:
		for id: Variant in saved.markers:
			var value: Variant = saved.markers[id]
			if not valid_id(id) or not value is Dictionary:
				continue
			var notes: Variant = value.get("notes")
			space.markers[id] = {"title": _name(value.get("title")), "notes": notes.left(MAX_NOTES) if notes is String else ""}
			if space.markers.size() == MAX_MARKERS:
				break
	return space


static func _restore_members(saved: Variant) -> Dictionary:
	if not saved is Dictionary:
		return {}
	var slots := {}
	var occupied := PackedByteArray()
	occupied.resize(MAX_IDS)
	var ids := _id_set(saved)
	for id: String in ids:
		var slot: Variant = saved[id]
		if slot is int and slot >= 0 and slot < MAX_IDS and occupied[slot] == 0:
			slots[id] = slot
			occupied[slot] = 1
	slots.merge(_member_insertions(ids, slots))
	return slots


func _restore_offsets(saved: Variant, target: Dictionary) -> void:
	if not saved is Dictionary:
		return
	var total := 0
	for scope: Variant in saved:
		var name := _name(scope)
		if name.is_empty() or name != scope or not saved[scope] is Dictionary:
			continue
		var positions := {}
		for id: Variant in saved[scope]:
			var value: Variant = saved[scope][id]
			if valid_id(id) and _valid_offset(value) and not value.is_zero_approx():
				positions[id] = value
				total += 1
				if positions.size() == MAX_IDS or total == MAX_OFFSETS:
					break
		if not positions.is_empty():
			target[scope] = positions
		if target.size() == MAX_SCOPES or total == MAX_OFFSETS:
			break


func _restore_groups(saved: Variant, target: Dictionary) -> void:
	if not saved is Dictionary:
		return
	var total := 0
	for key: Variant in saved:
		var name := _name(key)
		var value: Variant = saved[key]
		if name.is_empty() or key != name or not value is Dictionary or not _valid_color(value.get("color")):
			continue
		var ids := _id_set(value.get("ids"))
		if ids.is_empty() or total + ids.size() > MAX_GROUP_IDS:
			continue
		target[name] = {"color": value.color, "ids": ids, "hidden": value.get("hidden") == true}
		total += ids.size()
		if target.size() == MAX_GROUPS:
			break


func _restore_changes(saved: Variant, target: Dictionary) -> void:
	if not saved is Dictionary:
		return
	var total := 0
	for value: Variant in saved.values():
		if not value is Dictionary or not _valid_change(value.get("commit"), value.get("base"), value.get("path"), value.get("kind")):
			continue
		if total + value.path.size() > MAX_CHANGE_BYTES:
			continue
		var key := _change_key(value.commit, value.base, value.path)
		target[key] = {"commit": value.commit, "base": value.base, "path": value.path, "kind": value.kind}
		total += value.path.size()
		if target.size() == MAX_CHANGES:
			break
