extends SceneTree
## Focused regression for settings/cameras, reported arena locations, frames, sky and gore.
## Run with an isolated XDG_DATA_HOME; --capture=... optionally saves the gore fixture.

const PLAYER := preload("res://scenes/player.tscn")
const Settings := preload("res://scripts/game_settings.gd")
const Gibs := preload("res://scripts/combat/gib_effect.gd")
const Blood := preload("res://scripts/combat/blood_effect.gd")
const Lifetime := preload("res://scripts/materials/material_lifetime.gd")
var _failures := 0
var _world: Node3D
var _camera: Camera3D


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	_camera = Camera3D.new()
	_world.add_child(_camera)
	_camera.position = Vector3(12, 12, 24)
	_camera.look_at(Vector3(0, 2, 0))
	_camera.make_current()
	await _settings()
	await _cameras()
	await _stairs()
	await _platform()
	await _frames_and_sky()
	await _gore()
	await _frames(5)
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture=") and DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			_expect(root.get_texture().get_image().save_png(argument.trim_prefix("--capture=")) == OK, "Screenshot failed.")
	await _retire(_world)
	print("PASS: environment/settings/camera/gore checks." if _failures == 0 else "FAIL: %d checks." % _failures)
	quit(0 if _failures == 0 else 1)


func _settings() -> void:
	var state := Settings.read()
	_expect(state.death_orbit and not state.gibbing, "Wrong fresh camera/gib defaults.")
	state.fps_limit = 1
	Settings.apply(state)
	_expect(Engine.max_fps == 5, "FPS minimum not enforced.")
	_expect(Engine.max_physics_steps_per_frame >= ceili(Engine.physics_ticks_per_second / 5.0),
		"Five FPS would throttle the physics simulation.")
	state.fps_limit = 237
	state.fov = 77.0
	state.first_person_fov = 103.0
	state.death_orbit = false
	state.gibbing = true
	Settings.apply(state)
	_expect(Settings.write(state) == OK, "Could not persist new settings.")
	var restored := Settings.read()
	_expect(restored.fps_limit == 237 and not restored.death_orbit and restored.gibbing, "Settings did not round-trip.")
	var options := preload("res://scripts/options_panel.gd").new()
	root.add_child(options)
	options.open(restored)
	options._fps_limit.get_line_edit().text = "321"
	options._commit()
	_expect(Settings.read().fps_limit == 321, "Unsubmitted FPS text was ignored by Apply.")
	options.queue_free()
	Engine.max_fps = 1000
	print("Settings: defaults, minimum, persistence and typed FPS Apply passed.")


func _cameras() -> void:
	var player := _player(0, Vector3.ZERO)
	player.health = 0
	Settings.death_orbit = true
	player._age_units = 0
	player._update_view(0.5)
	var initial := player.view.global_position
	player._age_units = 40
	player._update_view(0.5)
	_expect(initial.distance_to(player.view.global_position) > 2.0, "Death camera does not orbit.")
	Settings.death_orbit = false
	player.view.reset_follow()
	player._update_view(0.5)
	initial = player.view.global_position
	player._age_units += 40
	player._update_view(0.5)
	_expect(initial.distance_to(player.view.global_position) < 0.001, "Disabled death orbit still rotates.")
	var pose := player.read_arena_pose()
	player.health = 100
	player.apply_arena_pose(pose, true, 1.0, 0.1)
	player.apply_arena_pose(pose, true, 1.0, 0.1)
	_expect(player._age_units > 0, "Replica death clock is frozen.")
	var session := PortArenaSession.new()
	_world.add_child(session)
	session.set_physics_process(false)
	session._spectator_camera = Camera3D.new()
	session.add_child(session._spectator_camera)
	session._spectator_free = true
	session._advance_spectator(0)
	_expect(is_equal_approx(session._spectator_camera.fov, 103), "Free spectator ignores first-person FOV.")
	session.actors[2] = player
	session._spectator_target = 2
	session._spectator_free = false
	session._spectator_first = false
	session._advance_spectator(0)
	_expect(is_equal_approx(session._spectator_camera.fov, 77), "Third-person spectator ignores viewer FOV.")
	session._spectator_first = true
	session._advance_spectator(0)
	_expect(is_equal_approx(session._spectator_camera.fov, 103), "First-person spectator ignores viewer FOV.")
	session._restore_follow_presentation()
	await _retire(session)
	await _retire(player)
	_camera.make_current()
	print("Cameras: orbit toggle, replica clock and all spectator FOVs passed.")


func _stairs() -> void:
	var map := _map("dam_dm")
	var player := _player(0, Vector3(-28.34, 0.43, 10.09))
	map.bind_player_water(player)
	player.set_physics_process(true)
	await _frames(12)
	var start := player.global_position
	player._yaw = PI
	player.presentation.rotation.y = 0
	player._drive = Vector2(0, 1)
	player.set_physics_process(false)
	for index in 180:
		player.set_arena_input(Vector2(0, 1), PI, 0, 0)
		player._physics_process(1.0 / 60.0)
		await physics_frame
	_expect(player.global_position.z > start.z + 4 and player.global_position.y > start.y + 1,
		"Reported Dam stairs remain obstructed: %s -> %s." % [start, player.global_position])
	print("Dam stairs: ", start, " -> ", player.global_position)
	await _retire(player)
	await _retire(map)
	# Nonwalkable walls and low ceilings must still block the shared solver.
	var test_player := _player(0, Vector3(0, 0.5, 0))
	_box(Vector3(0, -0.5, 0), Vector3(20, 1, 20))
	var wall := _box(Vector3(0, 3, -1.5), Vector3(3, 6, 1))
	await _frames(3)
	_expect(not test_player._stairs.raise_over_step(test_player, Vector3.FORWARD * 0.5, 1.04), "Stair solver climbs tall walls.")
	await _retire(wall)
	var step := _box(Vector3(0, 0.25, -1.5), Vector3(3, 0.5, 2))
	var ceiling := _box(Vector3(0, 2.0, 0), Vector3(4, 0.5, 4))
	await _frames(3)
	_expect(not test_player._stairs.raise_over_step(test_player, Vector3.FORWARD * 0.5, 1.04), "Stair solver bypasses a low ceiling.")
	await _retire(test_player)
	await _retire(step)
	await _retire(ceiling)


func _platform() -> void:
	var map := _map("newyk_d2")
	var player := _player(0, Vector3(43.07, 999.37, -69.20))
	map.bind_player_water(player)
	player.set_physics_process(true)
	await _frames(12)
	player.set_physics_process(false)
	var section: PortSectionMotion = map.logic._world._machinery[&"apos_0042"]
	_expect(player._lift_cabin == section, "Gangsta platform does not register its passenger.")
	var local_start := section.to_local(player.global_position)
	var start := player.global_position
	section.receive(3, 0)
	for index in 90:
		section.advance(1.0 / 60.0)
		player.set_arena_input(Vector2.ZERO, 0, 0, 0)
		player._physics_process(1.0 / 60.0)
		await physics_frame
	var drift := section.to_local(player.global_position).distance_to(local_start)
	print("Gangsta platform: displacement=", start.distance_to(player.global_position), " passenger drift=", drift)
	_expect(start.distance_to(player.global_position) > 1.0 and drift < 0.25, "Platform carry drifts or applies its motion twice.")
	player.set_arena_input(Vector2.ZERO, 0, 0, PortCampaignPlayer.ARENA_JUMP)
	player._physics_process(1.0 / 60.0)
	for index in 15:
		section.advance(1.0 / 60.0)
		player.set_arena_input(Vector2.ZERO, 0, 0, 0)
		player._physics_process(1.0 / 60.0)
		await physics_frame
	_expect(player._lift_cabin == null, "Jumping cannot detach from rotating platform.")
	await _retire(player)
	await _retire(map)


func _frames_and_sky() -> void:
	var map := _map("space_d2")
	_expect(not map._surface_frames._bindings.is_empty(), "Fluff Resurrection has no live texture frames.")
	var animated := 0
	for binding in map._surface_frames._bindings:
		if binding.track.frames.size() < 2:
			continue
		animated += 1
		map._surface_frames._units = 0
		map._surface_frames.advance(0)
		var first: Texture2D = binding.materials[0].albedo_texture
		map._surface_frames.advance(binding.track.period_ticks / 30.0)
		_expect(binding.active_frame == 1 and binding.materials[0].albedo_texture != first, "Arena texture did not animate.")
	_expect(animated > 0, "Arena only bound static textures.")
	print("Fluff Resurrection: ", animated, " animated texture tracks (", map._surface_frames._bindings.size(), " total bindings).")
	await _retire(map)
	map = _map("angkr_d3")
	var sky := map.get_node("SourceSky")
	for mesh: MeshInstance3D in sky.find_children("*", "MeshInstance3D", true, false):
		var material := mesh.get_active_material(0) as ShaderMaterial
		_expect(mesh.ignore_occlusion_culling and mesh.lod_bias >= 128, "Sky still uses distance/occlusion LOD culling.")
		_expect(material.shader.code.contains("length(sky_offset)") and not material.shader.code.contains("abs(VERTEX.z)"),
			"Sky fog still depends on camera heading or distance from world origin.")
	if DisplayServer.get_name() != "headless":
		# Isolate sky from map geometry, then compare identical views at far-separated roots.
		sky.reparent(_world)
		map.hide()
		sky.set_physics_process(false)
		_camera.make_current()
		_camera.global_transform = Transform3D.IDENTITY
		await _frames(3)
		await RenderingServer.frame_post_draw
		var near_image := root.get_texture().get_image()
		_camera.global_position = Vector3(10000, 2000, -10000)
		await _frames(3)
		await RenderingServer.frame_post_draw
		var far_image := root.get_texture().get_image()
		var total := 0.0
		var samples := 0
		for y in range(0, near_image.get_height(), 8):
			for x in range(0, near_image.get_width(), 8):
				var a := near_image.get_pixel(x, y)
				var b := far_image.get_pixel(x, y)
				total += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
				samples += 3
		print("Sky translation image difference: ", total / samples)
		_expect(total / samples < 0.015, "Sky/fog changes with distance from its CPU origin.")
		for argument in OS.get_cmdline_user_args():
			if argument.begins_with("--capture-sky="):
				near_image.save_png(argument.trim_prefix("--capture-sky=") + "-near.png")
				far_image.save_png(argument.trim_prefix("--capture-sky=") + "-far.png")
		await _retire(sky)
		_camera.position = Vector3(12, 12, 24)
		_camera.look_at(Vector3(0, 2, 0))
	await _retire(map)


func _gore() -> void:
	Settings.blood = true
	Settings.gibbing = true
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.08, 0.09, 0.12)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.8
	_world.add_child(environment)
	_camera.make_current()
	var player := _player(0, Vector3(-4, 0.5, 0))
	player._age_units = 100
	var packet := PortDamagePacket.new()
	packet.amount = 2
	packet.position = player.global_position + Vector3.UP
	packet.kind = PortDamagePacket.Kind.BULLET
	player.receive_damage(packet)
	_expect(Blood._active > 0 and player.health < 100 and player.health > 0, "Actual health loss does not produce blood.")
	packet.amount = 300
	packet.kind = PortDamagePacket.Kind.EXPLOSION
	packet.direction = Vector3(0.4, 0.3, 0)
	player.receive_damage(packet)
	_expect(player.health == 0 and player._was_gibbed and not player.presentation.visible, "Explosive death did not replace corpse.")
	_expect(Gibs._active == 1, "Explosive death has no debris effect.")
	var effect: Node3D
	for node in _world.get_children():
		if node.get_script() == Gibs:
			effect = node
	if effect != null:
		_expect(effect._parts.size() == 13 and effect._parts[0].node.mesh is ArrayMesh, "Missing baked head or textured debris.")
		var silhouettes := {}
		for index in range(1, effect._parts.size()):
			var mesh: Mesh = effect._parts[index].node.mesh
			var flesh := mesh.surface_get_material(0) as StandardMaterial3D
			_expect(flesh != null and flesh.albedo_texture == null and flesh.albedo_color.r > 0.2 \
				and flesh.albedo_color.r >= 0.45 and flesh.albedo_color.r <= 0.62 \
				and flesh.albedo_color.g < 0.08 and flesh.albedo_color.b < 0.08,
				"Loose flesh does not have a private dark-red material.")
			silhouettes[mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size()] = true
		_expect(silhouettes.size() == 4, "Gibs still use identical cube silhouettes.")
		_expect(effect._audio.playing, "Missing gib sound.")
		effect.set_physics_process(false)
		effect._physics_process(0.10)
	player.enter(Transform3D(Basis.IDENTITY, Vector3(-4, 0.5, 0)))
	_expect(not player._was_gibbed and player.presentation.visible, "Respawn retains hidden gibbed body.")
	for index in range(1, 6):
		var other := _player(index, Vector3((index - 2) * 4, 0.5, -5))
		other._age_units = 100
		other.receive_damage(packet)
	_expect(Gibs._active == 6, "Not all six characters can gib.")
	# Ordinary death must keep a normal body even with the option enabled.
	var normal := _player(0, Vector3(8, 0.5, 0))
	normal._age_units = 100
	packet.kind = PortDamagePacket.Kind.BULLET
	normal.receive_damage(packet)
	_expect(not normal._was_gibbed and normal.presentation.visible, "Non-explosive death incorrectly gibs.")
	var cast := (load("res://scenes/actors/newyk_l1.tscn") as PackedScene).instantiate()
	_world.add_child(cast)
	var bear: PortOrdinaryBear
	for node in cast.find_children("*", "CharacterBody3D", true, false):
		if node is PortOrdinaryBear and not node.authored_patrol:
			bear = node
			break
	_expect(bear != null, "Missing ordinary-bear fixture.")
	if bear != null:
		_expect(bear.bind_player(player, player.combat, PortCombatController.MASK_WORLD), "Bear profile could not bind.")
		bear.set_physics_process(false)
		bear.global_position = Vector3(12, 0, -5)
		var before := Gibs._active
		packet.kind = PortDamagePacket.Kind.EXPLOSION
		packet.amount = 9999
		packet.source_actor = player
		bear.receive_damage(packet)
		_expect(bear.health <= 0 and bear.state == PortOrdinaryBear.State.CORPSE \
			and not bear._model.visible and Gibs._active == before + 1,
			"Ordinary bear gibbing changed retirement or failed to hide its corpse.")
	await _retire(cast)
	print("Blood/gibs: actual damage, six baked heads, corpse/respawn, sound and non-explosive death passed.")


func _map(key: String) -> PortArenaMap:
	var map := (load("res://scenes/arenas/%s.tscn" % key) as PackedScene).instantiate() as PortArenaMap
	_world.add_child(map)
	return map


func _player(index: int, at: Vector3) -> PortCampaignPlayer:
	var player := PLAYER.instantiate() as PortCampaignPlayer
	player.local_audio_listener = false
	_world.add_child(player)
	player.use_remote_controls()
	player.apply_character(load("res://generated/characters/profiles/%d.tres" % index))
	player.enter(Transform3D(Basis.IDENTITY, at))
	player.set_physics_process(false)
	return player


func _box(at: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = at
	body.collision_layer = 1 | PortCombatController.MASK_WORLD
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = size
	body.add_child(shape)
	_world.add_child(body)
	return body


func _retire(node: Node) -> void:
	Lifetime.retire(node)
	await _frames(5)


func _frames(count: int) -> void:
	for index in count:
		await physics_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
