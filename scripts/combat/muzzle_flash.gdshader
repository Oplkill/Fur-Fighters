shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
varying vec4 tint;

void vertex() {
	tint = COLOR;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	vec2 p = (UV - vec2(0.5)) * 2.0;
	float radius = length(p);
	float a = atan(p.y, p.x);
	float rays = pow(abs(cos(a * 3.0)), 10.0);
	float body = max(0.0, 1.0 - radius / (0.25 + 0.75 * rays));
	float core = pow(max(0.0, 1.0 - radius * 2.5), 2.0);
	ALBEDO = mix(vec3(1.0, 0.35, 0.025), vec3(1.0, 1.0, 0.75), core) * tint.rgb;
	ALPHA = (body * 0.85 + core) * tint.a;
}
