uniform sampler2D event_ranks : filter_nearest, repeat_disable;
uniform sampler2D row_flags : filter_nearest, repeat_disable;
uniform int cursor = -1;
uniform int future_mode = 1;
uniform bool hide_filtered = false;
uniform bool highlight_active = false;
uniform float highlight_amount = 0.0;
uniform bool playback_on = false;
uniform bool effects = true;
uniform float phase = 1.0;
uniform vec3 canvas_tone : source_color = vec3(0.047, 0.064, 0.094);

ivec2 row_texel(int row) {
	return ivec2(row & 1023, row >> 10);
}

float event_rank(int row) {
	if (!playback_on || row < 0) { return 0.0; }
	vec4 bytes = round(texelFetch(event_ranks, row_texel(row), 0) * 255.0);
	return dot(bytes, vec4(1.0, 256.0, 65536.0, 16777216.0));
}

vec2 flags_for(int row) {
	return row >= 0 ? texelFetch(row_flags, row_texel(row), 0).rg : vec2(0.0);
}

float activity_for(float rank) {
	if (!playback_on || !effects) {
		return 1.0;
	}
	return 0.54 + 0.46 * exp(-abs(float(cursor - 1) - rank) / 96.0);
}
