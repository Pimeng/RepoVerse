extends RefCounted

const TowerMaterial = preload("res://components/code_world/towers.gdshader")
const Palette = preload("res://components/code_world/palette.gd")

var stage: Node3D
var mesh: BoxMesh
var cells := {}
var items := {}
var animation: Array[Dictionary] = []
var upload_count := 0

func initialize(parent: Node3D) -> void:
	stage = parent
	mesh = BoxMesh.new()
	var material := ShaderMaterial.new()
	material.shader = TowerMaterial
	mesh.material = material

func clear() -> void:
	for cell: Dictionary in cells.values():
		cell.node.free()
	cells.clear()
	items.clear()
	animation.clear()
	upload_count = 0

func _transform(box: AABB) -> Transform3D:
	return Transform3D(Basis.from_scale(box.size), box.get_center())

func _flat(box: AABB) -> AABB:
	var small := Vector3(box.size.x * 0.025, 0.015, box.size.z * 0.025)
	return AABB(Vector3(box.get_center().x - small.x * 0.5, box.position.y, box.get_center().z - small.z * 0.5), small)

static func tint(base: Color, key: String, analysis: Dictionary, selected: bool, dim: bool) -> Color:
	var color := base
	if not analysis.is_empty():
		color = analysis.pending_color if analysis.pending else analysis.colors.get(key, analysis.unknown_color)
	if selected:
		return color.lerp(Color.WHITE, 0.62)
	return color.darkened(0.72) if dim else color

func recolor(analysis: Dictionary, selection: Dictionary, dim: bool) -> void:
	var no_analysis := {}
	for cell: Dictionary in cells.values():
		var batch: MultiMesh = cell.node.multimesh
		var slots: Array = cell.slots
		for i in slots.size():
			var item: Dictionary = slots[i]
			var color := tint(item.base_tint, item.analysis_key, no_analysis if item.old else analysis,
				selection.has(item.identity), dim)
			if item.current_tint != color:
				item.current_tint = color
				item.tint = color
				batch.set_instance_color(i, color)

func apply(records: Array[Dictionary], animate: bool) -> void:
	animation.clear()
	var groups := {}
	var latest := {}
	for item: Dictionary in records:
		var center: Vector3 = item.box.get_center()
		var cell_id := Vector2i(floori(center.x / 24.0), floori(center.z / 24.0))
		if not groups.has(cell_id):
			groups[cell_id] = []
		groups[cell_id].append(item)
		latest[item.key] = item
	for cell_id: Vector2i in cells.keys():
		if not groups.has(cell_id):
			cells[cell_id].node.free()
			cells.erase(cell_id)
	for cell_id: Vector2i in groups:
		var group: Array = groups[cell_id]
		if not cells.has(cell_id):
			var node := MultiMeshInstance3D.new()
			var batch := MultiMesh.new()
			batch.transform_format = MultiMesh.TRANSFORM_3D
			batch.use_colors = true
			batch.use_custom_data = true
			batch.mesh = mesh
			node.multimesh = batch
			stage.add_child(node)
			cells[cell_id] = {"node": node, "slots": []}
		var cell: Dictionary = cells[cell_id]
		var instances: MultiMesh = cell.node.multimesh
		# Power-of-two capacity lets a small insertion reuse the district buffer.
		var resized := instances.instance_count < group.size()
		if resized:
			instances.instance_count = nearest_po2(group.size())
		instances.visible_instance_count = group.size()
		var bounds: AABB = group[0].box
		var old_slots: Array = cell.slots
		for i in group.size():
			var item: Dictionary = group[i]
			var box: AABB = item.box
			var start := box
			var end := box
			var tint: Color = item.tint
			var start_tint := tint
			if animate:
				var previous: Dictionary = items.get(item.old_key, {})
				if not previous.is_empty():
					start = previous.current
				elif item.status == "added" or item.status == "renamed":
					start = _flat(box)
				if item.gone:
					end = _flat(box)
				if item.status != "unchanged":
					start_tint = item.change_tint
			item.current = start
			item.current_tint = start_tint
			if animate and (start != end or start_tint != tint):
				animation.append({"item": item, "batch": instances, "slot": i, "start": start,
					"end": end, "from_color": start_tint, "to_color": tint})
			# A new snapshot still sends metadata for every object on the page.
			# Only changed slot contents are uploaded.
			if resized or i >= old_slots.size() or old_slots[i].current != start:
				instances.set_instance_transform(i, _transform(start))
				upload_count += 1
			if resized or i >= old_slots.size() or old_slots[i].current_tint != start_tint:
				instances.set_instance_color(i, start_tint)
			if resized or i >= old_slots.size() or old_slots[i].kind != item.kind:
				instances.set_instance_custom_data(i, Color(1.0 if Palette.is_dir(item.kind) else 0.0, 0, 0))
			bounds = bounds.merge(start).merge(end)
		cell.slots = group
		cell.bounds = bounds
		instances.custom_aabb = bounds
	items = latest

func interpolate(weight: float) -> void:
	for motion: Dictionary in animation:
		var a: AABB = motion.start
		var b: AABB = motion.end
		var box := AABB(a.position.lerp(b.position, weight), a.size.lerp(b.size, weight))
		var tint: Color = motion.from_color.lerp(motion.to_color, weight)
		var item: Dictionary = motion.item
		item.current = box
		item.current_tint = tint
		motion.batch.set_instance_transform(motion.slot, _transform(box))
		motion.batch.set_instance_color(motion.slot, tint)

func pick(camera: Camera3D, point: Vector2) -> Dictionary:
	var origin := camera.project_ray_origin(point)
	var direction := camera.project_ray_normal(point)
	var distance := INF
	var nearest := {}
	for cell: Dictionary in cells.values():
		if cell.bounds.intersects_ray(origin, direction) == null:
			continue
		for item: Dictionary in cell.slots:
			var hit: Variant = item.current.intersects_ray(origin, direction)
			if hit == null:
				continue
			var d := origin.distance_squared_to(hit)
			if d < distance:
				distance = d
				nearest = item
	return nearest

func box_keys(camera: Camera3D, rect: Rect2) -> Dictionary:
	var found := {}
	for cell: Dictionary in cells.values():
		if not _in_marquee(camera, cell.bounds, rect):
			continue
		for item: Dictionary in cell.slots:
			var center: Vector3 = item.current.get_center()
			if not camera.is_position_behind(center) and rect.has_point(camera.unproject_position(center)):
				found[item.identity] = true
	return found

func _in_marquee(camera: Camera3D, box: AABB, area: Rect2) -> bool:
	var first := box.get_endpoint(0)
	var projected := Rect2(camera.unproject_position(first), Vector2.ZERO)
	for i in 8:
		var corner := box.get_endpoint(i)
		# A cell crossing the eye plane can project outside its corner rectangle.
		if camera.is_position_behind(corner):
			return true
		projected = projected.expand(camera.unproject_position(corner))
	return projected.intersects(area, true)
