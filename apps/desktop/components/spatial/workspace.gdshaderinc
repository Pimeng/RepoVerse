uniform bool workspace_active = false;
uniform bool workspace_pass = false;
uniform bool workspace_internal = false;
uniform int workspace_default = 0;
uniform int workspace_mask = 255;
uniform sampler2D workspace_rows : filter_nearest, repeat_disable;
uniform vec3 workspace_drag = vec3(0.0);

ivec2 workspace_texel(int slot) {
	return ivec2((slot & 127) * 2, slot >> 7);
}

vec4 workspace_record(int row, out vec3 offset) {
	offset = vec3(0.0);
	if (row < 0) { return vec4(0.0); }
	if (!workspace_active) { return vec4(0.0, float(workspace_default), 0.0, 0.0); }
	int slot = int((uint(row) * 2654435761u) ^ (uint(row) >> 9u)) & workspace_mask;
	for (int attempt = 0; attempt < 32; attempt++) {
		ivec2 pixel = workspace_texel(slot);
		vec4 record = texelFetch(workspace_rows, pixel, 0);
		if (int(record.r) == row + 1) {
			offset = texelFetch(workspace_rows, pixel + ivec2(1, 0), 0).rgb;
			if ((int(record.g) & 8) != 0) { offset += workspace_drag; }
			return record;
		}
		if (record.r == 0.0) { break; }
		slot = (slot + 1) & workspace_mask;
	}
	return vec4(0.0, float(workspace_default), 0.0, 0.0);
}
