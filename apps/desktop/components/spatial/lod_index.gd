extends RefCounted

const Camera = preload("res://components/spatial/camera.gd")
var _coarse: Array[Dictionary] = []

# Rust emits spatially adjacent leaf chunks consecutively. Cull whole runs
# before evaluating their individual screen-space LOD or crossing-edge budget.
func index_chunks(chunks: Array) -> void:
	_coarse.clear()
	for start in range(0, chunks.size(), 32):
		var end := mini(start + 32, chunks.size())
		var bounds: AABB = chunks[start].bounds
		var edges: AABB = chunks[start].get("edge_bounds", bounds)
		for i in range(start + 1, end):
			bounds = bounds.merge(chunks[i].bounds)
			edges = edges.merge(chunks[i].get("edge_bounds", chunks[i].bounds))
		_coarse.append({"start": start, "end": end, "bounds": bounds, "edges": edges})

func visible_blocks(camera: Camera, planes: Array[Plane], focal: float, crossing := false) -> PackedInt32Array:
	var result := PackedInt32Array()
	for block in _coarse:
		var bounds: AABB = block.edges if crossing else block.bounds
		var depth := camera.position.distance_to(bounds.get_center()) + bounds.size.length() * 0.5
		var margin := 2.0 if crossing else maxf(1.0, depth * 14.0 / maxf(1.0, focal))
		if crossing and (bounds.position - camera.pivot).max(camera.pivot - bounds.end).max(Vector3.ZERO).length() >= camera.distance * 1.7:
			continue
		if in_frustum(bounds, planes, margin):
			for i in range(block.start, block.end):
				result.append(i)
	return result

static func in_frustum(bounds: AABB, planes: Array[Plane], margin: float) -> bool:
	var center := bounds.get_center()
	var half := bounds.size * 0.5
	for plane in planes:
		var radius := plane.normal.abs().dot(half)
		if plane.distance_to(center) > radius + margin:
			return false
	return true
