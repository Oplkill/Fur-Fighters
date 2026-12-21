// Secondary ground layer sharing UVs and geometry with the underlying surface.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

// Overlay texture using the imported per-corner UVs.
uniform sampler2D surface_texture : source_color, filter_linear_mipmap, repeat_enable;
// Hide the overlay when viewed from behind.
uniform bool one_sided = false;

// Offset the overlay clip depth to keep it stable over the coplanar base.
void vertex() {
	// The overlay and its base share the authored plane and per-corner UVs.
	Z_CLIP_SCALE = 0.9999;
}

// Apply vertex color and texture alpha, with optional back-face rejection.
void fragment() {
	if (one_sided && !FRONT_FACING) {
		discard;
	}
	vec4 surface = texture(surface_texture, UV) * COLOR;
	ALBEDO = surface.rgb;
	ALPHA = surface.a;
}
