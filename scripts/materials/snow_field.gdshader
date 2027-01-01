shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled;

uniform sampler2D sprite : source_color, filter_linear, repeat_disable;
uniform vec3 field_center;
uniform float elapsed_units;
uniform vec3 copy_offsets[3];
uniform int field_count;
// Capacity matches PositiveSnow.MAX_FIELDS. Bounds are in world coordinates.
uniform vec3 field_low[24];
uniform vec3 field_high[24];

bool covered(vec3 point) {
	for (int i = 0; i < field_count; i++) {
		if (all(greaterThan(point, field_low[i])) && all(lessThan(point, field_high[i]))) {
			return true;
		}
	}
	return false;
}

void vertex() {
	// All copies of a flake share an initial position and wind phase.
	vec3 seed = MODEL_MATRIX[3].xyz;
	vec3 phase = seed.yzx * vec3(1.37, 2.13, 0.79);
	vec3 cycles = vec3(37.0, 53.0, 43.0);
	vec3 drift = (sin(phase + cycles * (TAU * elapsed_units / 10000.0)) - sin(phase))
			* vec3(1.8, 0.55, 1.6);
	drift.y -= elapsed_units * 0.096;
	vec3 radius = vec3(INSTANCE_CUSTOM.y, 30.0, INSTANCE_CUSTOM.y);
	vec3 base = field_center + mod(seed + drift - field_center + radius, 2.0 * radius) - radius;
	vec3 point = base + copy_offsets[int(INSTANCE_CUSTOM.x)];
	if (covered(base) && covered(point)) {
		vec4 view_center = VIEW_MATRIX * vec4(point, 1.0);
		POSITION = PROJECTION_MATRIX * (view_center + vec4(VERTEX, 0.0));
	} else {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	}
}

void fragment() {
	vec4 pixel = texture(sprite, UV);
	if (pixel.a < 1.0 / 255.0) {
		discard;
	}
	ALBEDO = pixel.rgb;
	ALPHA = pixel.a;
}
