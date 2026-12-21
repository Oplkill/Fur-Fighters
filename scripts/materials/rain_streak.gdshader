// World-space rain streak with fixed tint, opacity and camera-facing width.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled, world_vertex_coords;

// Rain tile sampled inside its padded texture border.
uniform sampler2D sprite : source_color, filter_linear, repeat_disable;

// Expand each endpoint across the view direction while keeping the supplied streak axis.
void vertex() {
	vec3 span = MODEL_MATRIX[1].xyz;
	vec3 endpoint = MODEL_MATRIX[3].xyz + span * UV.y;
	vec3 across = cross(INV_VIEW_MATRIX[3].xyz - endpoint, span);
	float length_squared = dot(across, across);
	if (length_squared > 0.00000001) {
		endpoint += across * inversesqrt(length_squared) * (0.2 * (1.0 - 2.0 * UV.x));
	}
	VERTEX = endpoint;
}

// Sample the padded tile and apply the authored blue tint and transparency.
void fragment() {
	vec4 pixel = texture(sprite, UV * (255.0 / 256.0));
	ALBEDO = pixel.rgb * vec3(128.0, 192.0, 255.0) / 255.0;
	ALPHA = pixel.a * (128.0 / 255.0);
}
