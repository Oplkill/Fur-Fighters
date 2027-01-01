shader_type canvas_item;
render_mode unshaded, blend_disabled;

#include "res://scripts/materials/wave_height.gdshaderinc"

uniform sampler2D state : hint_screen_texture, filter_nearest, repeat_disable;
uniform sampler2D impulses : filter_nearest, repeat_disable;
uniform bool has_impulses;
uniform bool first_step;
uniform int noise_offset;
uniform vec3 coefficients;

vec2 encode_height(float h) {
	float value = mod(round(clamp(h, -1.0, 1.0) * 32767.0), 65536.0);
	return vec2(floor(value / 256.0), mod(value, 256.0)) / 255.0;
}

// Jump to a cell in the source 16-bit noise sequence by squaring its affine map.
float jitter(int index) {
	uint n = uint(index + noise_offset + 1) & 65535u;
	uint mul = 0x4e6du;
	uint add = 0x3039u;
	uint seed = 0u;
	for (int bit = 0; bit < 16; bit++) {
		if ((n & 1u) != 0u) {
			seed = (seed * mul + add) & 65535u;
		}
		add = (add * (mul + 1u)) & 65535u;
		mul = (mul * mul) & 65535u;
		n >>= 1u;
	}
	return float(seed) / 32768.0 - 1.0;
}

float current_height(ivec2 cell) {
	if (has_impulses) {
		float hit = texelFetch(impulses, cell, 0).r;
		if (hit != -10000.0) {
			return hit;
		}
	}
	return first_step ? 0.0 : decode_height(texelFetch(state, cell, 0).ba);
}

void fragment() {
	ivec2 size = textureSize(state, 0);
	ivec2 cell = ivec2(SCREEN_UV * vec2(size));
	float current = current_height(cell);
	float previous = first_step ? 0.0 : decode_height(texelFetch(state, cell, 0).rg);
	float sum = 0.0;
	float count = 0.0;
	if (cell.x > 0) {
		sum += current_height(cell - ivec2(1, 0));
		count += 1.0;
	}
	if (cell.x + 1 < size.x) {
		sum += current_height(cell + ivec2(1, 0));
		count += 1.0;
	}
	if (cell.y > 0) {
		sum += current_height(cell - ivec2(0, 1));
		count += 1.0;
	}
	if (cell.y + 1 < size.y) {
		sum += current_height(cell + ivec2(0, 1));
		count += 1.0;
	}
	float momentum = (current - previous) * coefficients.x + current;
	float ripple = (sum / count * 0.8 - current) * coefficients.y;
	float noise = jitter(cell.x + cell.y * size.x) * coefficients.z;
	COLOR = vec4(encode_height(current), encode_height(momentum + ripple + noise));
}
