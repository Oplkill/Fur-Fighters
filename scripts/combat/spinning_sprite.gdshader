shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D atlas_texture : source_color, filter_linear;
uniform float angle = 0.0;
varying vec4 tint;

void vertex() {
	tint = COLOR;
	// Face the camera; rotate texture coordinates, not a basis erased by billboarding.
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	vec2 p = UV - vec2(0.5);
	float c = cos(angle);
	float s = sin(angle);
	vec2 uv = mat2(vec2(c, s), vec2(-s, c)) * p + vec2(0.5);
	vec4 tex = texture(atlas_texture, clamp(uv, vec2(0.0), vec2(1.0)));
	float inside = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
	ALBEDO = tex.rgb * tint.rgb;
	ALPHA = tex.a * tint.a * inside;
}
