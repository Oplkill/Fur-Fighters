// Additive material for the visible beam in the VAB sequence.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled;

// RGBA beam texture. Its alpha controls the strength of the additive pass.
uniform sampler2D tile : source_color, filter_linear, repeat_disable;

// Modulate beam color by vertex tint and keep the texture alpha.
void fragment() {
	vec4 texel = texture(tile, UV);
	ALBEDO = texel.rgb * COLOR.rgb;
	ALPHA = texel.a;
}
