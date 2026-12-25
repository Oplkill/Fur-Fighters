extends "res://scripts/cinematics/homew_sky.gd"
## Runtime level sky assembled from the original levels.txt and imported skys-*.glb layers.

const LEVEL_SETTINGS := "res://levels.txt"
const MODELS := "res://generated/models/"

static var _records: Dictionary = {}
var _clock := 0.0


## Attach the authored sky layers for a campaign or arena key.
static func bind(host: Node3D, key: StringName) -> Node3D:
	_read_settings()
	var record: Dictionary = _records.get(String(key).to_lower(), {})
	if record.is_empty():
		return null
	var sky := new()
	sky.name = "SourceSky"
	sky.separate_views = true
	sky.fog_color = _color(record.get("fog colour", "0,0,0"))
	sky.fog_density = float(record.get("fog density", 0.5))
	sky.rotation_per_tick = _vector(record.get("sky rotation", "0,0,0"))
	sky.rotating_layer = -1
	host.add_child(sky)
	for field in ["sky2", "sky", "sky3"]:
		var source := String(record.get(field, "")).get_basename().to_lower()
		if source.is_empty():
			continue
		var path := MODELS + "skys-%s/skys-%s.glb" % [source, source]
		if not ResourceLoader.exists(path, "PackedScene"):
			continue
		var layer := (load(path) as PackedScene).instantiate() as Node3D
		if field == "sky":
			sky.rotating_layer = sky.get_child_count()
		sky.add_child(layer)
	sky.configure()
	return sky


## Advance source rotation at the original 30 Hz cadence.
func _physics_process(delta: float) -> void:
	_clock += delta * 30.0
	var ticks := floori(_clock)
	_clock -= ticks
	for index in ticks:
		advance()


## Parse the original section-based settings once.
static func _read_settings() -> void:
	if not _records.is_empty():
		return
	var current := &""
	for source in FileAccess.get_file_as_string(LEVEL_SETTINGS).split("\n"):
		var line := source.strip_edges()
		if line.is_empty() or line.begins_with("//"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			current = StringName(line.substr(1, line.length() - 2).to_lower())
			_records[String(current)] = {}
			continue
		var separator := line.find("=")
		if not current.is_empty() and separator > 0:
			var field := line.left(separator).strip_edges().to_lower()
			var value := line.substr(separator + 1).strip_edges().trim_prefix("\"").trim_suffix("\"")
			_records[String(current)][field] = value


## Convert an original byte RGB triplet.
static func _color(value: String) -> Color:
	var components := value.split_floats(",")
	return Color(components[0] / 255.0, components[1] / 255.0, components[2] / 255.0) \
		if components.size() == 3 else Color.BLACK


## Convert a rotation triplet in source units.
static func _vector(value: String) -> Vector3:
	var components := value.split_floats(",")
	return Vector3(components[0], components[1], components[2]) if components.size() == 3 else Vector3.ZERO
