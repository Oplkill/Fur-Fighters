// Section material that hides fragments inside an axis-aligned opening in local mesh coordinates.
shader_type spatial;
render_mode unshaded, cull_disabled;

// Texture for the visible part of the section.
uniform sampler2D surface_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// Lower corner of the cutout box in section-local coordinates.
uniform vec3 cut_min;
// Upper corner of the cutout box in section-local coordinates.
uniform vec3 cut_max;
varying vec3 section_position;

// Pass the original local position to the cutout test.
void vertex() {
	section_position = VERTEX;
}

// Discard fragments strictly inside the cutout box and shade the remaining surface.
void fragment() {
	if (all(greaterThan(section_position, cut_min)) && all(lessThan(section_position, cut_max))) {
		discard;
	}
	ALBEDO = texture(surface_texture, UV).rgb * COLOR.rgb;
}
