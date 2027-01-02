shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

void fragment() {
	// Undo the extra space around the core added by _draw_tracers.
	float x = UV.x * 1.4 - 0.2;
	float y = abs(UV.y * 2.0 - 1.0) * 3.0;
	// Widen towards the leading end, then round off the nose.
	float width = 0.07 + 0.73 * x * x;
	float r = length(vec2(max(x - 0.88, 0.0) / 0.105, y / width));
	float edge = clamp(fwidth(r), 0.04, 0.65);
	float body = 1.0 - smoothstep(0.65 - edge, 0.65 + edge, r);
	float core = 1.0 - smoothstep(0.0, 0.48 + edge, r);
	float fade = smoothstep(0.0, 0.3, x) * (1.0 - smoothstep(0.965, 1.0, x));
	vec2 offset = vec2((x - 0.87) * 8.0, y);
	float halo = exp2(-1.35 * dot(offset, offset));
	ALBEDO = vec3(0.95, 0.18, 0.025) * halo
		+ (vec3(1.0, 0.25, 0.01) * body + vec3(1.0, 0.9, 0.38) * core) * fade;
	ALPHA = 1.0;
}
