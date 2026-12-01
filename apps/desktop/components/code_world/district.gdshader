shader_type spatial;
render_mode unshaded;

void fragment() {
	vec2 coord = UV * 24.0;
	vec2 gaps = abs(fract(coord - 0.5) - 0.5) / max(fwidth(coord), vec2(0.0001));
	float grid = 1.0 - min(min(gaps.x, gaps.y), 1.0);
	vec2 street = min(UV, 1.0 - UV) / max(fwidth(UV), vec2(0.00001));
	float border = 1.0 - smoothstep(1.5, 2.8, min(street.x, street.y));
	ALBEDO = mix(vec3(0.085, 0.13, 0.17), vec3(0.15, 0.22, 0.26), grid);
	ALBEDO = mix(ALBEDO, vec3(0.35, 0.68, 0.66), border * 0.85);
}
