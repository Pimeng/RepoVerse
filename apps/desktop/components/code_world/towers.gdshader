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
	float rim = smoothstep(0.479, 0.495, second_edge);
	float light = 0.64 + 0.34 * max(face.y, 0.0) + 0.12 * face.x + 0.055 * face.z;
	ALBEDO = paint * (light + 0.08 * local_point.y) + rim * vec3(0.06);
	if (directory > 0.5 && face.y > 0.9) {
		vec2 uv = local_point.xz + 0.5;
		vec2 pixels = max(fwidth(uv), vec2(0.0001));
		vec2 boundary = min(uv, 1.0 - uv) / pixels;
		float outline = 1.0 - smoothstep(1.5, 3.0, min(boundary.x, boundary.y));
		vec2 coordinate = uv * 8.0;
		vec2 grid = abs(fract(coordinate - 0.5) - 0.5) / max(fwidth(coordinate), vec2(0.0001));
		float line = 1.0 - min(min(grid.x, grid.y), 1.0);
		ALBEDO = paint * (0.38 + 0.11 * line + 0.55 * outline);
	}
}
