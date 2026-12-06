shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

#include "res://components/spatial/timeline.gdshaderinc"
#include "res://components/spatial/workspace.gdshaderinc"

uniform float node_scale = 1.0;
uniform vec2 target_pixels = vec2(1.0);
uniform int color_mode = 0;
uniform int selected_row = -1;
uniform int hovered_row = -1;
uniform float selection_phase = 1.0;
uniform ivec4 marked_a = ivec4(-1);
uniform ivec4 marked_b = ivec4(-1);
uniform vec3 accent_color = vec3(0.98, 0.57, 0.24);
uniform vec3 alt_color = vec3(0.98, 0.75, 0.14);

varying flat vec3 tint;
varying flat vec4 state;
varying flat int shape;

vec3 color_for(int key) {
	if (key == 0) { return accent_color; }
	if (key == 1) { return vec3(0.38, 0.65, 0.98); }
	if (key == 2) { return vec3(0.20, 0.83, 0.60); }
	if (key == 3) { return vec3(0.75, 0.52, 0.99); }
	if (key == 4) { return alt_color; }
	if (key == 5) { return vec3(0.96, 0.45, 0.71); }
	return vec3(0.13, 0.83, 0.93);
}

void vertex() {
	vec4 fields = round(INSTANCE_CUSTOM * 255.0);
	int row = int(fields.r) | (int(fields.g) << 8) | (int(fields.b) << 16);
	int markers = int(fields.a);
	bool aggregate = (markers & 128) != 0;
	vec3 offset;
	vec4 workspace = workspace_record(row, offset);
	int edit = int(workspace.g);
	bool selected = !aggregate && row == selected_row;
	bool hovered = !aggregate && row == hovered_row;
	bool marked = !aggregate && (any(equal(ivec4(row), marked_a)) || any(equal(ivec4(row), marked_b)));
	vec2 flags = flags_for(row);
	float rank = event_rank(row);
	bool future = playback_on && rank >= float(cursor);
	bool hidden = (future && future_mode == 0) || (hide_filtered && flags.x > 0.5);
	hidden = hidden || (edit & 1) != 0 || (aggregate && workspace_internal);
	if (!aggregate) { hidden = hidden || (workspace_pass != ((edit & 16) != 0)); }
	shape = aggregate ? 4 : ((markers & 1) != 0 ? 1 : ((markers & 4) != 0 ? 3 : ((markers & 2) != 0 ? 2 : 0)));
	int color_key = int(round(COLOR[color_mode] * 255.0));
	tint = color_for(color_key % 7);
	if (shape == 4) { tint = mix(tint, accent_color, 0.35); }
	if (shape == 1 || selected) { tint = accent_color; }
	else if (shape == 3) { tint = alt_color; }
	else if (shape == 2 || marked || flags.y > 0.5) { tint = vec3(0.20, 0.85, 0.64); }
	int group_color = int(workspace.b);
	if (!aggregate && group_color != 0 && shape == 0 && !selected) {
		tint = vec3(float(group_color >> 16), float((group_color >> 8) & 255), float(group_color & 255)) / 255.0;
	}
	bool workspace_selected = !aggregate && (edit & 4) != 0;
	bool pinned = !aggregate && (edit & 32) != 0;
	if (workspace_selected && !selected) { tint = vec3(0.54, 0.87, 1.0); }
	float strength = activity_for(rank);
	if (effects && playback_on && rank == float(cursor - 1)) { strength *= mix(0.44, 1.0, phase); }
	if (flags.x > 0.5) { strength *= 0.32; }
	else if (highlight_active && flags.y < 0.5) { strength *= mix(1.0, 0.32, highlight_amount); }
	if (selected || hovered || marked) { strength = 1.0; }
	float ring = (selected || marked) ? 1.0 : (hovered || shape != 0 ? 0.58 : 0.0);
	if (workspace_selected || pinned) { ring = 1.0; }
	if ((edit & 2) != 0) { strength *= 0.24; }
	state = vec4(hidden ? 0.0 : 1.0, future ? (future_mode == 2 ? 2.0 : 1.0) : 0.0, strength, ring);
	highp vec4 center = MODELVIEW_MATRIX * vec4(aggregate ? vec3(0.0) : offset, 1.0);
	if (selected || hovered || marked) { center.z += 0.08; }
	highp vec4 clip = PROJECTION_MATRIX * center;
	float width = clamp(target_pixels.y * 0.78 / max(1.0, clip.w), 4.7, 16.0) * node_scale;
	if (shape == 4) { width = 8.5 * node_scale; }
	if (shape > 0 && shape < 4) { width = max(width, 10.0 * node_scale); }
	if (selected || marked) { width = max(width * 1.3, 14.0) * (selected ? mix(0.80, 1.0, selection_phase) : 1.0); }
	else if (hovered) { width = max(width * 1.25, 11.0); }
	clip.xy += VERTEX.xy * width * 2.0 * clip.w / target_pixels;
	POSITION = clip;
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float circle = length(uv);
	float distance_to_center = shape == 3 || shape == 4 ? (abs(uv.x) + abs(uv.y)) * 0.86 : circle;
	if (state.x < 0.5 || distance_to_center >= 0.98 || (state.y > 1.5 && distance_to_center < 0.62)) { discard; }
	// Retain ordinary opaque depth testing while revealing farther geometry
	// through a coarse, low-opacity pattern on future preview objects only.
	if (state.y > 0.5 && state.y < 1.5 && mod(floor(FRAGCOORD.x) + floor(FRAGCOORD.y), 2.0) < 0.5) { discard; }
	float ring = state.w;
	float core = 1.0 - smoothstep(0.08, 0.92, distance_to_center);
	float spec = 1.0 - smoothstep(0.0, 0.36, length(uv + vec2(0.18, 0.18)));
	if (ring > 0.0 && distance_to_center > 0.64) {
		core = distance_to_center > 0.77 ? ring * 0.86 : 0.14;
	}
	float brightness = (shape == 4 ? 0.56 : 0.68) + 0.32 * core;
	float weight = brightness * state.z;
	if (state.y > 0.0) { weight *= state.y > 1.5 ? 0.35 : 0.47; }
	vec3 shaded = mix(tint, vec3(1.0), spec * 0.22 * (1.0 - step(0.64, distance_to_center)));
	ALBEDO = mix(canvas_tone, shaded, weight * (1.0 - smoothstep(0.84, 0.98, distance_to_center)));
}
