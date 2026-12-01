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

varying flat vec3 tint;
varying flat vec4 state;
varying flat int shape;

vec3 color_for(int key) {
	if (key == 0) { return vec3(0.42, 0.68, 0.86); }
	if (key == 1) { return vec3(0.87, 0.57, 0.44); }
	if (key == 2) { return vec3(0.45, 0.79, 0.67); }
	if (key == 3) { return vec3(0.67, 0.58, 0.83); }
	if (key == 4) { return vec3(0.81, 0.72, 0.46); }
	if (key == 5) { return vec3(0.43, 0.76, 0.80); }
	return vec3(0.80, 0.53, 0.66);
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
	if (shape == 4) { tint = mix(tint, vec3(0.42, 0.57, 0.73), 0.42); }
	if (shape == 1 || selected) { tint = vec3(1.0, 0.66, 0.53); }
	else if (shape == 3) { tint = vec3(0.93, 0.78, 0.51); }
	else if (shape == 2 || marked || flags.y > 0.5) { tint = vec3(0.44, 0.85, 0.73); }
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
	float core = 1.0 - smoothstep(0.12, 0.96, distance_to_center);
	if (ring > 0.0 && distance_to_center > 0.66) {
		core = distance_to_center > 0.79 ? ring * 0.77 : 0.10;
	}
	float brightness = (shape == 4 ? 0.52 : 0.65) + 0.35 * core;
	float weight = brightness * state.z;
	if (state.y > 0.0) { weight *= state.y > 1.5 ? 0.35 : 0.47; }
	ALBEDO = mix(canvas_tone, tint, weight * (1.0 - smoothstep(0.83, 0.98, distance_to_center)));
}
