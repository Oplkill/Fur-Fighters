extends Node3D
## Source PML layers are camera-centred and render against far-plane depth.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const SOURCE_SHADER := """
shader_type spatial;
render_mode unshaded, depth_draw_never, fog_disabled, cull_disabled, blend_mix;

uniform sampler2D source_texture : source_color, filter_linear, repeat_enable;
uniform vec4 source_fog : source_color;
uniform float fog_radius = 18.0;
uniform float ambient_gain = 0.87109375;
uniform bool additive = false;
varying vec3 sky_offset;

void vertex() {
	sky_offset = (MODEL_MATRIX * vec4(VERTEX, 0.0)).xyz;
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION.z = (CLIP_SPACE_FAR + 0.00002) * POSITION.w;
}

void fragment() {
	vec4 texel = texture(source_texture, UV) * COLOR;
	if (!additive && texel.a < (128.0 / 255.0)) {
		discard;
	}
	float fog = clamp((length(sky_offset) + fog_radius * 5.0) / (fog_radius * 10.0), 0.0, 1.0);
	ALBEDO = mix(texel.rgb * ambient_gain, source_fog.rgb, fog);
	ALPHA = additive ? texel.a : 1.0;
}
"""

## Rotation per tick used by the cinematic sky.
@export var rotation_per_tick := Vector3.ZERO
## Rotating layer used by the cinematic sky.
@export var rotating_layer := 1
## Enable the separate views behavior.
@export var separate_views := false
## Fog color used by the cinematic sky.
@export var fog_color := Color.BLACK
## Fog radius used by the cinematic sky.
@export var fog_radius := 18.0
## Fog density used by the cinematic sky.
@export var fog_density := 0.5

var _angles := Vector3.ZERO


## Initialize the cinematic sky from its available scene data. Return false when its required
## bindings cannot be resolved.
func configure() -> bool:
	if get_child_count() == 0:
		return true
	var source := SOURCE_SHADER
	if separate_views:
		source = source.replace("PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0)",
			"PROJECTION_MATRIX * VIEW_MATRIX * vec4(CAMERA_POSITION_WORLD + (MODEL_MATRIX * vec4(VERTEX, 0.0)).xyz, 1.0)")
	var opaque := Shader.new()
	opaque.code = source
	var additive := Shader.new()
	additive.code = source.replace("blend_mix", "blend_add")
	for i in range(get_child_count()):
		var layer := get_child(i)
		var meshes := layer.find_children("*", "MeshInstance3D", true, false)
		if layer is MeshInstance3D:
			meshes.push_front(layer)
		if meshes.is_empty():
			return false
		for node in meshes:
			var mesh := node as MeshInstance3D
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mesh.ignore_occlusion_culling = true
			# Camera-centred vertices must not pick distant low-detail LODs from the
			# untranslated CPU-side instance origin as the player travels through a map.
			mesh.lod_bias = 128.0
			mesh.visibility_range_begin = 0.0
			mesh.visibility_range_end = 0.0
			mesh.custom_aabb = AABB(Vector3(-1000000.0, -1000000.0, -1000000.0),
				Vector3(2000000.0, 2000000.0, 2000000.0))
			for surface in range(mesh.mesh.get_surface_count()):
				var base := mesh.mesh.surface_get_material(surface) as StandardMaterial3D
				if base == null or base.albedo_texture == null:
					return false
				var extras: Dictionary = base.get_meta(&"extras", {})
				var add := bool(extras.get("native_additive", false)) or int(extras.get("native_material", 0)) == 2
				var material := ShaderMaterial.new()
				material.shader = additive if add else opaque
				material.render_priority = -126 + i
				material.set_shader_parameter("source_texture", base.albedo_texture)
				material.set_shader_parameter("source_fog", Color.BLACK if add else fog_color)
				material.set_shader_parameter("fog_radius", fog_radius)
				material.set_shader_parameter("ambient_gain", (255.0 - minf(255.0, floorf(64.0 * fog_density))) / 256.0)
				material.set_shader_parameter("additive", add)
				mesh.set_surface_override_material(surface, material)
	return true


## Advance the cinematic sky through the current update.
func advance() -> void:
	_angles += rotation_per_tick
	if rotating_layer >= 0 and rotating_layer < get_child_count():
		(get_child(rotating_layer) as Node3D).basis = Motion.rotation(_angles)
