shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

void fragment() {
	float profile = 1.0 - abs(UV.y * 2.0 - 1.0);
	float glow = profile * profile;
	float fourth = glow * glow;
	float core = fourth * fourth * fourth * glow;
	// Keep the original stamp width and speed at 15% spacing. The first
	// Fourier harmonic approximates the overlapping cos^8 and cos^16 sums
	// to within 0.004, without looping over stamps. Fade unresolved stripes.
	float phase = (UV.x * 95.0 - PI * 0.5) / 0.15;
	float ripple = cos(phase - TIME * (80.0 / 0.15)) * (1.0 - smoothstep(0.5 * PI, PI, fwidth(phase)));
	float flecks = 0.911458 + 0.117013 * ripple;
	float flecks_squared = 0.654602 + 0.342408 * ripple;
	float ends = smoothstep(0.0, 0.08, UV.x) * (1.0 - smoothstep(0.85, 1.0, UV.x));
	vec3 base = mix(vec3(1.0, 0.12, 0.01), vec3(1.0, 0.95, 0.5), core);
	vec3 spark = vec3(1.0, 0.45, 0.08) * glow;
	// Sum each stamp's color times opacity, counting the base glow once.
	ALBEDO = 2.0 * (base * (0.7 + 0.3 * flecks) + spark * (0.7 * flecks + 0.3 * flecks_squared));
	ALPHA = glow * ends;
}
