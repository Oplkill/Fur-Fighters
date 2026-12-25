shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

void fragment() {
	float across = abs(UV.y * 2.0 - 1.0);
	float glow = pow(max(0.0, 1.0 - across), 2.0);
	float core = pow(max(0.0, 1.0 - across), 12.0);
	float ends = smoothstep(0.0, 0.12, UV.x) * (1.0 - smoothstep(0.8, 1.0, UV.x));
	ALBEDO = mix(vec3(1.0, 0.28, 0.035), vec3(1.0, 0.95, 0.6), core);
	ALPHA = glow * ends * 0.8;
}
