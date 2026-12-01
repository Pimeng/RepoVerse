extends RefCounted

static func hits(world: Variant, point: Vector2, current_only := false) -> Array[Dictionary]:
	var hits_list: Array[Dictionary] = []
	if world.positions.is_empty() or not Rect2(Vector2.ZERO, world.size).has_point(point):
		return hits_list
	var camera: Camera3D = world.camera
	var direction := camera.project_ray_normal(point)
	var origin := camera.project_ray_origin(point)
	var tolerance := maxf(9.0, 8.0 * world._node_size)
	var broad_radius := maxf(tolerance, 13.0 * world._node_size)
	var spread := 2.0 * tan(deg_to_rad(camera.fov * 0.5)) * broad_radius / maxf(1.0, world.size.y)
	var chunks := PackedInt32Array()
	var native_index: bool = world.spatial_candidates.is_valid()
	if native_index and not world.edits.internal:
		chunks = world.spatial_candidates.call(origin, direction, camera.far, 0.24, spread)
	elif not world.edits.internal:
		for index: int in world._detail_visible:
			var bounds: AABB = world._chunks[index].bounds
			var padding := spread * (origin.distance_to(bounds.get_center()) + bounds.size.length()) + 0.24
			if bounds.grow(padding).intersects_segment(origin, origin + direction * camera.far) != null:
				chunks.append(index)
	var seen := {}
	for index in chunks:
		if world._detail_visible.has(index) and world._detail.has(index):
			for row: int in world._chunks[index].rows:
				_consider(world, row, false, point, tolerance, hits_list, seen, current_only)
	for row: int in world._priority_rows:
		_consider(world, row, false, point, tolerance, hits_list, seen, current_only)
	for row: int in world.edits.rows:
		_consider(world, row, false, point, tolerance, hits_list, seen, current_only)
	var group_ids: PackedInt32Array = chunks if native_index else world._overview_ids
	if world.edits.internal:
		group_ids = PackedInt32Array()
	for id in group_ids:
		if world._overview_lookup.has(id) and world._is_row_visible(world._overview_lookup[id]):
			_consider(world, id, true, point, tolerance, hits_list, seen, current_only)
	hits_list.sort_custom(_before)
	return hits_list

static func _consider(world: Variant, id: int, group: bool, point: Vector2, tolerance: float,
		results: Array[Dictionary], seen: Dictionary, current_only: bool) -> void:
	if not group and (seen.has(id) or not world._is_row_visible(id)):
		return
	var shader_row: int = world._overview_lookup[id] if group else id
	var future: bool = world._cursor >= 0 and shader_row < world._ranks.size() and world._ranks[shader_row] >= world._cursor
	if current_only and future:
		return
	var p: Vector3 = world._chunks[id].center if group else world.position_for_row(id)
	var screen: Vector2 = world._project(p)
	if screen == world.NO_POINT:
		return
	var delta := screen - point
	if delta.length_squared() > maxf(tolerance, 13.0 * world._node_size) ** 2:
		return
	var depth: float = (world.camera.position - p).dot(world.camera.basis.z)
	var width: float = clampf(world.size.y * 0.78 / maxf(1.0, depth), 4.7, 16.0) * world._node_size
	var diamond := group
	if group:
		width = 8.5 * world._node_size
	else:
		var flag: int = world._flags[id] if id < world._flags.size() else 0
		diamond = (flag & 4) != 0 and (flag & 1) == 0
		if flag != 0:
			width = maxf(width, 10.0 * world._node_size)
		if world._selected == id or world._pin_rows.has(id):
			width = maxf(width * 1.3, 14.0)
			if world._selected == id:
				width *= lerpf(0.8, 1.0, world._selection_phase)
			depth -= 0.08
		elif world._hover == id:
			width = maxf(width * 1.25, 11.0)
			depth -= 0.08
	var distance := delta.length()
	var shape_distance := (absf(delta.x) + absf(delta.y)) * 0.86 if diamond else distance
	var covered := shape_distance < width * 0.49
	if covered and future:
		if world._future_mode == 2:
			covered = shape_distance >= width * 0.31
		elif world._future_mode == 1:
			covered = (floori(point.x) + floori(world.size.y) - 1 - floori(point.y)) % 2 != 0
	if not covered and distance > tolerance:
		return
	if not group:
		seen[id] = true
	var hit := {"depth": depth, "distance": distance, "covered": covered, "id": id}
	hit["chunk" if group else "row"] = id
	results.append(hit)

static func _before(a: Dictionary, b: Dictionary) -> bool:
	if a.covered != b.covered:
		return a.covered
	# Use depth for overlapping painted markers and distance for empty pixels
	# within the pointing tolerance. Full ties remain stable for cycling.
	if a.covered and a.depth != b.depth:
		return a.depth < b.depth
	if a.distance != b.distance:
		return a.distance < b.distance
	if a.depth != b.depth:
		return a.depth < b.depth
	if a.has("row") != b.has("row"):
		return a.has("row")
	return a.id < b.id

static func box_rows(world: Variant, box: Rect2, limit: int) -> PackedInt32Array:
	var seen := {}
	var candidates: Array[Dictionary] = []
	var padded := box.grow(24.0)
	for row: int in world._priority_rows:
		_box_candidate(world, row, padded, seen, candidates)
	for row: int in world.edits.rows:
		_box_candidate(world, row, padded, seen, candidates)
	if not world.edits.internal:
		for index: int in world._detail_visible:
			if not world._detail.has(index):
				continue
			var chunk: Dictionary = world._chunks[index]
			if _intersects_box(world.camera, chunk.bounds, padded):
				for row: int in chunk.rows:
					_box_candidate(world, row, padded, seen, candidates)
		for index: int in world._overview_ids:
			var row: int = world._overview_lookup[index]
			if world._is_row_visible(row) and not _is_future(world, row):
				var center: Vector3 = world._chunks[index].center
				var point: Vector2 = world._project(center)
				if point != world.NO_POINT and padded.has_point(point):
					var depth: float = (world.camera.position - center).dot(world.camera.basis.z)
					candidates.append({"row": -1, "screen": point, "depth": depth, "radius": 4.0 * world._node_size})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.depth < b.depth)
	# Each marker can occlude centers at most one cell away. Size cells to the
	# actual markers so dense detail does not put dozens of small points in each bin.
	var cell_size := 4.0
	for item: Dictionary in candidates:
		cell_size = maxf(cell_size, item.radius)
	var front := {}
	var selected := PackedInt32Array()
	# Compare centers with nearer painted markers in neighbouring screen cells.
	# This uses bounded detail/overlay rows and does not pick through an aggregate.
	for item: Dictionary in candidates:
		var cell := Vector2i(Vector2(item.screen) / cell_size)
		var occluded := false
		for x in range(-1, 2):
			for y in range(-1, 2):
				for nearer: Dictionary in front.get(cell + Vector2i(x, y), []):
					if Vector2(item.screen).distance_squared_to(nearer.screen) < float(nearer.radius) ** 2:
						occluded = true
						break
				if occluded:
					break
			if occluded:
				break
		if not occluded:
			if not front.has(cell):
				front[cell] = []
			front[cell].append(item)
			if item.row >= 0 and box.has_point(item.screen):
				selected.append(item.row)
				if selected.size() >= limit:
					break
	return selected

# In front of the near plane, the projected corners bound the entire convex chunk.
# Keep near-plane intersections for the point test. Edited rows were tested separately.
static func _intersects_box(camera: Camera3D, bounds: AABB, padded: Rect2) -> bool:
	var low := Vector2.INF
	var high := -Vector2.INF
	for i in 8:
		var corner := bounds.get_endpoint(i)
		if (camera.position - corner).dot(camera.basis.z) <= camera.near:
			return true
		var pixel := camera.unproject_position(corner)
		low = low.min(pixel)
		high = high.max(pixel)
	return Rect2(low, high - low).grow(1.0).intersects(padded, true)

static func _box_candidate(world: Variant, row: int, padded: Rect2, seen: Dictionary,
		candidates: Array[Dictionary]) -> void:
	if seen.has(row) or not world._is_row_visible(row) or _is_future(world, row):
		return
	seen[row] = true
	var point: Vector2 = world.screen_position_for_row(row)
	if point == world.NO_POINT or not padded.has_point(point):
		return
	var depth: float = (world.camera.position - world.position_for_row(row)).dot(world.camera.basis.z)
	var radius: float = 0.49 * clampf(world.size.y * 0.78 / maxf(1.0, depth), 4.7, 16.0) * world._node_size
	if world._flags[row] != 0:
		radius = maxf(radius, 4.9 * world._node_size)
	if world._selected == row or world._pin_rows.has(row):
		radius = maxf(radius * 1.3, 6.86)
		depth -= 0.08
	candidates.append({"row": row, "screen": point, "depth": depth, "radius": radius})

static func _is_future(world: Variant, row: int) -> bool:
	return world._cursor >= 0 and row < world._ranks.size() and world._ranks[row] >= world._cursor
