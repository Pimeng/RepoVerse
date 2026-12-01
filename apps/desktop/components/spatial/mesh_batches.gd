extends RefCounted

const AGGREGATE := 128

static func nodes(mesh: QuadMesh, material: ShaderMaterial, bounds: AABB, rows: PackedInt32Array,
		points: PackedVector3Array, encoding: Array[PackedInt32Array], flags: PackedByteArray,
		centers := PackedVector3Array()) -> MultiMeshInstance3D:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = mesh
	multimesh.instance_count = rows.size()
	multimesh.custom_aabb = bounds.grow(maxf(3.0, bounds.size.length() * 0.006))
	var values := PackedFloat32Array()
	values.resize(rows.size() * 20)
	var is_overview := not centers.is_empty()
	for i in rows.size():
		var row := rows[i]
		var point := centers[i] if is_overview else points[row]
		var start := i * 20
		values[start] = 1.0
		values[start + 3] = point.x
		values[start + 5] = 1.0
		values[start + 7] = point.y
		values[start + 10] = 1.0
		values[start + 11] = point.z
		values[start + 12] = _color_key(encoding[0], row)
		values[start + 13] = _color_key(encoding[1], row)
		values[start + 14] = _color_key(encoding[2], row)
		values[start + 15] = _color_key(encoding[3], row)
		# Store exact row IDs across three small components so Compatibility's
		# half-float instance data can address all supported history rows.
		values[start + 16] = float(row & 255) / 255.0
		values[start + 17] = float((row >> 8) & 255) / 255.0
		values[start + 18] = float((row >> 16) & 255) / 255.0
		values[start + 19] = float(AGGREGATE if is_overview else flags[row]) / 255.0
	if not values.is_empty():
		multimesh.buffer = values
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance

static func edges(material: ShaderMaterial, ends: PackedVector2Array,
		paths: PackedVector3Array) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	if not ends.is_empty():
		var vertices := PackedVector3Array()
		var opposite := PackedFloat32Array()
		var edge_rows := PackedVector2Array()
		var coordinates := PackedVector2Array()
		var indices := PackedInt32Array()
		# Reserve once for this bounded leaf. Fill only the nondegenerate
		# route segments, then trim before uploading the immutable buffers.
		var max_vertices := ends.size() * 12
		vertices.resize(max_vertices)
		opposite.resize(max_vertices * 4)
		edge_rows.resize(max_vertices)
		coordinates.resize(max_vertices)
		indices.resize(ends.size() * 18)
		var index := 0
		var element := 0
		for e in ends.size():
			var route := e * 4
			for segment in 3:
				var a := paths[route + segment]
				var b := paths[route + segment + 1]
				if a == b:
					continue
				for corner in 4:
					var first := corner < 2
					var endpoint := b if first else a
					var vertex := index + corner
					var offset := vertex * 4
					vertices[vertex] = a if first else b
					opposite[offset] = endpoint.x
					opposite[offset + 1] = endpoint.y
					opposite[offset + 2] = endpoint.z
					opposite[offset + 3] = 0.0 if first else 1.0
					edge_rows[vertex] = ends[e]
					coordinates[vertex] = Vector2(-1.0 if corner % 2 == 0 else 1.0, float(segment if first else segment + 1) / 3.0)
				indices[element] = index
				indices[element + 1] = index + 2
				indices[element + 2] = index + 3
				indices[element + 3] = index
				indices[element + 4] = index + 3
				indices[element + 5] = index + 1
				element += 6
				index += 4
		vertices.resize(index)
		opposite.resize(index * 4)
		edge_rows.resize(index)
		coordinates.resize(index)
		indices.resize(element)
		if not vertices.is_empty():
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = vertices
			arrays[Mesh.ARRAY_CUSTOM0] = opposite
			arrays[Mesh.ARRAY_TEX_UV] = edge_rows
			arrays[Mesh.ARRAY_TEX_UV2] = coordinates
			arrays[Mesh.ARRAY_INDEX] = indices
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
				Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.extra_cull_margin = 3.0
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance

static func _color_key(values: PackedInt32Array, row: int) -> float:
	return float(posmod(values[row], 7)) / 255.0 if row < values.size() else 0.0
