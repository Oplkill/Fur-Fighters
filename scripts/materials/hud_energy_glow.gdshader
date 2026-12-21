// Soft HUD glow reconstructed from the RGB intensity of a texture with opaque alpha.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

// The original texture stores additive intensity in RGB and has opaque alpha.
uniform sampler2D glow_texture : filter_linear, repeat_disable;
varying float distance_along_cell;

// Keep horizontal distance from the center of the glow cell for its fade.
void vertex() {
	distance_along_cell = abs(VERTEX.x);
}

// Extract intensity above the black level and fade it across the HUD cell.
void fragment() {
	vec3 energy = max(texture(glow_texture, UV).rgb - vec3(8.0 / 255.0), vec3(0.0));
	float intensity = max(max(energy.r, energy.g), energy.b);
	float falloff = 1.0 - smoothstep(0.18, 1.35, distance_along_cell);
	ALBEDO = energy / max(intensity, 0.0001);
	ALPHA = 0.42 * intensity * falloff;
}
