extends PortArenaMap
## Safe primitive-map builder. All code/materials/models are owned by the port.
const Pool := preload("res://scripts/pickups/equipment_pool.gd")
var _materials: Dictionary = {}
var _mesh_cache: Dictionary = {}
static var _pickup_templates: Dictionary = {}


static func vector(values: Array) -> Vector3:
	return Vector3(float(values[0]), float(values[1]), float(values[2]))


static func create(entry: Dictionary, include_equipment := true) -> PortArenaMap:
	var arena := new()
	arena.name = String(entry.id)
	arena.arena_key = entry.id
	arena.arena_title = entry.manifest.title
	for key in entry.geometry.palette:
		var material := StandardMaterial3D.new()
		material.albedo_color = Color.html(entry.geometry.palette[key])
		material.roughness = 0.82
		if key in ["floor", "cream", "roof", "asphalt", "wood"]:
			var image := Image.create(32, 32, false, Image.FORMAT_RGB8)
			for y in 32:
				for x in 32:
					var shade := 1.0
					if key == "asphalt":
						shade = 0.88 + float((x * 13 + y * 7) % 7) * 0.02
					elif key == "wood":
						shade = 0.78 if y % 8 == 0 else 0.93 + float(x % 5) * 0.015
					else:
						shade = 0.82 if x % 16 == 0 or y % 16 == 0 else 0.96 if (x < 16) != (y < 16) else 1.0
					image.set_pixel(x, y, Color(shade, shade, shade))
			material.albedo_texture = ImageTexture.create_from_image(image)
			material.uv1_triplanar = true
			material.uv1_world_triplanar = true
			material.uv1_scale = Vector3.ONE * (0.25 if key != "asphalt" else 1.0)
		arena._materials[key] = material
	var geometry := Node3D.new()
	geometry.name = "Geometry"
	arena.add_child(geometry)
	for part: Dictionary in entry.geometry.parts:
		arena._part(geometry, part)
	var starts := Node3D.new()
	starts.name = "Spawns"
	arena.add_child(starts)
	for row: Dictionary in entry.gameplay.spawns:
		var marker := Marker3D.new()
		marker.name = "Start_%02d" % arena.spawns.size()
		marker.position = vector(row.at)
		marker.rotation.y = deg_to_rad(float(row.get("yaw", 0)))
		starts.add_child(marker)
		arena.spawns.append(marker)
	for point in entry.gameplay.bases:
		arena.ctf_bases.append(vector(point))
	if include_equipment:
		arena._equipment(entry.gameplay.pickups)
	arena._environment()
	arena._kill_plane(float(entry.gameplay.get("kill_y", -32)))
	return arena


func _ready() -> void:
	# No source APOS/SCPT, recovered sky/texture table or original-map special cases.
	set_physics_process(false)


func _part(parent: Node3D, part: Dictionary) -> void:
	var node := Node3D.new()
	node.name = String(part.get("name", part.kind))
	node.position = vector(part.at)
	node.rotation_degrees = vector(part.get("rotation", [0, 0, 0]))
	parent.add_child(node)
	var material: StandardMaterial3D = _materials[part.material]
	if part.kind == "light":
		var light := OmniLight3D.new()
		light.light_color = material.albedo_color
		light.light_energy = float(part.get("energy", 1))
		light.omni_range = float(part.get("range", 12))
		light.omni_attenuation = 1.6
		node.add_child(light)
		return
	if part.kind == "label":
		var label := Label3D.new()
		label.text = part.text
		label.font_size = 64
		label.pixel_size = 0.022
		label.modulate = material.albedo_color
		label.outline_size = 8
		node.add_child(label)
		return
	var size := vector(part.size)
	if part.kind == "stairs":
		_stairs(node, size, material)
		return
	var cache_key := "%s:%s:%s" % [part.kind, size, part.material]
	var mesh: Mesh = _mesh_cache.get(cache_key)
	if mesh == null:
		if part.kind == "box":
			var box := BoxMesh.new()
			box.size = size
			mesh = box
		elif part.kind == "cylinder":
			var cylinder := CylinderMesh.new()
			cylinder.top_radius = size.x * 0.5
			cylinder.bottom_radius = size.x * 0.5
			cylinder.height = size.y
			cylinder.radial_segments = 12
			mesh = cylinder
		else:
			var sphere := SphereMesh.new()
			sphere.radius = size.x * 0.5
			sphere.height = maxf(size.y, size.x)
			sphere.radial_segments = 12
			sphere.rings = 6
			mesh = sphere
		_mesh_cache[cache_key] = mesh
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	visual.material_override = material
	node.add_child(visual)
	if part.get("collision", true):
		var shape := BoxShape3D.new()
		shape.size = size
		_body(node, shape)


func _body(parent: Node3D, shape: Shape3D) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1 | 2 | 8
	body.collision_mask = 0
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	parent.add_child(body)


func _stairs(parent: Node3D, size: Vector3, material: Material) -> void:
	var count := ceili(size.y / 0.28)
	for index in count:
		var height := size.y * float(index + 1) / count
		var mesh := BoxMesh.new()
		mesh.size = Vector3(size.x, height, size.z / count)
		var visual := MeshInstance3D.new()
		visual.mesh = mesh
		visual.material_override = material
		visual.position = Vector3(0, height * 0.5, (index + 0.5) * size.z / count)
		parent.add_child(visual)
	var a := Vector3(-size.x * 0.5, 0, 0)
	var b := Vector3(size.x * 0.5, 0, 0)
	var c := Vector3(-size.x * 0.5, size.y, size.z)
	var d := Vector3(size.x * 0.5, size.y, size.z)
	var e := Vector3(-size.x * 0.5, 0, size.z)
	var f := Vector3(size.x * 0.5, 0, size.z)
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(PackedVector3Array([a,c,b, b,c,d, a,b,e, b,f,e,
		c,e,d, d,e,f, a,e,c, b,d,f]))
	shape.backface_collision = true
	_body(parent, shape)


func _equipment(rows: Array) -> void:
	if _pickup_templates.is_empty():
		for key in ["homew_dm", "newyk_dm", "final_dm"]:
			var record: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://generated/pickups/%s.json" % key))
			for row in record.items:
				if not _pickup_templates.has(int(row.pickup_id)):
					_pickup_templates[int(row.pickup_id)] = row
	var equipment := Node3D.new()
	equipment.name = "ArenaEquipment"
	add_child(equipment)
	var pool := PortEquipmentPool.new()
	pool.name = "Equipment"
	pool.level_key = arena_key
	equipment.add_child(pool)
	for index in rows.size():
		var row: Dictionary = rows[index]
		if not _pickup_templates.has(int(row.type)):
			continue
		var record: Dictionary = _pickup_templates[int(row.type)].duplicate(true)
		record.source_id = "addon_item_%03d" % index
		record.pool_ordinal = index
		record.position = row.at
		record.authored_position = row.at
		record.flags = 7
		Pool.add_record(self, pool, record, false)


func _environment() -> void:
	var world := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var atmosphere := ProceduralSkyMaterial.new()
	atmosphere.sky_top_color = Color("#477faa")
	atmosphere.sky_horizon_color = Color("#d6e5e9")
	atmosphere.ground_bottom_color = Color("#6a7c7c")
	atmosphere.ground_horizon_color = Color("#d6e5e9")
	sky.sky_material = atmosphere
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#d9e7ef")
	environment.ambient_light_energy = 0.35
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	world.environment = environment
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -32, 0)
	sun.light_color = Color("#fff1d2")
	sun.light_energy = 0.78
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 230
	add_child(sun)


func _kill_plane(height: float) -> void:
	var area := Area3D.new()
	area.collision_layer = 0
	area.collision_mask = 4 # Only authoritative bodies; client aim replicas omit this bit.
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(16384, 64, 16384)
	shape.shape = box
	area.position.y = height - 32
	area.add_child(shape)
	area.body_entered.connect(func(body: Node3D) -> void:
		if body is PortCampaignPlayer and body.health > 0:
			var packet := PortDamagePacket.new()
			packet.kind = PortDamagePacket.Kind.TERRAIN
			packet.category = 0x16
			packet.amount = 10000
			packet.position = body.global_position
			body.receive_damage(packet))
	add_child(area)
