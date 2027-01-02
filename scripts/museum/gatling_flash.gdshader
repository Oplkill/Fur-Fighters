shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D ray : source_color, filter_linear, repeat_disable;
varying float intensity;

void vertex() {
	intensity = COLOR.a;
}

void fragment() {
	vec2 p = abs(UV * 2.0 - 1.0);
	// Fold the four diagonals onto one horizontal ray, leaving the bore open.
	float along = (p.x + p.y - 0.26) / 1.36;
	float width = mix(0.56, 0.24, smoothstep(0.36, 1.0, along));
	vec2 uv = vec2(along, 0.5 + (p.y - p.x) / width);
	vec4 pixel = texture(ray, uv);
	float mask = smoothstep(0.0, 0.06, uv.x) * (1.0 - smoothstep(0.75, 1.0, uv.x));
	mask *= 1.0 - smoothstep(0.35, 0.5, abs(uv.y - 0.5));
	float glow = 1.0 - smoothstep(0.0, 1.0, length(p));
	ALBEDO = pixel.rgb * pixel.a * mask * 1.15 + vec3(0.24, 0.12, 0.025) * glow;
	ALPHA = intensity;
}
