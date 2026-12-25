shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

void fragment() {
	float across = abs(UV.y * 2.0 - 1.0);
	float glow = pow(max(0.0, 1.0 - across), 2.0);
	float core = pow(max(0.0, 1.0 - across), 14.0);
	float flecks = pow(max(0.0, sin(UV.x * 95.0 - TIME * 80.0)), 8.0);
	float ends = smoothstep(0.0, 0.08, UV.x) * (1.0 - smoothstep(0.85, 1.0, UV.x));
	ALBEDO = mix(vec3(1.0, 0.12, 0.01), vec3(1.0, 0.95, 0.5), core) + vec3(1.0, 0.45, 0.08) * flecks * glow;
	ALPHA = (glow * 0.7 + flecks * glow * 0.3) * ends;
}
