// Unshaded environment lookup used to tint the pyramid’s reflective surface.
shader_type spatial;
render_mode unshaded, cull_back;

// Reflection lookup indexed by the view-space normal.
uniform sampler2D reflection_image : source_color, filter_linear, repeat_disable;
// Color multiplier applied after sampling the reflection.
uniform vec3 tint = vec3(0.99609375, 0.625, 0.0);

// Map the normalized surface normal to the reflection texture and apply the pickup tint.
void fragment() {
	vec3 normal = normalize(NORMAL);
	vec2 reflection_uv = vec2(0.5 - normal.x * 0.5, 0.5 + normal.y * 0.5);
	ALBEDO = texture(reflection_image, reflection_uv).rgb * tint;
}
