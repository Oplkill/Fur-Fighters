shader_type spatial;
render_mode unshaded, blend_add, cull_front, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 orb_color : source_color = vec4(0.2, 0.55, 1.0, 0.65);

void fragment() {
	float rim = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 2.0);
	ALBEDO = orb_color.rgb * (0.35 + rim * 1.8);
	ALPHA = orb_color.a * (0.08 + rim * 0.8);
}
