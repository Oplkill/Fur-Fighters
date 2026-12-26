extends RefCounted
## A private translucent next pass preserves the chosen skin and its alpha/culling.
const RED := Color(0.95, 0.06, 0.09)
const BLUE := Color(0.05, 0.22, 1.0)
const STRENGTH := 0.4
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform sampler2D skin_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform bool textured = false;
uniform bool cutout = false;
uniform float cutoff = 0.5;
uniform float source_alpha = 1.0;
uniform bool one_sided = true;
uniform vec4 team_color : source_color;
uniform float strength = 0.5;
void fragment() {
	if (one_sided && !FRONT_FACING) { discard; }
	float alpha = source_alpha * COLOR.a;
	if (textured) { alpha *= texture(skin_texture, UV).a; }
	if (cutout && alpha < cutoff) { discard; }
	ALBEDO = team_color.rgb;
	ALPHA = alpha * strength;
}
"""
static var _shader: Shader


static func color(team: int) -> Color:
	return RED if team == 1 else BLUE if team == 2 else Color.WHITE


static func apply(model: Node3D, team: int, weapon: Node3D = null) -> void:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if weapon != null and (weapon == mesh or weapon.is_ancestor_of(mesh)):
			continue
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(surface) as StandardMaterial3D
			if source == null:
				continue
			source = source.get_meta(&"port_team_base", source) as StandardMaterial3D
			if team == 0:
				mesh.set_surface_override_material(surface, source)
				continue
			var tinted := source.duplicate() as StandardMaterial3D
			tinted.set_meta(&"port_team_base", source)
			var overlay := ShaderMaterial.new()
			overlay.shader = _shader
			overlay.render_priority = 1
			overlay.set_shader_parameter("team_color", color(team))
			overlay.set_shader_parameter("strength", STRENGTH)
			overlay.set_shader_parameter("skin_texture", source.albedo_texture)
			overlay.set_shader_parameter("textured", source.albedo_texture != null)
			overlay.set_shader_parameter("source_alpha", source.albedo_color.a)
			overlay.set_shader_parameter("cutout", source.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR)
			overlay.set_shader_parameter("cutoff", source.alpha_scissor_threshold)
			overlay.set_shader_parameter("one_sided", source.cull_mode != BaseMaterial3D.CULL_DISABLED)
			tinted.next_pass = overlay
			mesh.set_surface_override_material(surface, tinted)
