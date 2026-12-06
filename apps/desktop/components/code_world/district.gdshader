shader_type spatial;
render_mode unshaded;

uniform vec3 base_color = vec3(0.055, 0.044, 0.038);
uniform vec3 grid_color = vec3(0.145, 0.114, 0.095);
uniform vec3 border_color = vec3(0.98, 0.57, 0.24);

void fragment() {
	vec2 coord = UV * 24.0;
	vec2 gaps = abs(fract(coord - 0.5) - 0.5) / max(fwidth(coord), vec2(0.0001));
	float grid = 1.0 - min(min(gaps.x, gaps.y), 1.0);
	vec2 street = min(UV, 1.0 - UV) / max(fwidth(UV), vec2(0.00001));
	float border = 1.0 - smoothstep(1.1, 2.5, min(street.x, street.y));
	ALBEDO = mix(base_color, grid_color, grid * 0.78);
	ALBEDO = mix(ALBEDO, border_color, border * 0.85);
}
