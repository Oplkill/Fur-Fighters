extends SceneTree
## Pickup blend modes, falling corpses, freeze presentation, terminal homing and random-bot UX.

const PLAYER := preload("res://scenes/player.tscn")
const Identity := preload("res://scripts/arena/bot_identity.gd")
const Settings := preload("res://scripts/game_settings.gd")
const Weapon := preload("res://scripts/combat/weapon.gd")
const LevelSky := preload("res://scripts/environment/level_sky.gd")

var _failures := 0
var _world: Node3D
var _camera: Camera3D
var _players: Array[PortCampaignPlayer] = []
var _pool: PortEquipmentPool


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.06, 0.075, 0.095)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.6
	_world.add_child(environment)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-40, -30, 0)
	_world.add_child(light)
	_camera = Camera3D.new()
	_world.add_child(_camera)
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.position = Vector3(12, 24, 34)
	_camera.look_at(Vector3(0, 1, 0))
	_camera.size = 46.0
	_box(Vector3(0, -1, 0), Vector3(180, 2, 100))
	_test_names_file()
	await _test_pickups()
	await _test_freeze()
	await _test_death_volume()
	await _test_homing()
	print("Checking repeated random-bot menu.")
	await _test_random_menu()
	print("Checking authored sky layer selection.")
	await _test_sky()
	print("Presentation fixtures complete.")
	_camera.make_current()
	await _frames(5)
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture=") and DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			_expect(root.get_texture().get_image().save_png(argument.trim_prefix("--capture=")) == OK, "Capture failed.")
	preload("res://scripts/materials/material_lifetime.gd").retire(_world)
	await _frames(5)
	if _failures == 0:
		print("PASS: all 35 pickup models, freeze/thaw/respawn, falling death volume, terminal seeker hits, user names, repeat random bots and authored sky layers.")
	quit(0 if _failures == 0 else 1)


func _test_names_file() -> void:
	var defaults := Identity.names()
	_expect(not defaults.is_empty() and FileAccess.file_exists(Identity.NAMES_PATH), "User bot names file was not created.")
	_expect(Identity.NAMES_PATH.get_base_dir() == Settings.PATH.get_base_dir(), "Bot names do not live beside settings.cfg.")
	var old := FileAccess.get_file_as_string(Identity.NAMES_PATH)
	var file := FileAccess.open(Identity.NAMES_PATH, FileAccess.WRITE)
	file.store_string("# Editable nicknames\nHappy Fluffer\nhappy fluffer\nNo Scope Noodle\n")
	file.close()
	_expect(Identity.names() == PackedStringArray(["Happy Fluffer", "No Scope Noodle"]), "User edits were cached/ignored or duplicates retained.")
	file = FileAccess.open(Identity.NAMES_PATH, FileAccess.WRITE)
	file.store_string(old)
	file.close()


func _test_pickups() -> void:
	var definitions := {}
	for file in DirAccess.get_files_at("res://generated/pickups"):
		if not file.ends_with(".json"):
			continue
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://generated/pickups/" + file))
		for row in data.get("items", []):
			definitions[int(row.pickup_id)] = row.model_scene
	_pool = PortEquipmentPool.new()
	_world.add_child(_pool)
	for id in definitions:
		var item := PortEquipmentPickup.new()
		item.pickup_id = id
		item.pool_ordinal = id
		item.source_id = StringName("test_%d" % id)
		item.position = Vector3((int(id) % 7 - 3) * 5.0, 1.5, (int(id) / 7) * 4.0)
		_pool.add_child(item)
		var model := (load(definitions[id]) as PackedScene).instantiate()
		item.add_child(model)
	_pool.bind_replica()
	_pool.set_physics_process(false)
	_expect(_pool._items.size() == 35, "Not all pickup classes were inspected.")
	for item in _pool._items:
		for mesh: MeshInstance3D in item.find_children("*", "MeshInstance3D", true, false):
			for surface in mesh.mesh.get_surface_count():
				var material := mesh.get_active_material(surface) as StandardMaterial3D
				var extras: Dictionary = material.get_meta(&"extras", {})
				if bool(extras.get("native_additive", false)):
					_expect(material.blend_mode == BaseMaterial3D.BLEND_MODE_ADD \
						and material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
						"Pickup %d has a non-additive glow." % item.pickup_id)
				elif extras.has("native_material"):
					_expect(material.blend_mode == BaseMaterial3D.BLEND_MODE_MIX \
						and material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL,
						"Pickup %d lost its lit alpha/opaque material." % item.pickup_id)
	# Runtime-built pickups take the same path as baked ones.
	var item := _pool._items[25]
	var material := (item.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).get_active_material(0)
	item.prepare_materials()
	_expect((item.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).get_active_material(0) == material,
		"Pickup preparation repeatedly duplicates its materials.")
	await _frames(2)
	print("All pickup models: source additive glows and lit alpha/opaque surfaces checked.")


func _test_freeze() -> void:
	for index in 6:
		var player := _player(index, Vector3((index - 2.5) * 5, 0, -9))
		var health := player.health
		var packet := PortDamagePacket.new()
		packet.category = 17
		packet.amount = 60
		player.receive_damage(packet)
		_expect(player.health == health and is_instance_valid(player._frozen_effect), "Freeze has no visual shell or incorrectly damages health.")
		_expect(player._frozen_effect.get_child_count() == 9, "Imported ice chunks are missing.")
		var pose := player.read_arena_pose()
		_expect(pose.size() > 7 and pose[7] == player._frozen_units, "Arena snapshot omits freeze status.")
		player._frozen_units = 0
		player._sync_frozen_visual()
		_expect(player._frozen_effect == null, "Thaw leaves stale ice geometry.")
		player.receive_damage(packet)
		player.enter(Transform3D(Basis.IDENTITY, player.global_position + Vector3.UP * 0.5))
		_expect(player._frozen_effect == null, "Respawn retains frozen overlays.")
		player._age_units = 100
		player.receive_damage(packet)
		_players.append(player)
	await _frames(2)


func _test_death_volume() -> void:
	var player := _player(0, Vector3(65, 12, 0))
	var area := Area3D.new()
	area.collision_layer = 0
	area.collision_mask = 4
	area.position = Vector3(65, 6, 0)
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(10, 0.5, 10)
	area.add_child(shape)
	_world.add_child(area)
	area.body_entered.connect(func(body: Node) -> void:
		if body == player:
			var packet := PortDamagePacket.new()
			packet.amount = 9999
			player.receive_damage(packet))
	player.velocity = Vector3(0, -8, 0)
	player.set_physics_process(true)
	await _frames(80)
	_expect(player.health == 0 and player.global_position.y < area.global_position.y - 3.0,
		"A dead body stops on an intangible death volume.")
	await _frames(60)
	_expect(player.is_on_floor() and absf(player.global_position.y) < 0.1, "Corpse no longer respects solid floors.")
	player.queue_free()
	area.queue_free()


func _test_homing() -> void:
	var combat := _players[0].combat
	for index in 3:
		var target := _player(1, Vector3(61 + index, 2 + index * 2, -12))
		target.collision_layer = PortCombatController.MASK_RECEIVERS
		target.velocity = Vector3.RIGHT * (2 if index == 2 else 0)
		var origin := Vector3(60, 4, 16)
		await _frames(2)
		combat._advanced.launch(combat._definitions[Weapon.Id.HOMING_LAUNCHER], origin, Vector3.FORWARD, target)
		var shot := combat._projectiles[0]
		var space := _world.get_world_3d().direct_space_state
		for tick in 75:
			target.position += target.velocity / 30.0
			await _frames(1)
			combat._advanced.step(shot, space, 1)
			if shot.impacted:
				break
		_expect(shot.impacted and shot.age < shot.maximum_age and target.health < 100,
			"Seeker missed/orbited a stationary, elevated or moving target: case %d, %s." % [index, shot.position])
		combat._projectiles.erase(shot)
		shot.clear_presentation()
		target.queue_free()
	print("Homing: actual impacts on stationary/elevated/moving actors checked.")


func _test_random_menu() -> void:
	var lobby := preload("res://scenes/arena_lobby.tscn").instantiate()
	root.add_child(lobby)
	var port := 36000 + OS.get_process_id() % 10000
	var result: Error = lobby.arena.host(&"homew_dm", port, "Host", 0, 0, 0, "127.0.0.1")
	_expect(result == OK, "Could not host random-menu check.")
	if result == OK:
		lobby.arena.request_start()
		await _frames(12)
		lobby.bot_name.clear()
		lobby._add_bot()
		var first: int = lobby._selected_bot
		_expect(first < 0 and lobby.bot_name.text.is_empty(), "Random spawn fills the name input.")
		lobby._refresh_bots()
		_expect(lobby.bot_name.text.is_empty(), "Roster refresh replaces empty random input.")
		lobby._add_bot()
		var second: int = lobby._selected_bot
		_expect(second != first and lobby.bot_name.text.is_empty(), "Repeated Add clones the previous random bot.")
		_expect(lobby.arena.roster[first].name != lobby.arena.roster[second].name, "Repeated random Add duplicates its nickname.")
		lobby._select_bot(0)
		_expect(not lobby.bot_name.text.is_empty(), "Explicit bot selection cannot edit its nickname.")
		await _frames(12)
		lobby.arena._connection_closed()
	lobby.queue_free()
	await _frames(5)


func _test_sky() -> void:
	var sky := LevelSky.bind(_world, &"angkr_d3")
	_expect(sky != null, "Fluffraiser sky was not found.")
	if sky == null:
		return
	sky.set_physics_process(false)
	_expect(sky.rotating_layer == 0, "Missing sky2 shifts rotation to sky3.")
	_expect(sky.get_child(0).scene_file_path.contains("hellsky2"), "The primary authored sky is not selected.")
	var still := (sky.get_child(1) as Node3D).basis
	sky.advance()
	_expect((sky.get_child(1) as Node3D).basis.is_equal_approx(still), "Secondary sky rotates instead of the primary layer.")
	_expect(sky.rotation_per_tick.is_equal_approx(Vector3(0.002, 0.004, 0)),
		"Authored Fluffraiser multi-axis rotation was silently replaced.")
	await _frames(3)
	preload("res://scripts/materials/material_lifetime.gd").retire(sky)


func _player(character: int, at: Vector3) -> PortCampaignPlayer:
	var player := PLAYER.instantiate() as PortCampaignPlayer
	player.local_audio_listener = false
	_world.add_child(player)
	player.apply_character(load("res://generated/characters/profiles/%d.tres" % character))
	player.set_physics_process(false)
	player.use_remote_controls()
	player.global_position = at
	player.health = 100
	player._age_units = 100
	return player


func _box(at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = at
	body.collision_layer = 1 | PortCombatController.MASK_WORLD
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = size
	body.add_child(shape)
	_world.add_child(body)


func _frames(count: int) -> void:
	for index in count:
		await physics_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
