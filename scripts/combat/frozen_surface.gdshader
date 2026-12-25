shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D ice_texture : source_color, filter_linear, repeat_enable;
uniform float opacity = 0.45;
varying vec3 point;

void vertex() {
	point = VERTEX;
}

void fragment() {
	float rim = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 2.0);
	float veins = pow(abs(sin(point.x * 17.0 + point.y * 11.0) * sin(point.z * 13.0 - point.y * 9.0)), 9.0);
	vec3 ice = texture(ice_texture, UV * 2.0 + vec2(TIME * 0.008, 0.0)).rgb;
	ALBEDO = mix(vec3(0.23, 0.55, 0.85), vec3(0.8, 0.95, 1.0), rim + veins * 0.3) + ice * 0.22;
	ALPHA = clamp(opacity * (0.25 + rim + veins), 0.0, 0.8);
}
