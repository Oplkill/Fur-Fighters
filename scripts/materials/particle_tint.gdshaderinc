// Common inputs and tinted texture lookup for the source particle blend materials.
// Source image shared by the opaque, alpha, additive and multiply variants.
uniform sampler2D sprite : source_color, filter_linear, repeat_disable;
varying vec4 tint;

// Pass the instance color to the fragment stage.
void vertex() {
	tint = COLOR;
}

// Sample the particle image and multiply the sample by the supplied RGBA tint.
vec4 tinted_sprite(vec2 uv, vec4 color) {
	return texture(sprite, uv) * color;
}
