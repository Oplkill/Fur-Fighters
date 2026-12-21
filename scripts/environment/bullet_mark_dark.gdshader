// Multiplicative decal that darkens the underlying material at a bullet impact.
shader_type spatial;
render_mode unshaded, blend_mul, cull_disabled, depth_draw_never, shadows_disabled;

// Impact mask whose color and alpha control the local darkening.
uniform sampler2D sprite : source_color, filter_linear, repeat_disable;
// RGB weight of the mark. The alpha component is unused.
uniform vec4 tint : source_color = vec4(1.0);

// Convert the ink sample to the multiplicative factor applied to the background.
void fragment() {
	vec4 ink = texture(sprite, UV);
	// Multiply the background by the complement of the mark's colour.
	ALBEDO = vec3(1.0) - ink.rgb * ink.a * tint.rgb;
	ALPHA = 1.0;
}
