shader_type spatial;
render_mode unshaded;

varying vec3 local_point;
varying vec3 face;
varying vec3 paint;
varying float directory;

void vertex() {
	local_point = VERTEX;
	face = NORMAL;
	paint = COLOR.rgb;
	directory = INSTANCE_CUSTOM.r;
}

void fragment() {
	vec3 edge = abs(local_point);
	float second_edge = max(min(edge.x, edge.y), min(max(edge.x, edge.y), edge.z));
	float rim = smoothstep(0.474, 0.494, second_edge);
	float ao = mix(0.70, 1.08, clamp(local_point.y + 0.5, 0.0, 1.0));
	float light = (0.54 + 0.38 * max(face.y, 0.0) + 0.16 * max(face.x, 0.0) + 0.07 * max(face.z, 0.0)) * ao;
	float story = 0.0;
	if (directory <= 0.5 && face.y < 0.5) {
		float band = abs(fract((local_point.y + 0.5) * 7.0 - 0.5) - 0.5) / max(fwidth(local_point.y * 7.0), 0.001);
		story = (1.0 - min(band, 1.0)) * 0.075;
	}
	vec3 bevel_tint = mix(vec3(0.05, 0.10, 0.16), vec3(0.16, 0.28, 0.38), max(face.y, 0.0));
	ALBEDO = paint * (light - story) + rim * bevel_tint;
	if (directory > 0.5 && face.y > 0.9) {
		vec2 uv = local_point.xz + 0.5;
		vec2 pixels = max(fwidth(uv), vec2(0.0001));
		vec2 boundary = min(uv, 1.0 - uv) / pixels;
		float outline = 1.0 - smoothstep(1.1, 2.5, min(boundary.x, boundary.y));
		vec2 coordinate = uv * 8.0;
		vec2 grid = abs(fract(coordinate - 0.5) - 0.5) / max(fwidth(coordinate), vec2(0.0001));
		float line = 1.0 - min(min(grid.x, grid.y), 1.0);
		vec3 obsidian = mix(vec3(0.042, 0.062, 0.102), paint * 0.32, 0.26);
		ALBEDO = obsidian + paint * (0.09 * line + 0.62 * outline);
	}
}
