// Opaque variant for tinted authored sprites with a binary transparency cutoff.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

#include "res://scripts/materials/particle_tint.gdshaderinc"

// Discard transparent texels and output the remaining tinted color without fractional alpha.
void fragment() {
	vec4 pixel = tinted_sprite(UV, tint);
	if (pixel.a < 1.0 / 255.0) {
		discard;
	}
	ALBEDO = pixel.rgb;
}
