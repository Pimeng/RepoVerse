extends RefCounted
## Uses sparse row attributes and one batch for displaced commits and their recorded parent edges.

const Batches = preload("res://components/spatial/mesh_batches.gd")
const HIDDEN := 1
const DIMMED := 2
const SELECTED := 4
const DRAGGED := 8
const DETACHED := 16
const PINNED := 32

var entries := {}
var rows := PackedInt32Array()
var drag := Vector3.ZERO
var default_flags := 0
var internal := false
var limited := false
var route_count := 0
var edge_rows := PackedVector2Array()
var _texture: ImageTexture
var _mask := 255
var _nodes: MultiMeshInstance3D
var _edges: MeshInstance3D
var _node_material: ShaderMaterial
var _edge_material: ShaderMaterial
var _route_bounds := AABB()
var _node_bounds := AABB()
var _offset_min := Vector3.ZERO
var _offset_max := Vector3.ZERO

func initialize(world: Variant) -> void:
	_node_material = world._node_material.duplicate()
	_edge_material = world._edge_material.duplicate()
	_node_material.set_shader_parameter("workspace_pass", true)
	_edge_material.set_shader_parameter("workspace_pass", true)

func update(world: Variant, data: Dictionary, fallback: int, restricted: bool) -> void:
	var detached := PackedInt32Array()
	_offset_min = Vector3.ZERO
	_offset_max = Vector3.ZERO
	for row: int in data:
		var record: Array = data[row]
		if (int(record[0]) & DETACHED) != 0:
			detached.append(row)
			_offset_min = _offset_min.min(record[1])
			_offset_max = _offset_max.max(record[1])
	entries = data
	default_flags = fallback
	var replace_geometry := rows != detached or internal != restricted
	rows = detached
	internal = restricted
	if data.is_empty():
		_texture = null
	else:
		_upload(data)
	bind(world)
	if replace_geometry:
		_build_geometry(world)
	_update_bounds()

func bind(world: Variant) -> void:
	for material: ShaderMaterial in [world._node_material, world._edge_material, _node_material, _edge_material]:
		material.set_shader_parameter("workspace_active", _texture != null)
		material.set_shader_parameter("workspace_internal", internal)
		material.set_shader_parameter("workspace_default", default_flags)
		material.set_shader_parameter("workspace_mask", _mask)
		material.set_shader_parameter("workspace_rows", _texture)

func parameter(key: StringName, value: Variant) -> void:
	_node_material.set_shader_parameter(key, value)
	_edge_material.set_shader_parameter(key, value)

func node_parameter(key: StringName, value: Variant) -> void:
	_node_material.set_shader_parameter(key, value)

func edge_parameter(key: StringName, value: Variant) -> void:
	_edge_material.set_shader_parameter(key, value)

func set_drag(world: Variant, delta: Vector3) -> void:
	drag = delta
	for material: ShaderMaterial in [world._node_material, world._edge_material, _node_material, _edge_material]:
		material.set_shader_parameter("workspace_drag", drag)
	_update_bounds()

func offset(row: int) -> Vector3:
	var record: Array = entries.get(row, [])
	if record.is_empty():
		return Vector3.ZERO
	return record[1] + (drag if (int(record[0]) & DRAGGED) != 0 else Vector3.ZERO)

func flags(row: int) -> int:
	var record: Array = entries.get(row, [])
	return default_flags if record.is_empty() else int(record[0])

func clear(world: Variant) -> void:
	entries.clear()
	rows.clear()
	default_flags = 0
	internal = false
	set_drag(world, Vector3.ZERO)
	_build_geometry(world)
	_texture = null
	bind(world)

func _upload(data: Dictionary) -> void:
	var capacity := 256
	while capacity < data.size() * 4:
		capacity *= 2
	while not _try_upload(data, capacity):
		capacity *= 2

func _try_upload(data: Dictionary, capacity: int) -> bool:
	var values := PackedFloat32Array()
	values.resize(capacity * 8)
	var last := capacity - 1
	for row: int in data:
		var slot := ((row * 2654435761) ^ (row >> 9)) & last
		var attempts := 0
		while values[slot * 8] != 0.0 and attempts < 32:
			slot = (slot + 1) & last
			attempts += 1
		if attempts == 32:
			return false
		var at := slot * 8
		var record: Array = data[row]
		var point: Vector3 = record[1]
		values[at] = float(row + 1)
		values[at + 1] = float(record[0])
		values[at + 2] = float(record[2])
		values[at + 4] = point.x
		values[at + 5] = point.y
		values[at + 6] = point.z
	_mask = last
	var image := Image.create_from_data(256, capacity / 128, false, Image.FORMAT_RGBAF, values.to_byte_array())
	if _texture != null and _texture.get_height() == image.get_height():
		_texture.update(image)
	else:
		_texture = ImageTexture.create_from_image(image)
	return true

func _build_geometry(world: Variant) -> void:
	for batch: Node3D in [_nodes, _edges]:
		if is_instance_valid(batch):
			world._stage.remove_child(batch)
			batch.queue_free()
	_nodes = null
	_edges = null
	limited = false
	route_count = 0
	edge_rows.clear()
	if rows.is_empty():
		return
	var points: PackedVector3Array = world.positions
	_node_bounds = AABB(points[rows[0]], Vector3.ZERO)
	for row in rows:
		_node_bounds = _node_bounds.expand(points[row])
	_nodes = Batches.nodes(world._quad, _node_material, _node_bounds, rows, points, world._color_keys, world._flags)
	world._stage.add_child(_nodes)
	if not world.workspace_edges.is_valid():
		return
	var routes: Dictionary = world.workspace_edges.call(rows, internal)
	edge_rows = routes.get("ends", PackedVector2Array())
	var paths: PackedVector3Array = routes.get("points", PackedVector3Array())
	limited = routes.get("limited", false)
	route_count = edge_rows.size()
	if not paths.is_empty():
		_route_bounds = AABB(paths[0], Vector3.ZERO)
		for point in paths:
			_route_bounds = _route_bounds.expand(point)
		_edges = Batches.edges(_edge_material, edge_rows, paths)
		world._stage.add_child(_edges)

func _update_bounds() -> void:
	var minimum := _offset_min + drag.min(Vector3.ZERO)
	var maximum := _offset_max + drag.max(Vector3.ZERO)
	if is_instance_valid(_nodes):
		_nodes.multimesh.custom_aabb = _shifted_bounds(_node_bounds, minimum, maximum)
	if is_instance_valid(_edges):
		_edges.custom_aabb = _shifted_bounds(_route_bounds, minimum, maximum)

static func _shifted_bounds(bounds: AABB, minimum: Vector3, maximum: Vector3) -> AABB:
	return AABB(bounds.position + minimum, bounds.size + maximum - minimum).grow(3.0)
