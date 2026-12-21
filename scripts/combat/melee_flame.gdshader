// Additive, camera-facing flame cards used by the melee trail and burning targets.
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

// Source flame tile. The fragment shader supplies the card opacity.
uniform sampler2D flame_texture : source_color, filter_linear, repeat_disable;

// Build a camera-facing transform while retaining the instance scale.
void vertex() {
	// Face the camera while preserving the scale of each particle.
	mat4 billboard = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	billboard[0].xyz *= length(MODEL_MATRIX[0].xyz);
	billboard[1].xyz *= length(MODEL_MATRIX[1].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * billboard;
}

// Fade the sides and ends of the opaque flame tile before additive blending.
void fragment() {
	// The authored flame tile is opaque. Taper its sides and fade its edges
	// so the particles read as a flame instead of stacked glowing rectangles.
	vec2 p = UV * 2.0 - 1.0;
	p.x /= mix(0.48, 0.88, smoothstep(0.05, 0.75, UV.y));
	float shape = 1.0 - smoothstep(0.22, 1.0, dot(p, p));
	ALBEDO = texture(flame_texture, UV).rgb;
	ALPHA = shape * 0.52;
}
