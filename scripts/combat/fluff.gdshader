shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D tile : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	// World-aligned emitter. Apply each tuft's spin and size in the camera plane.
	MODELVIEW_MATRIX = mat4(MODEL_MATRIX[0], MODEL_MATRIX[1], MODEL_MATRIX[2], MODELVIEW_MATRIX[3]);
}

void fragment() {
	vec4 tuft = texture(tile, UV);
	ALBEDO = COLOR.rgb;
	ALPHA = tuft.a * tuft.r;
}
