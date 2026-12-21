// Multiplicative variant for authored sprites that darken the background.
shader_type spatial;
render_mode unshaded, blend_mul, cull_disabled, depth_draw_never, fog_disabled;

#include "res://scripts/materials/particle_tint.gdshaderinc"

// Use the complement of the tinted color as the background multiplier.
void fragment() {
	vec4 pixel = tinted_sprite(UV, tint);
	if (pixel.a < 1.0 / 255.0) {
		discard;
	}
	ALBEDO = vec3(1.0) - pixel.rgb;
	ALPHA = 1.0;
}
