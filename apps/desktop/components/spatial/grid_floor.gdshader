shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 grid_color = vec3(0.16, 0.30, 0.56);
uniform vec3 major_color = vec3(0.22, 0.74, 0.97);
uniform float grid_density = 40.0;

void fragment() {
	vec2 centered = UV * 2.0 - 1.0;
	float radial = 1.0 - smoothstep(0.16, 0.96, length(centered));
	vec2 minor_uv = UV * grid_density;
	vec2 minor_gap = abs(fract(minor_uv - 0.5) - 0.5) / max(fwidth(minor_uv), vec2(0.0001));
	float minor_line = 1.0 - min(min(minor_gap.x, minor_gap.y), 1.0);
	vec2 major_uv = UV * (grid_density * 0.25);
	vec2 major_gap = abs(fract(major_uv - 0.5) - 0.5) / max(fwidth(major_uv), vec2(0.0001));
	float major_line = 1.0 - min(min(major_gap.x, major_gap.y), 1.0);
	vec3 tone = mix(grid_color, major_color, major_line);
	float alpha = (minor_line * 0.14 + major_line * 0.26) * radial;
	ALBEDO = tone;
	ALPHA = alpha;
}
