shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

varying float opacity;

void vertex() {
	opacity = COLOR.a;
}

void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float edge = clamp(fwidth(r), 0.025, 0.22);
	float ring = 1.0 - smoothstep(0.015, 0.04 + edge, abs(r - 0.48));
	float heat = 1.0 - smoothstep(0.06, 0.42, r);
	float glow = 1.0 - smoothstep(0.0, 1.0, r);
	ALBEDO = vec3(1.0, 0.04, 0.0) * (glow + ring)
		+ vec3(1.0, 0.52, 0.07) * ring + vec3(2.0, 1.7, 0.85) * heat;
	ALPHA = opacity;
}
