extends SceneTree
## Focused source-pose, cosmetic projectile and arena-replication checks.

const PLAYER := preload("res://scenes/player.tscn")
const Weapon := preload("res://scripts/combat/weapon.gd")
const Animations := preload("res://scripts/player_animations.gd")
const Effects := preload("res://scripts/combat/weapon_effects.gd")
const Settings := preload("res://scripts/game_settings.gd")
const Blood := preload("res://scripts/combat/blood_effect.gd")
const BotIdentity := preload("res://scripts/arena/bot_identity.gd")

class Target extends Area3D:
	var hits := 0
	func receive_damage(_packet: PortDamagePacket) -> void:
		hits += 1

class Enemy extends CharacterBody3D:
	var health := 100
	func receive_damage(packet: PortDamagePacket) -> void:
		health -= packet.amount

var _failures := 0
var _world: Node3D
var _camera: Camera3D
var _players: Array[PortCampaignPlayer] = []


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
	environment.environment.ambient_light_energy = 0.65
	_world.add_child(environment)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-40, -30, 0)
	_world.add_child(light)
	_camera = Camera3D.new()
	_world.add_child(_camera)
	_camera.position = Vector3(12, 9, -24)
	_camera.look_at(Vector3(0, 1, 0))
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = 29.0
	for variant in ["", "variant_1/", "variant_3/"]:
		print("Checking character poses: ", "standard" if variant.is_empty() else variant)
		for character in 6:
			var profile_path := "res://generated/characters/profiles/%s%d.tres" % [variant, character]
			var profile := load(profile_path) as PortCharacterProfile
			var player := _player(profile, Vector3((character - 2.5) * 4.0, 0, 0))
			if player == null:
				continue
			_test_pose(player)
			_test_view_model(player)
			_test_hurt(player)
			await _frames(1)
			if variant.is_empty():
				_players.append(player)
			else:
				player.queue_free()
		await _frames(3)
	print("Checking cosmetic projectile contacts.")
	await _test_projectiles()
	print("Checking additional effects, homing, settings and picker lighting.")
	await _test_extended()
	print("Checking ENet shot presentation.")
	_test_spawn_permutations()
	await _test_replication()
	_camera.make_current()
	_showcase()
	await _frames(5)
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture=") and DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			var path := argument.trim_prefix("--capture=")
			_expect(root.get_texture().get_image().save_png(path) == OK, "Could not save visual inspection image.")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture-effects=") and DisplayServer.get_name() != "headless":
			_effects_showcase()
			await _capture_requested("--capture-effects=")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture-melee=") and DisplayServer.get_name() != "headless":
			for player in _players:
				player.combat.select_weapon(Weapon.Id.MELEE)
				player.combat.step(0, false, player.global_position + Vector3.UP, Vector3.FORWARD, false)
			await _capture_requested("--capture-melee=")
	_world.queue_free()
	await _frames(5)
	if _failures == 0:
		print("PASS: six character/variant poses, picker lighting, Roo rate, settings, random bot skins/names, homing, 3D/spinning effects and ENet cosmetic/damage safety.")
	quit(0 if _failures == 0 else 1)


func _player(profile: PortCharacterProfile, at: Vector3) -> PortCampaignPlayer:
	var player := PLAYER.instantiate() as PortCampaignPlayer
	player.local_audio_listener = false
	_world.add_child(player)
	if profile == null or not player.apply_character(profile):
		_expect(false, "Character profile could not bind its existing rig/animations.")
		player.queue_free()
		return null
	player.set_physics_process(false)
	player.use_remote_controls()
	player.global_position = at
	player.presentation.rotation.y = PI
	player._current_clip = &"idle"
	player._animation.play(&"idle")
	player._animation.advance(0.0)
	player.combat.reticle_camera = null
	return player


func _test_pose(player: PortCampaignPlayer) -> void:
	var combat := player.combat
	var pose := combat._weapon_pose
	_expect(not pose._poses.is_empty(), "Missing imported weapon hold pose for character %d." % player.character_index)
	player._current_clip = &"forward"
	player._animation.play(&"forward")
	player._animation.advance(0.1)
	var skeleton := combat._skeleton
	var lower := skeleton.find_bone("joint_%02d" % int(combat._profile.lower[0]))
	var leg := skeleton.get_bone_global_pose(lower)
	var relaxed := {}
	for bone in pose._poses:
		relaxed[bone] = skeleton.get_bone_pose(bone)
	var target_direction := Vector3(0.2, 0.3, -1.0).normalized()
	combat.step(0.0, false, player.global_position + Vector3.UP * 1.5, target_direction, false, true, true)
	pose._process_modification_with_delta(0.0)
	_expect(pose.holds_weapon(), "Ordinary locomotion did not receive the ready-arm pose.")
	_expect(skeleton.get_bone_global_pose(lower).is_equal_approx(leg), "Weapon layer changed leg animation.")
	var anchor := pose.source_anchor(false)
	_expect(anchor.origin.distance_to((skeleton.global_transform * skeleton.get_bone_global_pose(combat._weapon_bone)).origin) < 0.001,
		"Rendered weapon socket moved away from its hand.")
	var scale_factor := skeleton.global_basis.get_scale().abs().x
	var barrel := combat.ShotMath.vector(combat._definitions[combat.selected_weapon].barrel) * scale_factor
	_expect((anchor * barrel).distance_to(combat.muzzle_position) < 0.001, "Weapon/muzzle detached from the posed hand.")
	_expect(combat.muzzle_direction.dot(target_direction) > 0.99, "Armed hand does not follow vertical/horizontal aim.")
	_expect(combat._mounted.global_basis.y.normalized().dot(Vector3.UP) > 0.85,
		"Character %d holds the pistol upside down (socket roll)." % player.character_index)
	player._current_clip = player._profile.rescue_animation
	_expect(not pose.holds_weapon(), "Weapon layer overrides rescue/full-body clips.")
	player._current_clip = &"idle"
	combat.select_weapon(Weapon.Id.MELEE)
	_expect(not pose.holds_weapon(), "Weapon layer overrides an unarmed/melee pose.")
	pose._process_modification_with_delta(0)
	for bone in relaxed:
		_expect(skeleton.get_bone_pose(bone).is_equal_approx(relaxed[bone]),
			"Character %d keeps a stale ready arm after selecting melee." % player.character_index)
	combat.select_weapon(Weapon.Id.PISTOL)
	player._animation.play(&"idle")
	player._animation.advance(0.0)


func _test_hurt(player: PortCampaignPlayer) -> void:
	var packet := PortDamagePacket.new()
	packet.amount = 5
	packet.category = 1
	player._age_units = 100.0
	player.health = 100
	player.receive_damage(packet)
	var hit := Animations.track_name(player.character_index, Animations.HIT_CLIPS[player.character_index])
	_expect(player.health == 95 and player._current_clip == hit, "Actual health loss did not select the source hit pose.")
	_expect(not player.allows_weapon_pose(), "Ready-arm layer obscures the hit reaction.")
	player._animation.advance(0.0)
	player.combat.step(0.0, false, player.global_position + Vector3.UP * 1.5,
		Vector3(0.2, 0.3, -1.0).normalized(), false, true, true)
	var bone := player.combat._weapon_bone
	var source := player.combat._skeleton.get_bone_global_pose(bone)
	player.combat._weapon_pose._process_modification_with_delta(0.0)
	_expect(player.combat._skeleton.get_bone_global_pose(bone).is_equal_approx(source),
		"Weapon layer modifies the full-body hit animation.")
	var anchor := player.combat._weapon_pose.source_anchor(false)
	var barrel := player.combat.ShotMath.vector(player.combat._definitions[player.combat.selected_weapon].barrel) \
		* player.combat._skeleton.global_basis.get_scale().abs().x
	_expect(player.combat.muzzle_position.distance_to(anchor * barrel) < 0.001,
		"Weapon detaches from the original hand during the hit reaction.")
	player._hurt_pose_units = 0.0
	player._update_animation()
	_expect(player._current_clip != hit, "Hit pose did not return to locomotion.")
	player.health = 0
	player._hurt_pose_units = 9.0
	player._update_animation()
	_expect(player._current_clip == player._profile.death_animation, "Hit pose overrides death.")
	player.health = 100
	player.enter(Transform3D(Basis.IDENTITY, player.global_position + Vector3.UP * 0.5))
	_expect(player._hurt_pose_units == 0.0, "Respawn retains a stale hit reaction.")
	player._current_clip = &"idle"
	player._animation.play(&"idle")
	player._animation.advance(0.0)
	player.combat.step(0.0, false, player.global_position + Vector3.UP * 1.5, Vector3.FORWARD, false, true, true)


func _test_view_model(player: PortCampaignPlayer) -> void:
	var combat := player.combat
	var enabled := combat.view_model_enabled
	combat.view_model_enabled = true
	combat.reticle_camera = player.view
	player.view.make_current()
	_expect(combat._update_view_model(true, false), "First-person weapon model did not become visible.")
	var weapon: Dictionary = combat._definitions[combat.selected_weapon]
	var grip := Transform3D(combat.ShotMath.procedural_basis(combat.ShotMath.vector(weapon.angles)),
		combat.ShotMath.vector(weapon.grip))
	var local_forward := grip.basis.inverse() * Vector3.UP
	var forward := (combat._view_model.global_basis * local_forward).normalized()
	_expect(forward.dot(-player.view.global_basis.z) > 0.99, "First-person weapon points back at the camera.")
	var expected := combat._view_model.global_transform * (grip.affine_inverse() * combat.ShotMath.vector(weapon.barrel))
	_expect(combat._presentation_muzzle(combat.selected_weapon, Vector3.INF).distance_to(expected) < 0.001,
		"First-person muzzle flash does not match the visible weapon.")
	combat.view_model_enabled = enabled
	combat.reticle_camera = null
	combat._update_view_model(false, false)
	_camera.make_current()


func _test_projectiles() -> void:
	var player := _players[0]
	var combat := player.combat
	var target := Target.new()
	target.collision_layer = PortCombatController.MASK_RECEIVERS
	target.position = Vector3(30, 1, -6)
	var shape := CollisionShape3D.new()
	shape.shape = SphereShape3D.new()
	target.add_child(shape)
	_world.add_child(target)
	await _frames(3)
	var inventory := combat.inventory_state()
	var shots := combat.total_shots
	var origin := Vector3(30, 1, -1)
	combat.present_replica_fire(Weapon.Id.PLASMA_GUN, [[origin, Vector3(0, 0, -2.5), 0.0]])
	var ghost := combat._projectiles[0]
	_expect(ghost.visual_only, "Replicated round is not cosmetic-only.")
	_expect(ghost.display.find_children("*", "MeshInstance3D", true, false).is_empty(),
		"Plasma still contains the artificial sphere shell.")
	for sprite: Sprite3D in ghost.display.find_children("*", "Sprite3D", true, false):
		var material := sprite.material_override as StandardMaterial3D
		_expect(material != null and material.blend_mode == BaseMaterial3D.BLEND_MODE_ADD,
			"Projectile atlas tile does not use additive blending.")
		_expect(sprite.pixel_size * sprite.texture.get_width() <= 1.31, "Plasma glow is still oversized.")
	var space := _world.get_world_3d().direct_space_state
	for tick in 5:
		combat._advance_existing(space, 1.0, 1)
	_expect(target.hits == 0, "Cosmetic projectile delivered gameplay damage.")
	var detonations := [0]
	combat.projectile_detonated.connect(func(_shot, _at, _radius) -> void: detonations[0] += 1)
	combat.present_replica_fire(Weapon.Id.ROCKET_LAUNCHER, [[origin, Vector3(0, 0, -2.5), 15.0]])
	for tick in 5:
		combat._advance_existing(space, 1.0, 1)
	_expect(target.hits == 0 and detonations[0] == 0,
		"Cosmetic rocket delivers blast damage or duplicates the authoritative explosion.")
	_expect(combat.inventory_state() == inventory and combat.total_shots == shots,
		"Replica presentation spent ammunition or fired a gameplay shot.")
	var real := combat._submit(combat._definitions[Weapon.Id.PLASMA_GUN], origin, Vector3(0, 0, -2.5))
	combat._advanced._prepare_presentation(real)
	for tick in 5:
		combat._advance_existing(space, 1.0, 1)
	_expect(target.hits == 1, "Authoritative projectile no longer delivers damage.")
	# Malformed cosmetic records must not produce particles or an out-of-bounds access.
	combat.present_replica_fire(Weapon.Id.PLASMA_GUN, [[0], ["invalid", 0, 0]])
	combat._weapon_effects._process(1.0)
	_expect(combat._weapon_effects._bursts.is_empty(), "Temporary weapon effects did not expire.")
	var effects := combat._weapon_effects
	var bullet := combat.submit_enemy_shot(target, origin, Vector3.FORWARD, 10.0, 5, 0)
	_expect(effects._bursts.size() == 1, "Slot-zero enemy bullet lacks a muzzle flash.")
	bullet.visual_only = true
	combat._impact(bullet, {"position": origin, "normal": Vector3.LEFT, "collider": target}, true)
	_expect(effects._bursts.size() == 4, "Wall hit lacks the ring, jet or smoke.")
	if effects._bursts.size() == 4:
		var contact := effects._bursts[1].node as Sprite3D
		_expect(contact.global_basis.z.is_equal_approx(Vector3.LEFT), "Impact ring does not follow the wall.")
		var jet := effects._bursts[2].node as Sprite3D
		_expect(jet.global_basis.z.is_equal_approx(Vector3.LEFT) and jet.global_position.is_equal_approx(contact.global_position),
			"Impact jet must start at the ring and point out of the wall.")
		effects._process(0.25)
		_expect(effects._bursts.size() == 1 and effects._bursts[0].node.global_position.x < origin.x,
			"Smoke should drift away from the wall after the flash fades.")
	effects._process(1.0)
	combat._advance_existing(space, 1.0, 1)
	target.add_to_group(&"prototype_enemy")
	var blood := Settings.blood
	Settings.blood = false
	for victim in [player, target]:
		var round := combat._submit(combat._definitions[Weapon.Id.MACHINE_GUN], origin, Vector3.FORWARD)
		round.visual_only = true
		round.hostile = victim == player
		if round.hostile:
			round.weapon_id = 0
			round.source = target
		combat._impact(round, {"position": origin, "normal": Vector3.BACK, "collider": victim}, false)
		_expect(effects._bursts.size() == 1 and effects._bursts[0].node.texture == Effects._hit_flash,
			"Character bullet hit lacks its flash.")
		var fluff := effects.get_child(-1) as Effects.Fluff
		_expect(fluff != null and fluff.multimesh.instance_count == (12 if victim == player else 4),
			"Wrong character hit particle count.")
		effects._process(0.15)
		if fluff != null:
			fluff._process(0.15)
			_expect(effects._bursts.is_empty() and fluff._positions[0].z < 0.0,
				"Fluff should travel along the shot after the flash fades.")
			fluff._process(3.2)
			_expect(fluff.is_queued_for_deletion(), "Hit particles outlived 100 ticks.")
		effects._process(1.0)
		combat._advance_existing(space, 1.0, 1)
	target.queue_free()
	var enemy := Enemy.new()
	_world.add_child(enemy)
	enemy.add_to_group(&"prototype_enemy")
	var packet := PortDamagePacket.new()
	packet.receiver = enemy
	packet.amount = 50
	packet.deliver()
	_expect(_world.get_child(-1) == enemy, "Nonlethal damage triggered death fluff.")
	packet.deliver()
	var death := _world.get_child(-1) as Effects.Fluff
	_expect(death != null and death.multimesh.instance_count == 50, "Missing death burst.")
	packet.deliver()
	_expect(_world.get_child(-1) == death, "Repeated corpse damage emitted more fluff.")
	enemy.queue_free()
	Settings.blood = blood


func _test_spawn_permutations() -> void:
	var ids: Array[int] = [1, 2, 3, 4, 5, 6, 7, 8]
	var first_points := {}
	for seed_value in 128:
		var positions := PortArenaSession._initial_spawn_indices(8, ids, seed_value)
		_expect(positions == PortArenaSession._initial_spawn_indices(8, ids, seed_value),
			"Initial spawn seed is not reproducible across peers.")
		var used := {}
		for index in positions.values():
			used[index] = true
		_expect(used.size() == 8, "Initial spawn permutation overlaps before using all markers.")
		first_points[positions[1]] = true
	_expect(first_points.size() == 8, "First player is tied to a fixed/partial set of spawns.")
	var crowded := PortArenaSession._initial_spawn_indices(1, ids, 12)
	_expect(crowded.size() == 8 and crowded.values().all(func(index: int) -> bool: return index == 0),
		"More players than spawn points breaks the initial draw.")
	print("Spawn permutations: 128 seeds, all eight first-player positions, no initial overlap.")


func _test_replication() -> void:
	var host := PortArenaSession.new()
	var client := PortArenaSession.new()
	root.add_child(host)
	root.add_child(client)
	var port := 34000 + OS.get_process_id() % 10000
	var result := host.host(&"homew_dm", port, "VisualHost", 0, 0, 0, "127.0.0.1")
	_expect(result == OK, "Could not host shot-presentation check.")
	if result != OK:
		host.queue_free()
		client.queue_free()
		return
	client.join("127.0.0.1", port, "VisualClient", 1)
	await _until(func() -> bool: return client.roster.size() == 2)
	client.set_ready(true)
	await _until(func() -> bool:
		for entry in host.roster.values():
			if not entry.ready:
				return false
		return host.roster.size() == 2)
	host._spawn_random.seed = 7341
	host.request_start()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING and client.actors.has(1))
	for id in host.roster:
		_expect(host.roster[id].spawn == client.roster[id].spawn, "Peers disagree about initial random spawns.")
	_expect(host.roster[1].spawn != host.roster[client._api.get_unique_id()].spawn,
		"Two initial players share a spawn despite free markers.")
	await _test_respawn_choices(host, client)
	host.local_player.combat.grant_weapon(Weapon.Id.PLASMA_GUN, 30)
	host.local_player.combat.select_weapon(Weapon.Id.PLASMA_GUN)
	host.local_player.combat.cooldown = 0
	var combat := host.local_player.combat
	combat.step(0.04, true, host.local_player.global_position + Vector3.UP * 1.5, Vector3.UP, true, true)
	await _until(func() -> bool: return not client.actors[1].combat._projectiles.is_empty())
	var replica := client.actors[1].combat
	_expect(replica._projectiles[0].visual_only and replica._projectiles[0].weapon_id == Weapon.Id.PLASMA_GUN,
		"ENet did not replicate the actual weapon's visual projectile.")
	_expect(replica.total_shots == 0, "Client performed an authoritative shot.")
	var bot := host.add_bot("", 0, 1)
	_expect(bot < 0, "Blank bot identity was not accepted.")
	await _until(func() -> bool: return client.actors.has(bot))
	_expect(client.roster[bot] == host.roster[bot] and host.roster[bot].name in BotIdentity.names(),
		"Client rerolled or lost the host's random bot identity.")
	_expect(client.actors[bot].character_index == host.roster[bot].character \
		and client.actors[bot].character_skins[host.roster[bot].character] == host.roster[bot].skin,
		"Random bot model/skin did not replicate.")
	host.remove_bot(bot)
	await _until(func() -> bool: return not client.actors.has(bot))
	host.local_player.set_physics_process(false)
	# The fixture does not drive movement; restore a live actor if it fell during setup.
	host.local_player.health = 100
	host.local_player._age_units = 100.0
	var saved_blood := Settings.blood
	Settings.blood = true
	var client_blood := [0]
	var observe_blood := func(node: Node) -> void:
		if node.get_script() == Blood and node.get_parent() == client:
			client_blood[0] += 1
	node_added.connect(observe_blood)
	var blood_events := [0]
	host.local_player.blood_hit.connect(func(_at, _direction, _amount) -> void: blood_events[0] += 1)
	var packet := PortDamagePacket.new()
	packet.amount = 5
	packet.category = 1
	host.local_player.receive_damage(packet)
	var hurt := Animations.track_name(0, Animations.HIT_CLIPS[0])
	_expect(host.local_player.health == 95 and host.local_player._current_clip == hurt,
		"Host did not enter the expected hurt animation: %s, health %d." % [
			host.local_player._current_clip, host.local_player.health])
	await _until(func() -> bool: return client.actors[1]._current_clip == hurt,
		"Client did not receive the host hurt clip.")
	_expect(client.actors[1].health == host.local_player.health and not client.actors[1].allows_weapon_pose(),
		"Client did not receive the authoritative hurt animation/health.")
	_expect(blood_events[0] == 1, "Real multiplayer damage did not publish exactly one blood event.")
	await _until(func() -> bool: return client_blood[0] >= 1,
		"Client did not present the host-approved blood event.")
	node_added.disconnect(observe_blood)
	Settings.blood = saved_blood
	packet.category = 17
	packet.amount = 45
	host.local_player.receive_damage(packet)
	await _until(func() -> bool: return is_instance_valid(client.actors[1]._frozen_effect),
		"Client did not receive the frozen character presentation.")
	_expect(client.actors[1]._frozen_units == 45 and not client.actors[1]._animation.is_playing(),
		"Client freeze state/animation pause is not authoritative.")
	host.local_player._frozen_units = 0.0
	host.local_player._sync_frozen_visual()
	host.local_player._current_clip = &"idle"
	host.local_player._animation.play(&"idle")
	await _until(func() -> bool: return client.actors[1]._frozen_effect == null,
		"Client retains an ice shell after thaw.")
	var old_gibbing := Settings.gibbing
	var client_gibs := [0]
	var observe_gibs := func(node: Node) -> void:
		if node.get_script() == preload("res://scripts/combat/gib_effect.gd") and node.get_parent() == client:
			client_gibs[0] += 1
	node_added.connect(observe_gibs)
	Settings.gibbing = false
	packet.amount = 300
	packet.kind = PortDamagePacket.Kind.EXPLOSION
	packet.category = 5
	host.local_player.receive_damage(packet)
	_expect(host.local_player._was_gibbed and host.local_player.presentation.visible,
		"Host's disabled gib preference changed its death presentation/gameplay event.")
	Settings.gibbing = true
	await _until(func() -> bool: return client_gibs[0] == 1 and client.actors[1]._was_gibbed \
		and not client.actors[1].presentation.visible, "Client did not receive host-approved gibs.")
	await _until(func() -> bool: return client.actors[1].health == 0,
		"Cosmetic gib event replaced authoritative health replication.")
	host._respawn.rpc(1, host._random_spawn_index(1))
	await _until(func() -> bool: return client.actors[1].health == 100 \
		and not client.actors[1]._was_gibbed and client.actors[1].presentation.visible,
		"Client respawn retained the gibbed/hidden body.")
	node_added.disconnect(observe_gibs)
	Settings.gibbing = old_gibbing
	host._connection_closed()
	client._connection_closed()
	host.queue_free()
	client.queue_free()
	await _frames(5)


func _test_respawn_choices(host: PortArenaSession, client: PortArenaSession) -> void:
	var previous_processing := {}
	for id in host.actors:
		previous_processing[id] = host.actors[id].is_physics_processing()
		host.actors[id].set_physics_process(false)
	host._spawn_random.seed = 7341
	var other_id := client._api.get_unique_id()
	host.actors[other_id].health = 100
	host.actors[other_id].global_position = host._map.spawn_pose(0).origin - Vector3.UP * 0.5
	var chosen := {}
	for draw in 12:
		var index := host._random_spawn_index(1)
		_expect(index != 0 or host._map.spawns.size() == 1, "Random respawn ignored an occupied marker.")
		chosen[index] = true
		host._respawn.rpc(1, index)
		var expected := host._map.spawn_pose(index).origin - Vector3.UP * 0.5
		await _until(func() -> bool: return client.roster[1].spawn == index \
			and client.actors[1].global_position.distance_to(expected) < 0.1,
			"Client rerolled/failed to apply the host's random respawn.")
		_expect(host.actors[1].global_position.distance_to(expected) < 0.001,
			"Host did not apply its chosen respawn.")
	_expect(chosen.size() > 2, "Repeated respawn always selects the player's lobby slot.")
	print("ENet respawn: ", chosen.size(), " different points in twelve draws; host/client placement agrees.")
	# All points occupied still permits a valid draw rather than an empty candidate failure.
	var blockers: Array[PortCampaignPlayer] = []
	for index in host._map.spawns.size():
		var blocker := PLAYER.instantiate() as PortCampaignPlayer
		blocker.health = 100
		blocker.local_audio_listener = false
		root.add_child(blocker)
		blocker.set_physics_process(false)
		blocker.global_position = host._map.spawn_pose(index).origin - Vector3.UP * 0.5
		host.actors[10000 + index] = blocker
		blockers.append(blocker)
	var fallback := host._random_spawn_index(1)
	_expect(fallback >= 0 and fallback < host._map.spawns.size(), "Fully occupied spawns cannot respawn.")
	for index in blockers.size():
		host.actors.erase(10000 + index)
		preload("res://scripts/materials/material_lifetime.gd").retire(blockers[index])
	for id in previous_processing:
		host.actors[id].set_physics_process(previous_processing[id])


func _test_extended() -> void:
	var combat := _players[0].combat
	# All ranged replica handlers must remain harmless, including neutron links and freeze.
	var target := Target.new()
	target.collision_layer = PortCombatController.MASK_RECEIVERS
	target.position = Vector3(30, 1, -6)
	var collider := CollisionShape3D.new()
	collider.shape = SphereShape3D.new()
	target.add_child(collider)
	_world.add_child(target)
	await _frames(2)
	var inventory := combat.inventory_state()
	var space := _world.get_world_3d().direct_space_state
	for weapon in range(1, 15):
		combat.present_replica_fire(weapon, [[Vector3(30, 1, -1), Vector3(0, 0, -2.5), 15.0]])
		for tick in 8:
			combat._advance_existing(space, 1.0, 1)
	_expect(target.hits == 0 and combat.inventory_state() == inventory,
		"A ranged replica weapon changes health/ammo.")
	target.queue_free()
	# Freeze's ring must rotate independently of camera-facing billboarding.
	combat.present_replica_fire(Weapon.Id.FREEZE_GUN, [[Vector3(0, 2, -8), Vector3.FORWARD, 0.0]])
	var ice := combat._projectiles[0]
	ice.age = 12
	combat._advanced._update_presentation(ice)
	var ring := ice.display.get_node("SpinningIceRing") as Sprite3D
	_expect(is_equal_approx(ring.material_override.get_shader_parameter("angle"), 1.2),
		"Freeze ring remains static.")
	combat.present_replica_fire(Weapon.Id.NEUTRON_GUN, [[Vector3(3, 2, -8), Vector3.FORWARD, 0.0]])
	var neutron := combat._projectiles[0]
	var original := neutron.display.global_basis
	neutron.age = 5
	combat._advanced._update_presentation(neutron)
	_expect(not neutron.display.global_basis.is_equal_approx(original), "Source neutron sphere does not rotate.")
	var explosion := PortExplosionEffect.new()
	_world.add_child(explosion)
	explosion.position = Vector3(-3, 2, -8)
	explosion.start(15.0)
	_expect(explosion._volume.mesh is SphereMesh, "Rocket/grenade explosion has no 3D volume.")
	var before := explosion._volume.scale.x
	explosion._process(0.1)
	_expect(explosion._volume.scale.x > before, "Explosion volume does not expand.")
	# Pistol's legacy setting must not force machine guns back to single-pixel lines.
	var shot := combat._submit(combat._definitions[Weapon.Id.PISTOL], Vector3(-4, 2, -8), Vector3.FORWARD)
	shot.position += Vector3.FORWARD
	var saved_legacy := Settings.legacy_pistol_effects
	var saved_style := Settings.bullet_style
	Settings.bullet_style = Settings.BulletStyle.SOFT
	Settings.legacy_pistol_effects = false
	combat._draw_tracers()
	_expect(combat._tracer_mesh.surface_get_material(0) == combat._soft_tracer_material,
		"Modern pistol is still a primitive line.")
	Settings.legacy_pistol_effects = true
	combat._draw_tracers()
	_expect(combat._tracer_mesh.surface_get_material(0) == combat._tracer_material, "Legacy pistol option has no effect.")
	shot.weapon_id = Weapon.Id.MACHINE_GUN
	combat._draw_tracers()
	_expect(combat._tracer_mesh.surface_get_material(0) == combat._soft_tracer_material,
		"Pistol option incorrectly changes machine gun effects.")
	Settings.legacy_pistol_effects = saved_legacy
	Settings.bullet_style = Settings.BulletStyle.FULL
	combat._draw_tracers()
	_expect(combat._tracer_mesh.surface_get_material(0) == combat._full_tracer_material,
		"Full tracer alternative is not selectable.")
	Settings.bullet_style = saved_style
	# Cone locking finds an off-crosshair living enemy; occlusion and dead actors are rejected.
	var enemy := _player(load("res://generated/characters/profiles/1.tres"), Vector3(42, 0, -12))
	enemy.collision_layer = PortCombatController.MASK_RECEIVERS
	await _frames(3)
	var origin := Vector3(40, 1, 0)
	_expect(combat.acquire_homing_target(space, origin, Vector3.FORWARD) == enemy,
		"Seeker requires an exact crosshair hit instead of automatic acquisition.")
	var old_position := _players[0].global_position
	_players[0].global_position = Vector3(40, 0, 0)
	combat.grant_weapon(Weapon.Id.HOMING_LAUNCHER, 10)
	combat.select_weapon(Weapon.Id.HOMING_LAUNCHER)
	combat.cooldown = 0
	combat.step(0.0, true, origin, Vector3.FORWARD, true, false, true)
	var seeker := combat._projectiles[0]
	_expect(seeker.weapon_id == Weapon.Id.HOMING_LAUNCHER and seeker.target == enemy,
		"Actual homing-launcher fire did not acquire the off-crosshair enemy.")
	seeker.age = 12
	var velocity := seeker.velocity
	combat._advanced._steer(seeker, space)
	_expect(not seeker.velocity.is_equal_approx(velocity), "Acquired homing rocket does not steer.")
	combat.grant_weapon(Weapon.Id.ROCKET_LAUNCHER, 10)
	combat.select_weapon(Weapon.Id.ROCKET_LAUNCHER)
	combat.cooldown = 0
	combat.step(0.0, true, origin, Vector3.FORWARD, true, false, true)
	_expect(combat._projectiles[0].target == null, "Ordinary rocket incorrectly gained homing.")
	_players[0].global_position = old_position
	combat.select_weapon(Weapon.Id.PISTOL)
	enemy.health = 0
	_expect(combat.acquire_homing_target(space, origin, Vector3.FORWARD) == null, "Seeker locks a dead opponent.")
	enemy.health = 100
	enemy.global_position = Vector3(40, 0, -200)
	await _frames(2)
	_expect(combat.acquire_homing_target(space, origin, Vector3.FORWARD) == null,
		"Automatic seeker acquisition is not range-bounded.")
	enemy.global_position = Vector3(42, 0, -12)
	await _frames(2)
	var wall := StaticBody3D.new()
	wall.collision_layer = combat.world_collision_mask
	wall.position = Vector3(41, 1, -6)
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(8, 8, 1)
	wall.add_child(shape)
	_world.add_child(wall)
	await _frames(2)
	_expect(combat.acquire_homing_target(space, origin, Vector3.FORWARD) == null, "Seeker sees through a wall.")
	wall.queue_free()
	enemy.queue_free()
	await _frames(2)
	combat._advanced._steer(seeker, space)
	var campaign_enemy := Enemy.new()
	campaign_enemy.collision_layer = PortCombatController.MASK_RECEIVERS
	campaign_enemy.position = Vector3(42, 1, -12)
	var enemy_shape := CollisionShape3D.new()
	enemy_shape.shape = SphereShape3D.new()
	campaign_enemy.add_child(enemy_shape)
	_world.add_child(campaign_enemy)
	campaign_enemy.add_to_group(&"prototype_enemy")
	await _frames(2)
	_expect(combat.acquire_homing_target(space, origin, Vector3.FORWARD) == campaign_enemy,
		"Seeker cannot acquire a campaign enemy.")
	var old_blood := Settings.blood
	Settings.blood = true
	var count := Blood._active
	var packet := PortDamagePacket.new()
	packet.receiver = campaign_enemy
	packet.amount = 5
	packet.position = campaign_enemy.global_position
	packet.deliver()
	_expect(campaign_enemy.health == 95 and Blood._active == count + 1,
		"Campaign enemy damage does not display optional blood.")
	Settings.blood = old_blood
	campaign_enemy.queue_free()
	# Source Roo playback correction also applies on network replicas.
	var roo := _players[2]
	var pose := roo.read_arena_pose()
	pose[5] = &"strafe_left"
	roo.apply_arena_pose(pose, false, 1.0, 0.0)
	_expect(is_equal_approx(roo._animation.get_playing_speed(), roo._profile.run_animation_rate),
		"Roo's remote side animation is still accelerated.")
	# Host-only randomization includes every installed addon skin and avoids occupied nicknames.
	var random := RandomNumberGenerator.new()
	random.seed = 123
	var seen := {}
	var addon_seen := false
	var roster := {1: {"name": BotIdentity.names()[0]}}
	for index in 300:
		var identity := BotIdentity.random_identity(roster, random)
		seen[identity.character] = true
		addon_seen = addon_seen or PortAddons.skin_entry(identity.character, identity.skin).kind == "texture"
		_expect(identity.name != roster[1].name, "Random nickname duplicates an existing participant.")
	_expect(seen.size() == 6 and addon_seen, "Random bots omit characters or installed addon skins.")
	var saved_blood := Settings.blood
	Settings.blood = false
	_expect(Blood.present(_world, Vector3.ZERO, Vector3.UP, 5) == null, "Blood is visible when disabled.")
	Settings.blood = true
	var blood := Blood.present(_world, Vector3.ZERO, Vector3.UP, 5)
	_expect(blood != null, "Enabled blood option produces no particles.")
	Settings.blood = saved_blood
	blood._process(1.0)
	await _test_picker_and_options()
	await _frames(3)


func _test_picker_and_options() -> void:
	var lobby := preload("res://scenes/arena_lobby.tscn").instantiate()
	root.add_child(lobby)
	_expect(lobby.get_node_or_null("Center/Panel/Content/EquipmentRules/Balance") == null,
		"Removed Zarr balance menu is still present.")
	lobby._refresh_character_preview()
	for mesh: MeshInstance3D in lobby.character_preview._model.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var material := mesh.get_active_material(surface) as StandardMaterial3D
			_expect(material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
				"Picker material still darkens with turntable rotation.")
	lobby._open_character_menu()
	await _capture_requested("--capture-picker=")
	lobby._close_character_menu()
	var state := Settings.read()
	var old := state.duplicate(true)
	var options := preload("res://scenes/options.tscn").instantiate()
	root.add_child(options)
	options.open(state)
	await process_frame
	await process_frame
	options._settings_page.scroll_vertical = 10000
	await _capture_requested("--capture-options=")
	options._effect_toggles["blood"].button_pressed = true
	options._effect_toggles["legacy_pistol_effects"].button_pressed = true
	options._bullet_style.select(Settings.BulletStyle.SOFT)
	options._commit()
	var persisted := Settings.read()
	_expect(persisted.blood and persisted.legacy_pistol_effects and persisted.bullet_style == Settings.BulletStyle.SOFT,
		"New effect settings did not persist.")
	Settings.write(old)
	Settings.apply(old)
	options.queue_free()
	lobby.queue_free()
	_camera.make_current()


func _capture_requested(prefix: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(prefix):
			await _frames(3)
			await RenderingServer.frame_post_draw
			_expect(root.get_texture().get_image().save_png(argument.trim_prefix(prefix)) == OK,
				"Could not capture presentation check.")


func _showcase() -> void:
	var names := ["Roofus", "Juliette", "Bungalow", "Tweek", "Rico", "Chang"]
	for index in _players.size():
		var player := _players[index]
		player.global_position = Vector3((index % 3 - 1) * 6.0, 0, (index / 3) * 7.0)
		player._current_clip = &"idle"
		player._animation.play(&"idle")
		player._animation.advance(0.0)
		player.combat.select_weapon(Weapon.Id.PISTOL if index % 2 == 0 else Weapon.Id.PLASMA_GUN)
		if index % 2 != 0:
			player.combat.grant_weapon(Weapon.Id.PLASMA_GUN, 10)
			player.combat.select_weapon(Weapon.Id.PLASMA_GUN)
		player.combat.step(0.0, false, player.global_position + Vector3.UP * 1.5, Vector3.FORWARD, false, true, true)
		_label(names[index], player.global_position + Vector3.UP * 3.8)
	_camera.position = Vector3(10, 12, -24)
	_camera.look_at(Vector3(0, 1, 2))
	_camera.size = 17.0
	var combat := _players[0].combat
	for index in 3:
		var weapon: int = [Weapon.Id.PLASMA_GUN, Weapon.Id.FREEZE_GUN, Weapon.Id.FLAMETHROWER][index]
		var shot := combat._submit(combat._definitions[weapon], Vector3((index - 1) * 5, 1.5, -6), Vector3.FORWARD)
		shot.visual_only = true
		combat._advanced._prepare_presentation(shot)
		_label(["Plasma", "Freeze", "Flame"][index], shot.position + Vector3.UP * 2.0)


func _label(text: String, at: Vector3) -> void:
	var label := Label3D.new()
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 32
	label.pixel_size = 0.015
	_world.add_child(label)
	label.global_position = at


func _effects_showcase() -> void:
	for child in _world.get_children():
		if child is Label3D:
			child.queue_free()
	for player in _players:
		player.presentation.hide()
		for shot in player.combat._projectiles:
			shot.clear_presentation()
		player.combat._projectiles.clear()
		player.combat._draw_tracers()
	var combat := _players[0].combat
	_camera.position = Vector3(0, 10, 22)
	_camera.look_at(Vector3(0, 1, -1))
	_camera.size = 23.0
	for index in 2:
		var origin := Vector3(-6 + index * 12, 2, 1)
		var weapon: int = Weapon.Id.PISTOL if index == 0 else Weapon.Id.MACHINE_GUN
		var shot := combat._submit(combat._definitions[weapon], origin, Vector3.RIGHT)
		shot.position += Vector3.RIGHT * 3
		combat._weapon_effects.muzzle(weapon, origin)
		_label("Pistol" if index == 0 else "Machine gun", origin + Vector3(1, 2, 0))
	combat._draw_tracers()
	var explosion := PortExplosionEffect.new()
	_world.add_child(explosion)
	explosion.position = Vector3(-6, 2, -5)
	explosion.start(12.0)
	explosion._process(0.12)
	_label("3D explosion", Vector3(-6, 5, -5))
	combat.present_replica_fire(Weapon.Id.NEUTRON_GUN, [[Vector3(0, 2, -5), Vector3.FORWARD, 0.0]])
	var neutron := combat._projectiles[0]
	neutron.age = 10
	combat._advanced._update_presentation(neutron)
	preload("res://scripts/combat/neutron_burst.gd").present(_world, Vector3(0, 2, 1))
	_label("Neutron / impact", Vector3(0, 5, -5))
	combat.present_replica_fire(Weapon.Id.FREEZE_GUN, [[Vector3(6, 2, -5), Vector3.FORWARD, 0.0]])
	var ice := combat._projectiles[0]
	ice.age = 15
	combat._advanced._update_presentation(ice)
	_label("Rotating freeze", Vector3(6, 5, -5))


func _frames(count: int) -> void:
	for frame in count:
		await physics_frame


func _until(predicate: Callable, message := "Timed out waiting for weapon-visual replication.") -> void:
	var deadline := Time.get_ticks_msec() + 15000
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await physics_frame
	_expect(predicate.call(), message)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
