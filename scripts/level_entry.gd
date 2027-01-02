class_name PortLevelEntry
extends Node3D
## Editable campaign level root. Binds placed actors to the player and sequences their world updates.

const Gwynth := preload("res://scripts/bosses/gwynth_encounter.gd")
const Juanita := preload("res://scripts/bosses/juanita_encounter.gd")
const LateBoss := preload("res://scripts/bosses/late_boss_encounter.gd")
const RescueAudio := preload("res://scripts/rescue_audio.gd")
const FriendlyShotReactions := preload("res://scripts/machinery/friendly_shot_reactions.gd")
const StoryNpcLayer := preload("res://scripts/machinery/story_npc_layer.gd")
const QuestItems := preload("res://scripts/quests/quest_items.gd")
const Basketball := preload("res://scripts/minigames/basketball.gd")
const LowerEastTaxi := preload("res://scripts/minigames/lower_east_taxi.gd")
const SupplyGenerators := preload("res://scripts/pickups/supply_generators.gd")
const SecretIsland := preload("res://scripts/secret_island/secret_island.gd")
const FishShoals := preload("res://scripts/environment/fish_shoals.gd")
const Butterflies := preload("res://scripts/environment/butterflies.gd")
const PositiveSnow := preload("res://scripts/environment/positive_snow.gd")
const WetFootprints := preload("res://scripts/environment/wet_footprints.gd")
const LevelSky := preload("res://scripts/environment/level_sky.gd")
const Rain := preload("res://scripts/environment/rain_field.gd")
const BonusNotifier := preload("res://scripts/bonus/notifier.gd")
const BonusPoster := preload("res://scripts/bonus/poster_retirement.gd")
const DirectionalParticles := preload("res://scripts/environment/directional_particles.gd")
const DirectionalLights := preload("res://scripts/environment/authored_directional_lights.gd")
const VertexLights := preload("res://scripts/environment/vertex_light_control.gd")
const AttachedSprites := preload("res://scripts/environment/attached_sprites.gd")
const V100 := preload("res://scripts/v100/v100.gd")
const HmsViggolina := preload("res://scripts/hms/hms.gd")
const RumpusRoom := preload("res://scripts/rumpus_room/rumpus_room.gd")
const DinosUpstairs := preload("res://scripts/dinos_upstairs/dinos_upstairs.gd")
const DinosDownstairs := preload("res://scripts/dinos_downstairs/dinos_downstairs.gd")
const Meer := preload("res://scripts/meer/meer.gd")
const VabBuilding := preload("res://scripts/vab/vab.gd")
const BeaverDam := preload("res://scripts/beaver_dam/beaver_dam.gd")
const Undermill := preload("res://scripts/undermill/lessons.gd")
const CityBriefing := preload("res://scripts/world_quack/briefing.gd")
const Museum := preload("res://scripts/museum/museum.gd")
const LowerEastTrain := preload("res://scripts/lower_east_train.gd")
const Artillery := preload("res://scripts/machinery/level_artillery.gd")
const VillagePresentation := preload("res://scripts/village_presentation.gd")
const BearGenerators := preload("res://scripts/combat/enemies/bear_generators.gd")
const EnemySurfaces := preload("res://scripts/combat/enemies/enemy_surfaces.gd")
const NativePortal := preload("res://scripts/native_level_portal.gd")
const PressureCourse := preload("res://scripts/minigames/pressure_course.gd")
const GroundVehicle := preload("res://scripts/machinery/ground_vehicle.gd")
const JungleStory := preload("res://scripts/jungle/jungle.gd")
const SurfaceFrames := preload("res://scripts/materials/surface_frame_player.gd")
const SurfaceFrameSet := preload("res://scripts/materials/surface_frame_set.gd")
const LevelEffects := preload("res://scripts/machinery/level_effects.gd")
const LevelAmbience := preload("res://scripts/machinery/level_ambience.gd")
const ScriptedParticles := preload("res://scripts/machinery/scripted_particles.gd")
const PipeJets := preload("res://scripts/machinery/pipe_jets.gd")
const TimeAttack := preload("res://scripts/time_attack.gd")
const SargeTrial := preload("res://scripts/minigames/sarge_trial.gd")
const TempleSlots := preload("res://scripts/temple/slot_machine.gd")
const BadPlace := preload("res://scripts/bad_place/bad_place.gd")
const Compound := preload("res://scripts/compound/compound.gd")
const SourceBall := preload("res://scripts/rumpus_room/source_ball.gd")
const LooseBody := preload("res://scripts/machinery/source_loose_body.gd")
const TOKEN_CUE := preload("res://generated/audio/samples/furfighters/sample_0092.wav")
const TOKEN_GOAL_CUE := preload("res://generated/audio/samples/furfighters/sample_0103.wav")

## Named operating modes of the level scene.
enum Mode { UNSPECIFIED = 0, LEVEL = 1, HUB = 2, BOSS = 3, ARENA = 4 }

const SOURCE_MODES := {&"LEVEL": Mode.LEVEL, &"SELECT": Mode.HUB, &"BOSS": Mode.BOSS, &"DMATCH": Mode.ARENA}

## Canonical map key used for resource lookup and campaign routing.
@export var level_key: StringName
## Map category used to distinguish regular levels, hubs, bosses and arena previews.
@export var mode := Mode.UNSPECIFIED
## Optional cinematic key scheduled before the playable map.
@export var intro_key: StringName
## Editable exit triggers registered with the campaign world.
@export var exits: Array[PortCampaignExit]
## Default spawn pose when the map has no restored checkpoint.
@export var player_entry: Marker3D
## Optional music stream for this level.
@export var music: AudioStreamOggVorbis
## Collectible pyramids assigned to this level scene.
@export var tokens: Array[PortTokenPickup]
## Indexed source text table used by authored commands and actors.
@export var source_text: PackedStringArray
## Authored command tracks routed to placements by stable IDs.
@export var script_tracks: Array[PortScriptTrack]
## Frame animation tracks for the level surface materials.
@export var surface_frames: SurfaceFrameSet
## Axes on which an authored current also affects a player outside water.
@export var dry_current_axes := Vector3.ZERO

## Reports the pyramid whose collection is being credited.
signal token_collected(token: PortTokenPickup)
## Reports the portal whose exit countdown finished.
signal exit_completed(portal: PortCampaignExit)
## Reports the updated character to listeners.
signal character_changed(changer: PortCharacterChanger)
## Reports the child that completed its departure and whether the rescue earns credit.
signal child_departed(child: PortRescueChild, credited: bool)
## Notifies listeners of the hub memory written event.
signal hub_memory_written(pid: int)
## Reports the required collectible total and its category.
signal hub_requirement_failed(required: int, babies: bool)
## Reports the hub camera state, including HUD and enemy pause behavior.
signal hub_camera_changed(active: bool, hide_hud: bool)
## Requests boss ending from the owning scene.
signal boss_ending_requested
## Notifies listeners of the bonus discovered event.
signal bonus_discovered(key: StringName)

var _active_exit: PortCampaignExit
var _world: PortAuthoredWorld
var _story_npcs: StoryNpcLayer
var _player: PortCampaignPlayer
var _changers: Array[PortCharacterChanger] = []
var _changer_clock := 0.0
var _waters: Array[PortWaterArea] = []
var _ice_waters: Array[PortWaterArea] = []
var _wave_waters: Array[PortWaterArea] = []
var _surface_wave_time := 0.0
var _ocean: PortOceanMotion
var _currents: Array[PortCurrentVolume] = []
var _lifetime_tokens := 0
var _lifetime_babies := 0
var _current_tokens := 0
var _bullet_marks := preload("res://scripts/environment/bullet_marks.gd").new()
var _token_event := false
var _token_clock := 0.0
var _token_sample_tick := 0
var _token_pose := Basis.IDENTITY
var _token_pitch := 200
var _token_pitch_deadline := 0
var debug_ignore_requirements := false:
	set(value):
		debug_ignore_requirements = value
		if is_instance_valid(_world) and _world._hub != null:
			_world._hub.debug_ignore_requirements = value
var _children: Array[PortRescueChild] = []
var _active_rescue: PortRescueChild
var _rescue_audio: RescueAudio
var _rescue_clock := 0.0
var _enemies: PortEnemyPool
var _patrols: PortEnemyPool
var _crocodiles: PortEnemyPool
var _peacocks: PortEnemyPool
var _armadillos: PortEnemyPool
var _chameleons: PortEnemyPool
var _shrimp: PortEnemyPool
var _gronda: PortEnemyPool
var _foxes: PortEnemyPool
var _enemy_surfaces: EnemySurfaces
var _water_contacts: EnemySurfaces
var _generators: BearGenerators
var _camera_pauses_enemies := false
var _countdown_sound: AudioStreamPlayer
var _quests: QuestItems
var _basketball: Basketball
var _pressure: PressureCourse
var _ground_vehicle: GroundVehicle
var _jungle_story: JungleStory
var _surface_frames := SurfaceFrames.new()
var _effects := LevelEffects.new()
var _ambience: LevelAmbience
var _particles := ScriptedParticles.new()
var _butterflies := Butterflies.new()
var _snow := PositiveSnow.new()
var _footprints := WetFootprints.new()
var rain := Rain.new()
var bonus_recording := true
var bonus_notifier := BonusNotifier.new()
var bonus_poster: BonusPoster
var _directional_particles := DirectionalParticles.new()
var _directional_lights := DirectionalLights.new()
var vertex_lights := VertexLights.new()
var _attached_sprites := AttachedSprites.new()
var _pipe_jets := PipeJets.new()
var time_attack: TimeAttack
var _sarge: SargeTrial
var _taxi: LowerEastTaxi
var _train: LowerEastTrain
var _artillery: Artillery
var _museum: Museum
var _beaver_dam: BeaverDam
var _undermill: Undermill
var _city_briefing: CityBriefing
var _vab: VabBuilding
var _meer: Meer
var _dinos_downstairs: DinosDownstairs
var _dinos_upstairs: DinosUpstairs
var _rumpus_room: RumpusRoom
var _temple_slots: TempleSlots
var _bad_place: BadPlace
var _compound: Compound
var _secret_island: SecretIsland
var _v100: V100
var _hms: HmsViggolina
var _supplies: SupplyGenerators
var _village: VillagePresentation
var _gwynth: Gwynth
var _juanita: Juanita
var _late_boss: LateBoss
var _occlusion_viewport: Viewport
var _previous_occlusion := false


## Translate the source catalog and accept older custom scenes with a string scene_mode.
static func mode_from_source(source_mode: StringName) -> Mode:
	return SOURCE_MODES.get(source_mode, Mode.UNSPECIFIED)


## Read the old scene_mode property when loading a scene saved before the enum was introduced.
func _set(property: StringName, value: Variant) -> bool:
	if property != &"scene_mode" or not (value is String or value is StringName):
		return false
	mode = mode_from_source(StringName(value))
	return true


## Register scene-tree hooks when the level scene is added.
func _enter_tree() -> void:
	# Scope the baked hangar occluder to its level's viewport and lifetime.
	if has_node("Geometry/AftHangarOccluder"):
		_occlusion_viewport = get_viewport()
		_previous_occlusion = _occlusion_viewport.use_occlusion_culling
		_occlusion_viewport.use_occlusion_culling = true


## Bind the active player to this scene’s placements, mechanisms, progress records and presentation
## owners.
func bind_player(player: PortCampaignPlayer, collected := PackedStringArray(), lifetime_tokens := 0,
		rescues := PackedStringArray(), lifetime_babies := 0, hub_flags := PackedInt32Array(),
		completed := PackedStringArray(), recover_boss_intro := false,
		boss_latches := PackedStringArray()) -> void:
	_player = player
	LevelSky.bind(self, level_key)
	player.space_character_voice = level_key == &"space_bs"
	# The Village uses material 5 only on the two hearth faces of static_0217.
	player.fire_floor_enabled = level_key == &"homew_hb"
	process_physics_priority = -10
	_lifetime_tokens = lifetime_tokens
	_lifetime_babies = lifetime_babies
	_current_tokens = collected.size()
	var authoring := get_node_or_null("NativeActions")
	if authoring != null:
		for node in authoring.find_children("*", "Area3D", true, false):
			var native_portal := node as NativePortal
			if native_portal != null:
				var portal := native_portal.bind_player(player)
				if portal != null:
					exits.append(portal)
	if player.combat != null:
		player.combat.ground_collision_mask = 2 | 8 | 64
		player.combat.set_surface_marks(_bullet_marks)
	var physical_objects := get_node_or_null("PhysicalObjects")
	var rolling_attachments := get_node_or_null("RollingAttachments")
	_world = PortAuthoredWorld.new(level_key, $Placements, script_tracks,
		$Geometry, get_node_or_null("Machinery"), exits, player, hub_flags, completed,
		get_node_or_null("AuthoredPaths"), get_node_or_null("SharedMachinery"), get_node_or_null("ContactMachinery"),
		false, physical_objects, rolling_attachments)
	_world.remove_stationary_attachment_collision(rolling_attachments,
		get_node_or_null("Collision/UnownedCollision"))
	player.bind_lift_supports(_world._machinery.values())
	if physical_objects != null:
		for body in physical_objects.get_children():
			var valid := true
			if body is SourceBall:
				valid = body.bind(_world._placements.get(body.placement_id), water_depth)
				if valid and level_key == &"homew_hb":
					body.fit_model_to_sphere()
			elif body is LooseBody:
				valid = body.bind(_world._placements.get(body.placement_id))
			else:
				continue
			if not valid or not _world.bind_live_placement(body.placement_id, body):
				push_error("Invalid physics object %s/%s." % [level_key, body.placement_id])
	var shoals := get_node_or_null("FishShoals") as FishShoals
	if shoals != null and not shoals.bind(_world, func() -> Array: return [player]):
		push_error("Invalid %s fish shoal mapping." % level_key)
	if not _butterflies.bind(level_key, self, $Placements.get_children(), self):
		push_error("Missing authored 592F presentation on %s." % level_key)
	if not _snow.bind(self, _world._placements, level_key == &"space_l3", level_key == &"newyk_l1"):
		push_error("Invalid A56C/BBB7 weather chain on %s." % level_key)
	if not rain.bind(level_key, self, _world._placements, water_crossing):
		push_error("Invalid 8803/BBB7 rain field on %s." % level_key)
	rain.impact.connect(_rain_water_impulse)
	if not _directional_particles.bind(level_key, self, $Placements.get_children(), _world.placement_node):
		push_error("Missing source F401 binding on %s." % level_key)
	elif not _directional_particles.sources.is_empty():
		_world.bind_recipient(_directional_particles.receive)
	if not _directional_lights.bind(self, _world):
		push_error("Missing source 3FD1 attachment on %s." % level_key)
	if not vertex_lights.bind(level_key, $Placements.get_children()):
		push_error("Missing source D9FC descriptor binding on %s." % level_key)
	elif vertex_lights.bank != null:
		_world.bind_recipient(vertex_lights.receive)
	if not _attached_sprites.bind(level_key, self, $Placements.get_children(), _world.placement_node):
		push_error("Missing source textured-card binding on %s." % level_key)
	elif not _attached_sprites.sources.is_empty():
		_world.bind_recipient(_attached_sprites.receive)
	bonus_notifier.recording = bonus_recording
	if not bonus_notifier.bind(_world._placements):
		push_error("Invalid CAD9 bonus selector on %s." % level_key)
	elif not bonus_notifier.selectors.is_empty():
		bonus_notifier.discovered.connect(bonus_discovered.emit)
		_world.bind_recipient(bonus_notifier.receive)
		bonus_notifier.initialize_completion(_world._placements, completed, receive_authored_message)
	if level_key == &"newyk_l1":
		bonus_poster = BonusPoster.new()
		if not bonus_poster.bind(_world, _effects.global_cue):
			push_error("Missing World Quack APOS816 poster retirement binding.")
	_world.hub_memory_written.connect(hub_memory_written.emit)
	_world.hub_requirement_failed.connect(hub_requirement_failed.emit)
	_world.hub_camera_changed.connect(_hub_camera)
	_world.countdown_beep.connect(_play_countdown_beep)
	if Artillery.EMITTERS.has(level_key):
		_artillery = Artillery.new()
		_artillery.name = "Artillery"
		add_child(_artillery)
		if not _artillery.bind(level_key, _world, player, script_tracks):
			push_error("Could not bind %s source artillery." % level_key)
			_artillery.queue_free()
			_artillery = null
	_ground_vehicle = get_node_or_null("GroundVehicle") as GroundVehicle
	if _ground_vehicle != null:
		if _ground_vehicle.bind(_world, player):
			_ground_vehicle.camera_changed.connect(_ground_vehicle_camera)
		else:
			push_error("Could not bind %s ground vehicle and source queries." % level_key)
			_ground_vehicle = null
	_jungle_story = get_node_or_null("JungleStory") as JungleStory
	if _jungle_story != null:
		if _jungle_story.bind(_world, player, script_tracks, hub_flags):
			_jungle_story.camera_changed.connect(_jungle_story_camera)
			_jungle_story.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind the Jungle's authored story and progress.")
			_jungle_story = null
	_pressure = get_node_or_null("PressureCourse") as PressureCourse
	if _pressure != null:
		if _pressure.bind(_world, player, script_tracks, hub_flags, level_key):
			_pressure.camera_changed.connect(_hub_camera)
			_pressure.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind %s pressure controls and presentation." % level_key)
			_pressure = null
	if level_key == &"newyk_l2":
		_train = LowerEastTrain.new()
		if _train.bind(_world, player, script_tracks):
			_train.camera_changed.connect(_hub_camera)
		else:
			push_error("Could not bind the Lower East Quack train's authored sections.")
			_train = null
	_village = get_node_or_null("VillagePresentation") as VillagePresentation
	if _village != null:
		if _village.bind(_world, player, completed):
			_village.camera_changed.connect(_hub_camera)
		else:
			push_error("Cannot bind Village projection and subway presentation.")
			_village = null
	var authored_tokens := get_node_or_null("Pickups/Tokens")
	if tokens.is_empty() and authored_tokens != null:
		for child in authored_tokens.get_children():
			var token := child as PortTokenPickup
			if token != null:
				tokens.append(token)
	_supplies = get_node_or_null("SupplyGenerators") as SupplyGenerators
	if _supplies != null and not _supplies.bind(_world, player):
		push_error("Cannot bind source supply generators for %s." % level_key)
		_supplies = null
	var equipment := get_node_or_null("Pickups/Equipment") as PortEquipmentPool
	if equipment != null:
		equipment.bind_player(player, player.combat)
	var bear_sight_mask := 1 << 15 if has_node("EnemySurfaces") else 8
	_enemies = get_node_or_null("GameplayActors/Enemies") as PortEnemyPool
	if _enemies != null and not _enemies.bind_player(player, player.combat, bear_sight_mask, _world.placement_node, water_depth):
		push_error("Enemy rig binding failed for " + String(level_key))
	_patrols = get_node_or_null("Patrols/PatrolEnemies") as PortEnemyPool
	if _patrols != null and not _patrols.bind_player(player, player.combat, bear_sight_mask, _world.placement_node, water_depth):
		push_error("Patrol rig or DF05 route binding failed for " + String(level_key))
	_enemy_surfaces = get_node_or_null("EnemySurfaces") as EnemySurfaces
	if _enemy_surfaces != null:
		_enemy_surfaces.bind(_world._machinery)
	_crocodiles = get_node_or_null("Crocodiles/Enemies") as PortEnemyPool
	if _crocodiles != null and not _crocodiles.bind_player(player, player.combat, 8, _world.placement_node, water_depth):
		push_error("Crocodile rig or DF05 route binding failed for " + String(level_key))
	_peacocks = get_node_or_null("Peacocks/Enemies") as PortEnemyPool
	if _peacocks != null and not _peacocks.bind_player(player, player.combat, 8, _world.placement_node, water_depth):
		push_error("Peacock rig or launcher binding failed for " + String(level_key))
	_armadillos = get_node_or_null("Armadillos/Enemies") as PortEnemyPool
	if _armadillos != null and not _armadillos.bind_player(player, player.combat, 8, _world.placement_node, water_depth, String(level_key) in completed):
		push_error("Armadillo rig or launcher binding failed for " + String(level_key))
	_chameleons = get_node_or_null("Chameleons/Enemies") as PortEnemyPool
	if _chameleons != null and not _chameleons.bind_player(player, player.combat, 8, _world.placement_node, water_depth, String(level_key) in completed):
		push_error("Chameleon rig binding failed for " + String(level_key))
	_shrimp = get_node_or_null("Shrimp/Enemies") as PortEnemyPool
	if _shrimp != null:
		if not _shrimp.bind_player(player, player.combat, 8, _world.placement_node, water_depth):
			push_error("Shrimp rig or route binding failed for " + String(level_key))
		_world.bind_recipient(_shrimp.receive_shrimp_route)
	_gronda = get_node_or_null("Gronda/Enemies") as PortEnemyPool
	if _gronda != null and not _gronda.bind_player(player, player.combat, 8, _world.placement_node, water_depth, String(level_key) in completed):
		push_error("Gronda rig or attachment binding failed for " + String(level_key))
	_foxes = get_node_or_null("Foxes/Enemies") as PortEnemyPool
	if _foxes != null:
		if not _foxes.bind_player(player, player.combat, 8, _world.placement_node, water_depth, String(level_key) in completed):
			push_error("Fox rig or route binding failed for " + String(level_key))
		_world.bind_recipient(_foxes.receive_fox_route)
	if BearGenerators.has_data(level_key):
		_generators = BearGenerators.new()
		_generators.name = "BearGenerators"
		add_child(_generators)
		if not _generators.bind(level_key, _world, player, water_depth):
			push_error("Cannot bind the map's 0186 bear generators.")
			_generators.queue_free()
			_generators = null
	var targets := get_node_or_null("GameplayActors/TrainingTargets") as PortTrainingTargetPool
	if targets != null:
		targets.bind_world(receive_authored_message)
	_undermill = get_node_or_null("UndermillLessons") as Undermill
	if _undermill != null:
		if _undermill.bind(_world, player, script_tracks, hub_flags):
			_undermill.camera_changed.connect(_hub_camera)
			_undermill.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind Undermill lesson tracks and cast.")
			_undermill = null
	_city_briefing = get_node_or_null("CityBriefing") as CityBriefing
	if _city_briefing != null:
		if _city_briefing.bind(_world, player, script_tracks, hub_flags):
			_city_briefing.camera_changed.connect(_hub_camera)
			_city_briefing.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind the World Quack briefing.")
			_city_briefing = null
	var digs := get_node_or_null("DigPassages") as PortDigPassages
	if digs != null:
		digs.bind_player(player)
	_beaver_dam = get_node_or_null("BeaverDam") as BeaverDam
	if _beaver_dam != null:
		if _beaver_dam.bind(_world, player, script_tracks, hub_flags):
			_beaver_dam.camera_changed.connect(_hub_camera)
			_beaver_dam.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind Beaver Dam mechanical progression.")
			_beaver_dam = null
	_dinos_downstairs = get_node_or_null("DinosDownstairs") as DinosDownstairs
	if _dinos_downstairs != null:
		if _dinos_downstairs.bind(_world, player, script_tracks, hub_flags):
			_dinos_downstairs.camera_changed.connect(_hub_camera)
			_dinos_downstairs.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind Dinos Downstairs's source rigs and appliance routes.")
			_dinos_downstairs = null
	_dinos_upstairs = get_node_or_null("DinosUpstairs") as DinosUpstairs
	if _dinos_upstairs != null:
		if _dinos_upstairs.bind(_world, player, script_tracks, hub_flags):
			_dinos_upstairs.camera_changed.connect(_hub_camera)
			_dinos_upstairs.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind Dinos Upstairs's source tank and Dustee.")
			_dinos_upstairs = null
	_rumpus_room = get_node_or_null("RumpusRoom") as RumpusRoom
	if _rumpus_room != null:
		if _rumpus_room.bind(_world, player, script_tracks, hub_flags):
			_rumpus_room.camera_changed.connect(_hub_camera)
			_rumpus_room.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind the Rumpus Room's authored balls and traversal.")
			_rumpus_room = null
	_temple_slots = get_node_or_null("TempleSlotMachine") as TempleSlots
	if _temple_slots != null:
		if _temple_slots.bind(_world, player, source_text, script_tracks, hub_flags):
			_temple_slots.camera_changed.connect(_hub_camera)
			_temple_slots.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind the Temple's authored reels and payout routes.")
			_temple_slots = null
	_bad_place = get_node_or_null("BadPlace") as BadPlace
	if _bad_place != null:
		if _bad_place.bind(_world, player, script_tracks, hub_flags):
			_bad_place.camera_changed.connect(_hub_camera)
			_bad_place.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind The Bad Place's authored characters and returns.")
			_bad_place = null
	_compound = get_node_or_null("Compound") as Compound
	if _compound != null:
		if _compound.bind(_world, player, script_tracks, hub_flags):
			_compound.camera_changed.connect(_hub_camera)
			_compound.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind the Compound's authored crane and story.")
			_compound = null
	_hms = get_node_or_null("HmsViggolina") as HmsViggolina
	if _hms != null:
		if _hms.bind(_world, player, script_tracks, hub_flags, water_crossing):
			_hms.camera_changed.connect(_hub_camera)
			_hms.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind H.M.S. Viggolina's authored controls and aircraft.")
			_hms = null
	_v100 = get_node_or_null("V100") as V100
	if _v100 != null:
		if _v100.bind(_world, player, script_tracks, hub_flags, water_crossing):
			_v100.camera_changed.connect(_hub_camera)
			_v100.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind The V-100's authored sonar and proximity trials.")
			_v100 = null
	_secret_island = get_node_or_null("SecretIsland") as SecretIsland
	if _secret_island != null:
		if _secret_island.bind(_world, player, script_tracks, hub_flags, _enemies, water_depth):
			_secret_island.camera_changed.connect(_hub_camera)
			_secret_island.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind Secret Island's authored progression.")
			_secret_island = null
	var water_layer := get_node_or_null("Water")
	_juanita = get_node_or_null("JuanitaEncounter") as Juanita
	_ocean = get_node_or_null("WaterMotion/Ocean") as PortOceanMotion
	for container in [water_layer, _ocean, get_node_or_null("BeaverDam/Hydraulics"),
			get_node_or_null("DinosDownstairs/Hydraulics"), get_node_or_null("DinosUpstairs/Hydraulics"), get_node_or_null("V100/Hydraulics")]:
		if container != null:
			for child in container.get_children():
				if child is PortWaterArea:
					_waters.append(child)
	if _juanita != null:
		_waters.append(_juanita.water)
	for water in _waters:
		if not water.source_parent_id.is_empty():
			var parent := _world.placement_node(water.source_parent_id)
			if parent == null:
				push_error("Water %s is missing its live parent %s." % [water.source_id, water.source_parent_id])
				continue
			water.reparent(parent)
	if _ocean != null:
		_ocean.bind($Geometry)
	_footprints.bind(player, water_depth)
	for currents in [get_node_or_null("Water/TunnelCurrents"), get_node_or_null("WaterMotion/Currents"), get_node_or_null("V100/Currents"),
			get_node_or_null("SecretIsland/Currents")]:
		if currents == null:
			continue
		for child in currents.get_children():
			if child is PortCurrentVolume:
				_currents.append(child)
	_currents.reverse()
	if not _waters.is_empty():
		_waters.reverse()
		for water in _waters:
			if water.lethal_ice:
				_ice_waters.append(water)
			var source := _world._placements.get(water.source_id) as PortPlacement
			if source != null and source.actor_type == 0x8b1f and water.bind_vertex_waves(source.flags):
				_wave_waters.append(water)
		_water_contacts = get_node_or_null("WaterContactSurfaces") as EnemySurfaces
		var ripple := Callable()
		if not _wave_waters.is_empty() and _water_contacts != null:
			_water_contacts.bind(_world._machinery)
			ripple = _player_wave_contact
		var dry_axes := dry_current_axes
		if dry_axes.is_zero_approx() and (_dinos_upstairs != null or _v100 != null or _secret_island != null):
			dry_axes = Vector3.ONE
		var ice_depth := _ice_water_depth if not _ice_waters.is_empty() else Callable()
		player.bind_water(water_depth, water_current, not dry_axes.is_zero_approx(), dry_axes, ripple, ice_depth)
		if player.combat != null and player.combat.has_method(&"set_projectile_water_provider"):
			player.combat.call(&"set_projectile_water_provider", water_depth, water_crossing)
			player.combat.water_impacted.connect(_rain_water_impulse)
	_changers = _authored_changers()
	for changer in _changers:
		if level_key == &"newyk_l1" and not changer.source_parent_id.is_empty():
			changer.attach_to(_world.placement_node(changer.source_parent_id))
		changer.parent_notified.connect(func(target: StringName) -> void: receive_authored_message(target, 6, 0))
	_changers.sort_custom(func(a: PortCharacterChanger, b: PortCharacterChanger) -> bool:
		return String(a.source_id) < String(b.source_id))
	_changers.reverse()
	for token in tokens:
		token.spent = str(token.source_id) in collected
		token.consumed.connect(_play_token_pickup)
	for portal in exits:
		portal.reset()
	for children in [get_node_or_null("Rescues"), get_node_or_null("AdditionalRescues")]:
		if children == null:
			continue
		for child in children.get_children():
			if child is PortRescueChild:
				if String(child.source_id) in rescues:
					child.retire()
				elif child.follows_parent:
					child.attach_to(_world.placement_node(child.parent_id))
				_children.append(child)
	_children.sort_custom(func(a: PortRescueChild, b: PortRescueChild) -> bool:
		return String(a.source_id) < String(b.source_id))
	if not _children.is_empty():
		_rescue_audio = RescueAudio.new()
		_rescue_audio.name = "RescueAudio"
		add_child(_rescue_audio)
		_rescue_audio.configure()
		for child in _children:
			child.phase_changed.connect(_rescue_audio.phase_changed)
	_vab = get_node_or_null("VabBuilding") as VabBuilding
	if _vab != null:
		if _vab.bind(_world, player, script_tracks, hub_flags, water_crossing):
			_vab.camera_changed.connect(_hub_camera)
			_vab.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind VAB transport and its source loading sequences.")
			_vab = null
	_meer = get_node_or_null("Meer") as Meer
	if _meer != null:
		if _meer.bind(_world, player, script_tracks, hub_flags, water_crossing):
			_meer.camera_changed.connect(_hub_camera)
			_meer.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind Space Station Meer's source shuttle and counters.")
			_meer = null
	_museum = get_node_or_null("Museum") as Museum
	if _museum != null:
		if _museum.bind(_world, player, script_tracks, hub_flags, _children):
			_museum.camera_changed.connect(_hub_camera)
			_museum.memory_written.connect(hub_memory_written.emit)
		else:
			push_error("Could not bind authored Museum mechanisms.")
			_museum = null
	_gwynth = get_node_or_null("GwynthEncounter") as Gwynth
	if _gwynth != null:
		_gwynth.camera_changed.connect(_hub_camera)
		if not _gwynth.bind(self, player, _world, script_tracks, "newyk_bs" in completed, recover_boss_intro):
			push_error("Saving Gwynth's authored dependencies did not bind.")
	if _juanita != null:
		_juanita.camera_changed.connect(_hub_camera)
		if not _juanita.bind(self, player, _world, script_tracks, completed, recover_boss_intro):
			push_error("Saving Juanita's authored dependencies did not bind.")
	_late_boss = get_node_or_null("LateBossEncounter") as LateBoss
	if _late_boss != null:
		_late_boss.camera_changed.connect(_hub_camera)
		_late_boss.ending_requested.connect(boss_ending_requested.emit)
		if _late_boss.bind(self, player, _world, script_tracks, completed, recover_boss_intro):
			_late_boss.restore_latches(boss_latches)
		else:
			push_error("%s authored boss dependencies did not bind." % level_key)
	_surface_frames.bind(level_key, self, surface_frames)
	_sarge = get_node_or_null("SargeTrial") as SargeTrial
	if _sarge != null:
		var speaker := Callable()
		if _vab != null:
			speaker = _vab._speech.dialogue.speaking_family
		elif _rumpus_room != null:
			speaker = _rumpus_room._speech.dialogue.speaking_family
		if _sarge.bind(level_key, _world, player, source_text, script_tracks, speaker):
			_sarge.camera_changed.connect(_hub_camera)
		else:
			push_error("Could not bind the authored Sarge trial for %s." % level_key)
			_sarge = null
	_particles.bind(self, _world)
	_particles.bind_weather(self, _world, func() -> Array: return [_player], rain.player_exposed)
	player.powerups.bind_detachment_particles(func(at: Vector3) -> void: _particles.emit_shield_detachment(self, at))
	_pipe_jets.bind(self, _world, player, _particles)
	if not script_tracks.is_empty():
		_effects.bind_gameplay(self, _world, level_key)
	_ambience = get_node_or_null("Ambience") as LevelAmbience
	if _ambience != null and not _ambience.bind(_world):
		push_error("%s has an unbound ambience source." % level_key)
		_ambience = null
	_story_npcs = get_node_or_null("StoryNpcs") as StoryNpcLayer
	if _story_npcs != null:
		_story_npcs.bind(_world)
	if player.combat != null:
		var reactions := FriendlyShotReactions.new()
		reactions.name = "FriendlyShotReactions"
		add_child(reactions)
		if not reactions.bind(self, player, level_key):
			reactions.queue_free()


## Report whether the gwynth intro latched condition is satisfied.
func gwynth_intro_latched() -> bool:
	return _gwynth != null and _gwynth.intro_latched


## Test the boss intro latched condition for the supplied state.
func boss_intro_latched() -> bool:
	return (
		gwynth_intro_latched() or (_juanita != null and _juanita.intro_latched)
		or (_late_boss != null and _late_boss.intro_latched)
	)


## Return the boss active latches from the current state.
func boss_active_latches() -> PackedStringArray:
	return _late_boss.active_latches() if _late_boss != null else PackedStringArray()


## Bind the quests. Update quests, basketball, and taxi.
func bind_quests(counts: Dictionary[int, int], spent: PackedStringArray, notify: Callable) -> void:
	_quests = get_node_or_null("Quests") as QuestItems
	if _quests != null:
		if _quests.bind(level_key, _player, _world, script_tracks, counts, spent):
			_quests.changed.connect(notify)
			if _village != null:
				_quests.pickup_started.connect(_village.pickup_started)
				if "apos_0382" in spent:
					_village.restore_token_collected()
		else:
			push_error("Cannot bind quest objects for " + String(level_key))
			_quests = null
	if _secret_island != null:
		_secret_island.bind_quests(_quests)
	_basketball = get_node_or_null("Basketball") as Basketball
	if _basketball != null:
		if not _basketball.bind($Geometry, _player, _world, water_depth):
			push_error("Could not bind the Lower East Quack court.")
			_basketball = null
		else:
			_basketball.camera_changed.connect(func(active: bool) -> void: _hub_camera(active, active, active))
	if level_key == &"newyk_l2":
		_taxi = LowerEastTaxi.new()
		_taxi.name = "LowerEastTaxi"
		add_child(_taxi)
		if _taxi.bind(_world, _player):
			_taxi.camera_changed.connect(_hub_camera)
		else:
			_taxi.queue_free()
			_taxi = null


## Return the result of [code]_quests.item_name(id, locale) if _quests != null else ""[/code].
func quest_item_name(id: int, locale: String) -> String:
	return _quests.item_name(id, locale) if _quests != null else ""


## Run the level-owned physics updates and authored dispatch for the current frame.
func _physics_process(delta: float) -> void:
	_surface_frames.advance(delta)
	if _ocean != null:
		_ocean.advance(delta)
	if _world != null and is_instance_valid(_player):
		var player_alive := _player.health > 0
		if _gwynth != null:
			_gwynth.advance_world(delta)
		elif _juanita != null:
			_juanita.advance_world(delta)
		elif _late_boss != null:
			_late_boss.advance_world(delta)
		if _museum != null:
			_museum.advance_before(delta)
		if _beaver_dam != null:
			_beaver_dam.advance_before(delta)
		if _undermill != null:
			_undermill.advance_before(delta)
		if _city_briefing != null:
			_city_briefing.advance_before(delta)
		if _vab != null:
			_vab.advance_before(delta)
		if _meer != null:
			_meer.advance_before(delta)
		if _dinos_downstairs != null:
			_dinos_downstairs.advance_before(delta)
		if _dinos_upstairs != null:
			_dinos_upstairs.advance_before(delta)
		if _rumpus_room != null:
			_rumpus_room.advance_before(delta)
		if _temple_slots != null:
			_temple_slots.advance_before(delta)
		if _bad_place != null:
			_bad_place.advance_before(delta, _current_tokens)
		if _compound != null:
			_compound.advance_before(delta)
		if _hms != null:
			_hms.advance_before(delta)
		if _v100 != null:
			_v100.advance_before(delta)
		if _secret_island != null:
			_secret_island.advance_before(delta)
		if _pressure != null:
			_pressure.advance_before(delta)
		if _jungle_story != null:
			_jungle_story.advance_before(delta)
		var vehicle_ticks := 0
		if _ground_vehicle != null:
			vehicle_ticks = _ground_vehicle.advance(delta, _camera_pauses_enemies)
		if _artillery != null:
			_artillery.advance_mover(delta)
		_world.advance(_player.global_position, delta, player_alive and not _player.is_rescuing(),
			_lifetime_tokens, _lifetime_babies)
		if _story_npcs != null:
			_story_npcs.advance(delta)
		if _enemy_surfaces != null:
			_enemy_surfaces.advance()
		if _water_contacts != null:
			_water_contacts.advance()
		if not _butterflies.samples.is_empty():
			var actors := PackedVector3Array([_player.rescue_pose().origin])
			var origins := PackedVector3Array([actors[0], _player.view.global_position])
			_butterflies.advance(delta * 30.0, actors, origins)
		_snow.advance(_player.view.global_transform, delta * 30.0)
		rain.advance(_player.view.global_transform, delta * 30.0)
		_advance_water_surfaces(delta * 30.0)
		_footprints.advance(delta * 30.0)
		_directional_particles.advance(delta * 30.0, _player.view.global_basis)
		_directional_lights.advance()
		_attached_sprites.advance(_player.view.global_transform)
		_pipe_jets.advance(delta)
		if _artillery != null:
			_artillery.advance(delta)
		_particles.advance(_player.rescue_pose().origin, _player.view.global_transform, delta)
		if _ground_vehicle != null:
			_ground_vehicle.advance_camera(vehicle_ticks)
		if _generators != null:
			_generators.advance(delta)
		if _train != null:
			_train.advance(delta)
		if _museum != null:
			_museum.advance_after(delta)
		if _beaver_dam != null:
			_beaver_dam.advance_after(delta)
		if _undermill != null:
			_undermill.advance_after()
		if _city_briefing != null:
			_city_briefing.advance_after()
		if _vab != null:
			_vab.advance_after(delta)
		if _meer != null:
			_meer.advance_after(delta)
		if _dinos_downstairs != null:
			_dinos_downstairs.advance_after(delta)
		if _dinos_upstairs != null:
			_dinos_upstairs.advance_after(delta)
		if _rumpus_room != null:
			_rumpus_room.advance_after()
		if _temple_slots != null:
			_temple_slots.advance_after()
		if _bad_place != null:
			_bad_place.advance_after()
		if _compound != null:
			_compound.advance_after()
		if _hms != null:
			_hms.advance_after(delta)
		if _v100 != null:
			_v100.advance_after(delta)
		if _secret_island != null:
			_secret_island.advance_after(delta)
		if _supplies != null:
			_supplies.advance(delta)
		if _pressure != null:
			_pressure.advance_after()
		if _jungle_story != null:
			_jungle_story.advance_after(delta)
		if _basketball != null:
			_basketball.advance(delta)
		if _taxi != null:
			_taxi.advance(delta)
		if _village != null:
			_village.advance(delta)
		if _sarge != null:
			_sarge.advance(delta)
		if _gwynth != null:
			_gwynth.advance_camera()
		elif _juanita != null:
			_juanita.after_world()
		elif _late_boss != null:
			_late_boss.after_world()
		_effects.advance(_player.view.global_position)
		if _ambience != null:
			var listener := _player.rescue_pose().origin if player_alive else _player.view.global_position
			_ambience.advance(listener, delta)
		if level_key in [&"final_hb", &"angkr_l2"]:
			_player.set_authored_wind(_world.wind_at(_player.rescue_pose(), _player.character_index))
		_advance_rescues(delta)
		if time_attack != null:
			time_attack.advance(delta)
		if not player_alive:
			return
		if _quests != null:
			_quests.advance(delta)
		_advance_token_visuals(delta)
		for token in tokens:
			if token.collect_if_touched(_player):
				_lifetime_tokens += 1
				_current_tokens += 1
				if _current_tokens == 100:
					_token_event = true
					_play_token_cue(TOKEN_GOAL_CUE)
				token_collected.emit(token)
		_advance_changers(delta)
		if not _player.is_rescuing() and (time_attack == null or time_attack.ticks != 0):
			_advance_exits(delta)


## Advance the token visuals. Update token clock, token sample tick, and token pose.
func _advance_token_visuals(delta: float) -> void:
	_token_clock += delta * 30.0
	while _token_sample_tick < floori(_token_clock):
		_token_sample_tick += 1
		_token_pose = (_token_pose * Basis(Vector3.RIGHT, 0.1 * sin(_token_sample_tick * 0.1))
			* Basis(Vector3.UP, 0.0467247) * Basis(Vector3.BACK, -0.0237698)).orthonormalized()
	for token in tokens:
		token.present(_token_pose, _token_clock)


## Play the token pickup. Update token pitch and token pitch deadline.
func _play_token_pickup(spent: bool) -> void:
	if spent:
		_play_token_cue(TOKEN_CUE)
		return
	if _token_sample_tick > _token_pitch_deadline:
		_token_pitch = 200
	_play_token_cue(TOKEN_CUE, _token_pitch / 256.0)
	_token_pitch = _token_pitch + 10 if _token_pitch < 300 else 200
	_token_pitch_deadline = _token_sample_tick + 60


## Play the token cue. Update stream, bus, and pitch scale.
func _play_token_cue(sample: AudioStream, pitch := 1.0) -> void:
	var voice := AudioStreamPlayer.new()
	voice.stream = sample
	voice.bus = &"Effects"
	voice.pitch_scale = pitch
	add_child(voice)
	voice.finished.connect(voice.queue_free)
	voice.play()


## Return the nearest uncollected token for the supplied arguments.
func nearest_uncollected_token(origin: Vector3) -> PortTokenPickup:
	var nearest: PortTokenPickup
	var closest_distance := INF
	for token in tokens:
		if not token.is_uncollected():
			continue
		var distance := origin.distance_squared_to(token.global_position)
		if distance < closest_distance:
			nearest = token
			closest_distance = distance
	return nearest


## Return the result of [code]_children.size()[/code].
func rescue_count() -> int:
	return _children.size()


## Return the debug minigame win from the current state.
func debug_minigame_win() -> Callable:
	for owner: Node in [
		_basketball,
		_meer.asteroids if _meer != null else null,
		_meer.transport if _meer != null else null,
		_vab.transport if _vab != null else null,
		_v100.sonar if _v100 != null else null,
		_v100.alert if _v100 != null else null,
		_hms,
	]:
		if is_instance_valid(owner) and owner.can_debug_win():
			return Callable(owner, &"debug_win")
	return Callable()


## Bind the time attack.
func bind_time_attack(unlocked: bool) -> void:
	time_attack = get_node_or_null("TimeAttack") as TimeAttack
	if time_attack != null:
		time_attack.bind(_world._placements.get(time_attack.placement_id), _player, unlocked)


## Detach cabinet checkpoint.
func detach_cabinet_checkpoint() -> Dictionary:
	return _rumpus_room._cabinet.detach_checkpoint() if _rumpus_room != null else {}


## Restore cabinet checkpoint. Release owned nodes.
func restore_cabinet_checkpoint(state: Dictionary) -> void:
	if state.is_empty():
		return
	if _rumpus_room != null:
		_rumpus_room._cabinet.restore_checkpoint(state)
	else:
		state.display.queue_free()


## Receive authored message.
func receive_authored_message(target: StringName, message: int, argument: int) -> void:
	if _world != null:
		_world._receive(target, message, argument)


## Release resources and restore state when the level scene leaves the scene tree.
func _exit_tree() -> void:
	if is_instance_valid(_occlusion_viewport):
		_occlusion_viewport.use_occlusion_culling = _previous_occlusion
		_occlusion_viewport = null
	_effects.stop()


## Return the result of [code]_ambience.music_gain if _ambience != null else 1.0[/code].
func ambient_music_gain() -> float:
	return _ambience.music_gain if _ambience != null else 1.0


## Return the countdown seconds from the current state.
func countdown_seconds() -> Dictionary[int, int]:
	if _world != null:
		return _world.countdown_seconds()
	var empty: Dictionary[int, int] = {}
	return empty


## Play the countdown beep. Update countdown sound, bus, and stream.
func _play_countdown_beep() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if _countdown_sound == null:
		_countdown_sound = AudioStreamPlayer.new()
		_countdown_sound.bus = &"Effects"
		_countdown_sound.stream = load("res://generated/audio/samples/furfighters/sample_0062.wav")
		add_child(_countdown_sound)
	_countdown_sound.play()


## Update camera pauses enemies and world paused.
func _hub_camera(active: bool, hide_hud: bool, pause_enemies: bool) -> void:
	_camera_pauses_enemies = pause_enemies
	_world.set_world_pause(active and pause_enemies)
	_player.powerups.world_paused = active and pause_enemies
	_pause_enemies(pause_enemies or _active_rescue != null)
	hub_camera_changed.emit(active, hide_hud)


## Perform the ground vehicle camera step for the level scene.
func _ground_vehicle_camera(active: bool, hide_hud: bool, pause_enemies: bool) -> void:
	if active and _jungle_story != null:
		_jungle_story._camera.end_camera()
	_hub_camera(active, hide_hud, pause_enemies)


## Perform the jungle story camera step for the level scene.
func _jungle_story_camera(active: bool, hide_hud: bool, pause_enemies: bool) -> void:
	if active and _ground_vehicle != null:
		_ground_vehicle.replace_camera()
	_hub_camera(active, hide_hud, pause_enemies)


## Pause enemies.
func _pause_enemies(paused: bool) -> void:
	for pool: PortEnemyPool in [_enemies, _patrols, _crocodiles, _peacocks, _armadillos, _chameleons, _shrimp,
			_gronda, _foxes, _v100.gate_bears if _v100 != null else null]:
		if pool != null:
			pool.pause_for_camera(paused)
	if _secret_island != null:
		_secret_island.set_camera_paused(paused)
	if _generators != null:
		_generators.pause_for_camera(paused)


## Return the water depth sampled at the supplied position.
func water_depth(point: Vector3) -> float:
	return PortWaterArea.depth_in(_waters, point)


## Return the ice water depth for the supplied arguments.
func _ice_water_depth(point: Vector3) -> float:
	return PortWaterArea.depth_in(_ice_waters, point)


## Perform the impose water impulse step for the level scene.
func impose_water_impulse(point: Vector3, amplitude: float) -> void:
	for water in _wave_waters:
		water.impose_vertex_wave(point, amplitude, _surface_wave_time)


## Perform the rain water impulse step for the level scene.
func _rain_water_impulse(point: Vector3, _normal: Vector3, tag: int) -> void:
	if tag >= 0:
		impose_water_impulse(point, 0.10000000149011612)


## Check world collisions.
func _player_wave_contact(body: Transform3D, bounds: Array) -> void:
	if bounds.size() < 6:
		return
	var center_x := (float(bounds[0]) + float(bounds[1])) * 0.5
	var center_z := (float(bounds[4]) + float(bounds[5])) * 0.5
	var from := body * Vector3(center_x, bounds[3], center_z)
	var bottom := body * Vector3(center_x, float(bounds[2]) - 0.1, center_z)
	var crossing := water_crossing(from, bottom)
	if crossing.is_empty() or int(crossing["tag"]) < 0:
		return
	var query := PhysicsRayQueryParameters3D.create(from, crossing["position"], 1 << 19)
	query.hit_back_faces = true
	if get_world_3d().direct_space_state.intersect_ray(query).is_empty():
		impose_water_impulse(crossing["position"], 1.0)


## Advance the water surfaces.
func _advance_water_surfaces(units: float) -> void:
	_surface_wave_time += units
	for water in _wave_waters:
		water.advance_vertex_waves(units)


## Return the water current for the supplied arguments.
func water_current(point: Vector3, bounds_height: float) -> Vector3:
	var current := Vector3.ZERO
	var strongest_tunnel := Vector3.ZERO
	for volume in _currents:
		var acceleration := volume.acceleration_at(point, bounds_height)
		if volume.bidirectional:
			if acceleration.length_squared() > strongest_tunnel.length_squared():
				var heading := _player.rescue_pose().basis.z
				strongest_tunnel = acceleration * signf(acceleration.dot(heading))
		else:
			current += acceleration
	if _juanita != null and _juanita.current_enabled:
		current += _juanita.current.acceleration_at(point, bounds_height)
	if _beaver_dam != null:
		current += _beaver_dam.current_at(point, bounds_height)
	if _dinos_upstairs != null:
		current += _dinos_upstairs.current_at(point, bounds_height)
	return current + strongest_tunnel


## Return the water contact for the supplied segment.
func water_crossing(from: Vector3, end: Vector3) -> Dictionary:
	return PortWaterArea.crossing_in(_waters, from, end)


## Find the character changer.
func find_character_changer(source_id: StringName) -> PortCharacterChanger:
	for changer in _authored_changers():
		if changer.source_id == source_id and changer.target != null:
			return changer
	return null


## Return the authored changers from the current state.
func _authored_changers() -> Array[PortCharacterChanger]:
	var changers: Array[PortCharacterChanger] = []
	for container in [get_node_or_null("GameplayActors/Changers"), get_node_or_null("AdditionalChangers")]:
		if container == null:
			continue
		for child in container.get_children():
			if child is PortCharacterChanger:
				changers.append(child)
	return changers


## Advance the changers.
func _advance_changers(delta: float) -> void:
	var units := delta * 30.0
	_changer_clock += units
	var ticks := floori(_changer_clock)
	_changer_clock -= ticks
	for changer in _changers:
		if changer.advance(_player, units, ticks):
			character_changed.emit(changer)


## Advance the rescues. Update rescue clock, active rescue, and lifetime babies.
func _advance_rescues(delta: float) -> void:
	if _children.is_empty():
		return
	_rescue_clock += delta * 30.0
	var ticks := floori(_rescue_clock)
	_rescue_clock -= ticks
	if ticks == 0:
		return
	for child in _children:
		if child != _active_rescue:
			child.advance_idle_support(ticks)
	if _active_rescue != null:
		if _active_rescue.advance(_player, ticks):
			var child := _active_rescue
			_active_rescue = null
			_player.finish_rescue()
			_pause_enemies(_camera_pauses_enemies)
			var credited := _player.health > 0
			_rescue_audio.complete(_player, credited, level_key)
			if credited:
				_lifetime_babies += 1
			if child.flags & 8 and not child.parent_id.is_empty():
				receive_authored_message(child.parent_id, 6, 1)
			child_departed.emit(child, credited)
		else:
			_rescue_audio.position_lift(_active_rescue.global_position)
		return
	for child in _children:
		if child.inspect_contact(_player, ticks):
			_active_rescue = child
			_rescue_audio.begin()
			_pause_enemies(true)
			return


## Advance the exits.
func _advance_exits(delta: float) -> void:
	if _active_exit != null:
		if _active_exit.step(delta):
			var completed := _active_exit
			_active_exit = null
			exit_completed.emit(completed)
			return
		if _active_exit.counting():
			return
		_active_exit = null
		_player.cancel_exit_guidance()
	for portal in exits:
		if portal.counting():
			_active_exit = portal
			return
		if portal.start_contact(_player.global_position + Vector3.UP * 0.5,
				_lifetime_tokens, _token_event, debug_ignore_requirements):
			_active_exit = portal
			_player.guide_to(portal.guide_target())
			return
