shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

#include "res://components/spatial/timeline.gdshaderinc"
#include "res://components/spatial/workspace.gdshaderinc"

uniform float edge_width = 1.1;
uniform float clip_near = 0.04;
uniform vec3 accent_color = vec3(0.98, 0.57, 0.24);
uniform vec3 edge_tint = vec3(0.68, 0.52, 0.40);
varying flat vec3 tint;
varying flat float show_edge;
varying float route_position;
varying float across;
varying flat float boundary;

void vertex() {
	// Both halves of the ribbon must use exactly the same ordered endpoints.
	// Computing a separate tangent from each end can amplify rounding at the
	// near plane and spread a one-pixel edge across a swath of the viewport.
	float endpoint = CUSTOM0.w;
	int child = int(UV.x);
	int parent = int(UV.y);
	vec3 child_offset;
	vec3 parent_offset;
	int child_edit = int(workspace_record(child, child_offset).g);
	int parent_edit = int(workspace_record(parent, parent_offset).g);
	if (parent < 0) { parent_offset = child_offset; }
	float start_route = UV2.y - endpoint / 3.0;
	vec3 begin_offset = mix(child_offset, parent_offset, clamp(start_route, 0.0, 1.0));
	vec3 end_offset = mix(child_offset, parent_offset, clamp(start_route + 1.0 / 3.0, 0.0, 1.0));
	highp vec3 begin_view = (MODELVIEW_MATRIX * vec4(mix(VERTEX, CUSTOM0.xyz, endpoint) + begin_offset, 1.0)).xyz;
	highp vec3 end_view = (MODELVIEW_MATRIX * vec4(mix(CUSTOM0.xyz, VERTEX, endpoint) + end_offset, 1.0)).xyz;
	float start_fraction = 0.0;
	float end_fraction = 1.0;
	float near_z = -clip_near * 1.001;
	bool behind = begin_view.z > near_z && end_view.z > near_z;
	if (behind) {
		begin_view.z = near_z;
		end_view.z = near_z;
	} else if (begin_view.z > near_z) {
		start_fraction = (near_z - begin_view.z) / (end_view.z - begin_view.z);
		begin_view = vec3(mix(begin_view.xy, end_view.xy, start_fraction), near_z);
	} else if (end_view.z > near_z) {
		end_fraction = (near_z - begin_view.z) / (end_view.z - begin_view.z);
		end_view = vec3(mix(begin_view.xy, end_view.xy, end_fraction), near_z);
	}
	highp vec4 a = PROJECTION_MATRIX * vec4(begin_view, 1.0);
	highp vec4 b = PROJECTION_MATRIX * vec4(end_view, 1.0);
	highp vec2 tangent = (b.xy / b.w - a.xy / a.w) * VIEWPORT_SIZE;
	vec2 side = vec2(-tangent.y, tangent.x) / max(0.0001, length(tangent));
	highp vec4 position_in_clip = mix(a, b, endpoint);

	float latest = max(event_rank(child), event_rank(parent));
	vec2 child_flags = flags_for(child);
	vec2 parent_flags = flags_for(parent);
	bool future = playback_on && latest >= float(cursor);
	bool filtered = max(child_flags.x, parent_flags.x) > 0.5;
	bool highlighted = child_flags.y > 0.5 && (parent < 0 || parent_flags.y > 0.5);
	boundary = parent < 0 ? 1.0 : 0.0;
	int edits = child_edit | parent_edit;
	bool detached = ((edits & 16) != 0);
	bool hidden = (edits & 1) != 0 || workspace_pass != detached;
	show_edge = behind || hidden || (future && future_mode == 0) || (hide_filtered && filtered) ? 0.0 : 1.0;
	vec3 base = boundary > 0.5 ? vec3(0.95, 0.45, 0.55) : (highlighted ? accent_color : edge_tint);
	float weight = (highlighted ? 0.90 : 0.64) * activity_for(latest);
	if (effects && playback_on && latest == float(cursor - 1)) { weight *= mix(0.35, 1.0, phase); }
	if (filtered) { weight *= 0.25; }
	else if (highlight_active && !highlighted) { weight *= mix(1.0, 0.25, highlight_amount); }
	if (future) { weight *= future_mode == 2 ? 0.15 : 0.32; }
	if ((edits & 2) != 0) { weight *= 0.22; }
	tint = mix(canvas_tone, base, weight);
	route_position = UV2.y + (mix(start_fraction, end_fraction, endpoint) - endpoint) / 3.0;
	across = UV2.x;
	float width = edge_width * (highlighted ? 1.9 : 1.3);
	position_in_clip.xy += side * UV2.x * width * position_in_clip.w / VIEWPORT_SIZE;
	POSITION = behind ? vec4(2.0, 2.0, 2.0, 1.0) : position_in_clip;
}

void fragment() {
	if (show_edge < 0.5 || (boundary > 0.5 && fract(route_position * 4.0) > 0.55)) { discard; }
	ALBEDO = mix(canvas_tone, tint, 1.0 - smoothstep(0.57, 0.99, abs(across)));
}
