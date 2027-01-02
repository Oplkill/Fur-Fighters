shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

varying vec4 tint;

void vertex() {
	tint = COLOR;
	// Rotate the strip around its local +Z axis to face the viewer.
	vec3 axis = normalize(MODELVIEW_MATRIX[2].xyz);
	vec3 side = cross(axis, -MODELVIEW_MATRIX[3].xyz);
	side = length(side) > 0.0001 ? normalize(side) : normalize(MODELVIEW_MATRIX[0].xyz);
	float size = length(MODELVIEW_MATRIX[0].xyz);
	vec3 offset = axis * (abs(VERTEX.x) + VERTEX.x) + side * VERTEX.y * 0.38;
	VERTEX = MODELVIEW_MATRIX[3].xyz + offset * size;
	MODELVIEW_MATRIX = mat4(1.0);
}

void fragment() {
	float x = UV.x;
	float width = mix(0.98, 0.22, smoothstep(0.0, 1.0, x));
	float across = abs(UV.y * 2.0 - 1.0) / width;
	float heat = (1.0 - smoothstep(0.0, 1.0, across)) * (1.0 - smoothstep(0.4, 1.0, x));
	ALBEDO = tint.rgb * (1.25 + 0.85 * heat);
	ALPHA = tint.a * heat;
}
