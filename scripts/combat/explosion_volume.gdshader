shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D fire_texture : source_color, filter_linear;
uniform float phase = 0.0;

void vertex() {
	float wave = sin(VERTEX.x * 9.0 + phase * 7.0) * sin(VERTEX.y * 7.0 - phase * 5.0);
	VERTEX *= 1.0 + wave * 0.12;
}

void fragment() {
	vec3 tex = texture(fire_texture, UV * vec2(3.0, 2.0) + vec2(phase * 0.12, -phase * 0.08)).rgb;
	float rim = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 2.0);
	ALBEDO = tex * vec3(1.0, 0.7, 0.3) + vec3(1.0, 0.18, 0.015) * rim * 0.3;
	ALPHA = (1.0 - phase) * (0.25 + 0.5 * max(tex.r, rim));
}
