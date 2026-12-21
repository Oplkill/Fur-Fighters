// Alpha blended variant for tinted authored sprites.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never;

#include "res://scripts/materials/particle_tint.gdshaderinc"

// Blend visible sprite pixels using their tinted alpha.
void fragment() {
	vec4 pixel = tinted_sprite(UV, tint);
	if (pixel.a < 1.0 / 255.0) {
		discard;
	}
	ALBEDO = pixel.rgb;
	ALPHA = pixel.a;
}
