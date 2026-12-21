extends SceneTree
## Bake the covered character changers and ordinary enemies for authored levels.

const DIRECTORY := "res://scenes/actors/"
const ADDITIONAL_CHANGERS := "res://scenes/additional_changers/"
const PROFILES := "res://generated/characters/profiles/"


## Build actor scenes from the project’s converted data.
func _initialize() -> void:
	if "--patrols" in OS.get_cmdline_user_args():
		quit(_bake_enemy_layer("patrols", "Patrols", PortEnemyPool.bake_patrols))
		return
	if "--crocodiles" in OS.get_cmdline_user_args():
		quit(_bake_enemy_layer("crocodiles", "Crocodiles", PortEnemyPool.bake_crocodiles))
		return
	if "--peacocks" in OS.get_cmdline_user_args():
		quit(_bake_enemy_layer("peacocks", "Peacocks", PortEnemyPool.bake_peacocks))
		return
	if "--armadillos" in OS.get_cmdline_user_args():
		quit(_bake_enemy_layer("armadillos", "Armadillos", PortEnemyPool.bake_armadillos))
		return
	if "--chameleons" in OS.get_cmdline_user_args():
		quit(_bake_enemy_layer("chameleons", "Chameleons", PortEnemyPool.bake_chameleons))
		return
	if "--shrimp" in OS.get_cmdline_user_args():
		quit(_bake_enemy_layer("shrimp", "Shrimp", PortEnemyPool.bake_shrimp))
		return
	if "--gronda" in OS.get_cmdline_user_args():
		quit(_bake_enemy_layer("gronda", "Gronda", PortEnemyPool.bake_gronda))
		return
	if "--foxes" in OS.get_cmdline_user_args():
		quit(_bake_enemy_layer("foxes", "Foxes", PortEnemyPool.bake_foxes))
		return
	var catalog := _read("res://generated/characters/catalog.json")
	var enemies := _read("res://generated/combat/enemies/manifest.json")
	if catalog.get("format") != "prototype.characters.v1" \
			or enemies.get("format") != "prototype.ordinary_enemy_manifest.v1":
		_stop("Generate the character and enemy catalogs before baking.")
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIRECTORY))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PROFILES))
	var profiles := _build_profiles(catalog.profiles)
	if profiles.size() != 6:
		_stop("The complete standard character roster must be available.")
		return
	var models: Dictionary[String, PackedScene] = {}
	for name in ["shell", "frame", "expansion"]:
		var mesh := load(catalog[name]) as PackedScene
		if mesh == null:
			_stop("Unavailable changer component: " + name)
			return
		models[name] = mesh
	var enemy_levels: Array[String] = []
	for entry: Dictionary in enemies.maps:
		enemy_levels.append(str(entry.key))
	for key: String in catalog.levels:
		var result := _build_level(key, catalog, models, profiles, key in enemy_levels)
		if result != OK:
			_stop("Cannot bake actors for %s: %s" % [key, error_string(result)])
			return
	if not catalog.get("special", {}).is_empty():
		var variants := _build_variants(profiles)
		if variants.is_empty():
			_stop("Cannot build the source variant profiles.")
			return
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ADDITIONAL_CHANGERS))
		for key: String in catalog.special:
			var result := _bake_additional_changers(key, catalog, models, variants)
			if result != OK:
				_stop("Cannot bake additional changers for %s: %s" % [key, error_string(result)])
				return
	quit()


## Bake enemy layer. Release owned nodes and write generated resources.
func _bake_enemy_layer(folder: String, label: String, bake: Callable) -> int:
	var catalog := _read("res://generated/combat/%s/manifest.json" % folder)
	if catalog.get("maps", []).is_empty():
		return 1
	var directory := "res://scenes/%s/" % folder
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	for entry: Dictionary in catalog.maps:
		var key := StringName(entry.key)
		var path := directory + String(key) + ".tscn"
		if FileAccess.file_exists(path):
			continue
		var layer := Node3D.new()
		layer.name = label
		var pool := bake.call(layer, key) as PortEnemyPool
		if pool == null:
			layer.free()
			return 1
		var scene := PackedScene.new()
		var result := scene.pack(layer)
		layer.free()
		if result != OK or ResourceSaver.save(scene, path) != OK:
			return 1
		print("%s: %d authored %s" % [key, int(entry.actors), folder])
	return 0


## Build profiles. Return [code][][/code] when [code]profile == null or profile.character_index !=
## result.size()[/code].
func _build_profiles(rows: Array) -> Array[PortCharacterProfile]:
	var result: Array[PortCharacterProfile] = []
	for row: Dictionary in rows:
		var path := PROFILES + "%d.tres" % int(row.id)
		var profile: PortCharacterProfile
		if FileAccess.file_exists(path):
			profile = load(path) as PortCharacterProfile
		else:
			profile = PortCharacterProfile.new()
			profile.character_index = int(row.id) as PortCharacterProfile.Character
			profile.model = load(row.actor) as PackedScene
			profile.portrait = load(row.portrait) as PackedScene
			profile.radius = float(row.radius)
			profile.maximum_speed = float(row.speed)
			if profile.character_index == PortCharacterProfile.Character.BUNGALOW:
				# Bungalow's fast clip advances by the native maximum speed per tick.
				profile.run_animation_rate = profile.maximum_speed / 30.0
			profile.death_animation = StringName(row.death_clip)
			profile.death_rate = float(row.death_rate)
			profile.climb_bounds_bottom = float(row.climb_bounds_bottom)
			profile.climb_animation = StringName(row.climb.clip)
			profile.climb_rate = float(row.climb.rate)
			profile.ledge_animation = StringName(row.ledge.clip)
			profile.ledge_rate = float(row.ledge.rate)
			profile.glide_animation = StringName(row.glide.clip)
			profile.glide_rate = float(row.glide.rate)
			for side: String in row.climb_side:
				profile.climb_side_animations.append(StringName(side))
			if profile.model == null or profile.portrait == null or ResourceSaver.save(profile, path) != OK:
				return []
			profile.take_over_path(path)
		if profile == null or profile.character_index != result.size():
			return []
		if profile.damage_bounds.is_empty() and row.has("damage_bounds"):
			profile.damage_bounds = PackedFloat32Array(row.damage_bounds)
			if ResourceSaver.save(profile, path) != OK:
				return []
		result.append(profile)
	return result


## Build variants. Return [code]{}[/code] when [code]int(data.get("variant", -1)) != variant or
## data.players.size() != standard.size()[/code].
func _build_variants(standard: Array[PortCharacterProfile]) -> Dictionary:
	var rosters := {PortCharacterProfile.ModelVariant.STANDARD: standard}
	for variant in [PortCharacterProfile.ModelVariant.TEMPLE, PortCharacterProfile.ModelVariant.SPACESUIT]:
		var assets := "res://generated/player/variants/%d/" % variant
		var data := _read(assets + "manifest.json")
		if int(data.get("variant", -1)) != variant or data.players.size() != standard.size():
			return {}
		var directory := PROFILES + "variant_%d/" % variant
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
		var roster: Array[PortCharacterProfile] = []
		for row: Dictionary in data.players:
			var index := int(row.character_index)
			if index != roster.size():
				return {}
			var path := directory + "%d.tres" % index
			var profile := load(path) as PortCharacterProfile if FileAccess.file_exists(path) else null
			if profile == null:
				profile = standard[index].duplicate() as PortCharacterProfile
				profile.variant = variant as PortCharacterProfile.ModelVariant
				profile.model = load(assets + String(row.path)) as PackedScene
				if profile.model == null or ResourceSaver.save(profile, path) != OK:
					return {}
				profile.take_over_path(path)
			if profile.damage_bounds.is_empty() and not standard[index].damage_bounds.is_empty():
				profile.damage_bounds = standard[index].damage_bounds
				if ResourceSaver.save(profile, path) != OK:
					return {}
			roster.append(profile)
		rosters[variant] = roster
	return rosters


## Bake additional changers. Release owned nodes and write generated resources.
func _bake_additional_changers(key: String, catalog: Dictionary, models: Dictionary[String, PackedScene],
		variants: Dictionary) -> Error:
	var path := ADDITIONAL_CHANGERS + key + ".tscn"
	if FileAccess.file_exists(path):
		return OK
	var root := Node3D.new()
	root.name = "AdditionalChangers"
	for record: Dictionary in catalog.special[key]:
		var profile: PortCharacterProfile = variants[int(record.variant)][int(record.target)]
		_add_changer(root, root, record, profile, models, catalog.rotation_per_unit)
	var packed := PackedScene.new()
	var result := packed.pack(root)
	root.free()
	if result == OK:
		result = ResourceSaver.save(packed, path)
	if result == OK:
		print("%s: %d additional changers" % [key, catalog.special[key].size()])
	return result


## Add a changer. Update name, source ID, and source parent ID.
func _add_changer(root: Node3D, parent: Node3D, record: Dictionary, profile: PortCharacterProfile,
		models: Dictionary[String, PackedScene], angles: Array) -> void:
	var actor := PortCharacterChanger.new()
	actor.name = "Change_" + str(record.id)
	actor.source_id = StringName(record.id)
	if record.get("parent") != null:
		actor.source_parent_id = StringName(record.parent)
		actor.notify_parent = not bool(int(record.flags) & 4)
	actor.target = profile
	actor.transform = _matrix(record.matrix)
	actor.immediate = bool(int(record.flags) & 0x20)
	actor.rotation_per_unit = Vector3(angles[0], angles[1], angles[2])
	_add(root, parent, actor)
	if actor.immediate:
		return
	var face := Node3D.new()
	face.name = "Face"
	face.position.y = -1.0
	_add(root, actor, face)
	_add_model(root, face, actor.target.portrait, "Portrait")
	_add_model(root, face, models.frame, "Frame")
	_add_model(root, actor, models.shell, "Shell")
	_add_model(root, actor, models.expansion, "Expansion")


## Build level. Release owned nodes and write generated resources.
func _build_level(key: String, catalog: Dictionary, models: Dictionary[String, PackedScene],
		profiles: Array[PortCharacterProfile], with_enemies: bool) -> Error:
	var output := DIRECTORY + key + ".tscn"
	if FileAccess.file_exists(output):
		return OK
	var layer := Node3D.new()
	layer.name = "GameplayActors"
	var placements: Array = catalog.levels[key]
	if not placements.is_empty():
		var changers := Node3D.new()
		changers.name = "Changers"
		_add(layer, layer, changers)
		for record: Dictionary in placements:
			_add_changer(layer, changers, record, profiles[int(record.target)], models, catalog.rotation_per_unit)
	if key == "homew_l1" and PortTrainingTargetPool.bake(layer, &"homew_l1") == null:
		layer.free()
		return ERR_FILE_MISSING_DEPENDENCIES
	var count := 0
	if with_enemies:
		var pool := PortEnemyPool.bake(layer, StringName(key))
		if pool == null:
			layer.free()
			return ERR_FILE_MISSING_DEPENDENCIES
		count = pool.get_child_count()
	var packed := PackedScene.new()
	var result := packed.pack(layer)
	layer.free()
	if result == OK:
		result = ResourceSaver.save(packed, output)
	if result == OK:
		print("%s: %d changers and %d ordinary enemies" % [key, placements.size(), count])
	return result


## Add a model.
func _add_model(layer: Node, parent: Node, scene: PackedScene, name: String) -> void:
	var model := scene.instantiate()
	model.name = name
	_add(layer, parent, model)


## Perform the add step for the build actor scenes.
func _add(layer: Node, parent: Node, child: Node) -> void:
	parent.add_child(child)
	child.owner = layer


## Decode the authored matrix into a Godot transform.
func _matrix(m: Array) -> Transform3D:
	return Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
		Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))


## Read the path from the requested path.
func _read(path: String) -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	return value if value is Dictionary else {}


## Stop the build actor scenes.
func _stop(message: String) -> void:
	push_error(message)
	quit(1)
