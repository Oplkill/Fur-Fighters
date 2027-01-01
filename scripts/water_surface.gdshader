// Unshaded water reflection. The level can supply a sampled wave grid or use animated procedural
// ripples.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

// Reflection image sampled with the view direction and water normal.
uniform sampler2D surface_texture : source_color, filter_linear_mipmap, repeat_disable;
// Multiplier applied to the alpha of the reflection image.
uniform float surface_opacity : hint_range(0.0, 1.0) = 0.75;
// Amplitude of the procedural normal perturbation.
uniform float wave_strength : hint_range(0.0, 0.25) = 0.035;
// Heights before the latest propagation step.
uniform sampler2D source_wave_heights : filter_nearest, repeat_disable;
uniform bool packed_heights = false;
#include "res://scripts/materials/wave_height.gdshaderinc"
// Distance between source wave cells. Zero selects the procedural ripple path.
uniform float source_wave_step = 0.0;
varying vec2 water_position;

// Outside the source grid the height is zero, even at a nonzero shoreline.
float wave_height(ivec2 cell, ivec2 size) {
	if (any(lessThan(cell, ivec2(0))) || any(greaterThanEqual(cell, size))) {
		return 0.0;
	}
	vec2 value = texelFetch(source_wave_heights, cell, 0).rg;
	return packed_heights ? decode_height(value) : value.r;
}

vec2 wave_gradient(ivec2 cell) {
	ivec2 size = textureSize(source_wave_heights, 0);
	float left = wave_height(cell + ivec2(-1, 0), size);
	float right = wave_height(cell + ivec2(1, 0), size);
	float up = wave_height(cell + ivec2(0, -1), size);
	float down = wave_height(cell + ivec2(0, 1), size);
	vec2 diagonals = vec2(-1.0, -1.0) * wave_height(cell + ivec2(-1, -1), size);
	diagonals += vec2(1.0, -1.0) * wave_height(cell + ivec2(1, -1), size);
	diagonals += vec2(-1.0, 1.0) * wave_height(cell + ivec2(-1, 1), size);
	diagonals += vec2(1.0, 1.0) * wave_height(cell + ivec2(1, 1), size);
	return 2.0 * vec2(right - left, down - up) + diagonals;
}

// Sample the supplied grid when present and retain the planar position for procedural ripples.
void vertex() {
	water_position = VERTEX.xz;
	if (source_wave_step > 0.0) {
		ivec2 cell = ivec2(round(VERTEX.xz / source_wave_step));
		vec2 gradient = wave_gradient(cell);
		NORMAL = vec3(gradient.x, 1.0, gradient.y);
	}
}

// Build the reflection coordinates from the chosen normal and the fragment view vector.
void fragment() {
	vec2 waves = vec2(
		sin(water_position.x * 1.4 + water_position.y * 0.9 + TIME * 1.8),
		cos(water_position.y * 1.3 - water_position.x * 0.7 - TIME * 1.5));
	vec3 normal = NORMAL;
	if (source_wave_step == 0.0) {
		normal += vec3(waves * wave_strength, 0.0);
	}
	normal = normalize(normal);
	vec2 reflected_uv = vec2(0.5) - 0.4 * reflect(-VIEW, normal).xy;
	vec4 surface = texture(surface_texture, reflected_uv);
	ALBEDO = surface.rgb;
	ALPHA = surface.a * surface_opacity;
}
