// Additive variant for tinted authored sprites such as bright effects.
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled;

#include "res://scripts/materials/particle_tint.gdshaderinc"

// Discard transparent texels and add the remaining tinted color using the material blend mode.
void fragment() {
	vec4 pixel = tinted_sprite(UV, tint);
	if (pixel.a < 1.0 / 255.0) {
		discard;
	}
	ALBEDO = pixel.rgb;
	ALPHA = pixel.a;
}
