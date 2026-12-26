extends "res://tools/build_machinery.gd"
## Bake the confirmed source-specific section owners from the validated level export.

const CustomSection := preload("res://scripts/machinery/source_section.gd")
const MUSEUM_PATHS := {21: 0x1a43, 22: 0xec19, 243: 0xce90, 265: 0x1a43}
const MUSEUM := {
	86: 0x6cc5, 87: 0x6cc5, 127: 0x2e56, 128: 0xe890, 387: 0x6cc5, 388: 0x6cc5, 389: 0x6cc5,
	390: 0x461b, 391: 0x461b, 393: 0x6cc5, 394: 0x6cc5, 395: 0x6cc5,
	396: 0x6cc5, 397: 0x6cc5, 398: 0x6cc5, 421: 0x461b, 455: 0x6fe9
}
const DAM := {
	25: 0x2e56, 50: 0x6cc5, 53: 0x6cc5, 54: 0x6cc5, 55: 0x6cc5,
	56: 0x6cc5, 57: 0x6cc5, 60: 0x6cc5, 61: 0x6cc5, 75: 0x6cc5, 85: 0x5628
}
const VAB := {
	77: 0x616c, 78: 0x616c, 79: 0x616c, 392: 0xf82e, 414: 0x616c, 415: 0x616c,
	416: 0x616c, 417: 0x616c, 418: 0x616c, 473: 0xf82e, 475: 0x616c
}
const CONTACT_RADII := {
	&"space_l1": {
		77: 14.447731971740723, 78: 14.281356811523438, 79: 14.168354034423828,
		392: 4.545095443725586, 414: 11.683850288391113, 415: 11.858027458190918,
		416: 12.065887451171875, 417: 10.666687965393066, 418: 10.666687965393066,
		473: 3.5854156017303467, 475: 11.858027458190918
	},
	&"dam_l1": {237: 10.404326438903809, 238: 10.404326438903809},
	&"angkr_l1": {361: 5.733701229095459},
}
const VLF := {23: 0xe890, 26: 0xe890, 28: 0xe890, 32: 0x6fe9, 104: 0x2e56,
	470: 0x56e4, 479: 0x0d01, 480: 0x0d01}
const MEER := {36: 0xe890, 37: 0xe890, 61: 0x5d70, 62: 0x5d70, 63: 0x5d70, 64: 0x5d70,
	91: 0x40a1, 92: 0x40a1}
const DINO := {327: 0x2e56, 329: 0x2e56, 330: 0x2e56}
const JUNGLE := {175: 0x56e4, 176: 0xd270, 177: 0xd270, 178: 0xd270, 179: 0xd270,
	361: 0xf82e, 432: 0x40a1, 433: 0x40a1}
const DINO_UPSTAIRS := {
	30: 0x56e4, 31: 0x0d01, 32: 0x0d01, 158: 0x6cc5, 289: 0x6cc5, 290: 0x6cc5,
	291: 0x6cc5, 292: 0xbf19, 293: 0x6cc5, 294: 0x6cc5, 295: 0x6cc5,
}
const RUMPUS := {
	177: 0x2e56, 182: 0x2e56, 183: 0x2e56, 354: 0x2e56, 357: 0x2e56, 509: 0x2e56, 510: 0x2e56,
	552: 0xa8c9, 553: 0xa8c9, 557: 0xa8c9, 558: 0xa8c9, 563: 0xa8c9, 564: 0xa8c9,
}
const HMS := {
	32: 0x6cc5, 35: 0x6cc5, 58: 0x6cc5, 61: 0x6cc5, 84: 0x6cc5, 87: 0x6cc5,
	137: 0xe890, 138: 0xe890, 308: 0x6cc5, 309: 0x6cc5, 312: 0x6cc5, 313: 0x6cc5,
	322: 0x6cc5, 323: 0x6cc5, 326: 0x6cc5, 327: 0x6cc5, 336: 0x6cc5, 337: 0x6cc5,
	340: 0x6cc5, 341: 0x6cc5,
}
const HMS_COMMON := {
	34: 0xf11a, 41: 0x18d9, 49: 0x18d9, 60: 0xf11a, 67: 0x18d9, 75: 0x18d9,
	86: 0xf11a, 93: 0x18d9, 101: 0x18d9, 115: 0xf11a, 150: 0x18d9, 151: 0x18d9,
	152: 0x18d9, 304: 0x18d9, 319: 0x18d9, 333: 0x18d9, 356: 0xf11a,
}
const V100 := {7: 0x6cc5, 10: 0x6cc5, 12: 0x6cc5, 13: 0x6cc5}
const COMPOUND := {103: 0x2e56, 104: 0x2e56, 105: 0xe890, 107: 0x2e56, 108: 0xe890,
	215: 0x2e56, 216: 0x2e56, 237: 0x616c, 238: 0x616c, 480: 0x0d01}
const COMPOUND_BURSTS := {268: 0x6fe9, 269: 0x6fe9, 270: 0x6fe9, 271: 0x6fe9}
const BAD_PLACE := {
	218: 0x6cc5, 219: 0x6cc5, 231: 0x6cc5, 232: 0x6cc5, 252: 0x6cc5, 253: 0x6cc5,
	254: 0x6cc5, 255: 0x6cc5, 290: 0x6cc5, 291: 0x6cc5, 292: 0x6cc5, 295: 0x6cc5,
	296: 0x6cc5, 297: 0x6cc5, 301: 0x6cc5, 302: 0x6cc5, 619: 0x6cc5, 620: 0x6cc5,
	621: 0x6cc5, 622: 0x6cc5, 623: 0x6cc5, 624: 0x6cc5, 690: 0x6cc5, 691: 0x6cc5,
	692: 0x6cc5, 693: 0x6cc5,
}
const LOWER_EAST_TANK := {330: 0x0d01, 393: 0x6cc5, 407: 0x6cc5, 446: 0x6cc5}
const LOWER_EAST_SECTIONS := {
	67: 0xec19, 77: 0xec19, 78: 0xec19, 254: 0xec19, 255: 0xec19, 256: 0xec19,
	258: 0xec19, 259: 0xec19, 260: 0xec19, 269: 0xec19, 293: 0xec19, 294: 0xec19,
	318: 0xec19, 320: 0xec19, 323: 0xec19, 326: 0xec19, 327: 0xec19, 328: 0xec19, 329: 0xec19,
	324: 0x18d9, 375: 0x832f, 487: 0x18d9, 789: 0xf11a,
}
const SARGE_BARRIERS := {&"dam_hb": {176: 0x88e1}, &"angkr_hb": {141: 0x88e1}}
const VALLEY := {27: 0x6fe9, 453: 0x40a1, 454: 0x40a1, 703: 0x6fe9, 704: 0x6fe9,
	705: 0x6fe9, 706: 0x6fe9, 707: 0x6fe9, 708: 0x6fe9}
const ISLAND := {413: 0x88e4, 429: 0x6cc5, 430: 0x6cc5, 433: 0x6cc5,
	436: 0x6cc5, 437: 0x6cc5, 850: 0x5628, 853: 0x5628}
const ISLAND_COMMON := {411: 0xf11a, 417: 0x18d9, 422: 0x18d9, 423: 0x18d9, 424: 0x18d9,
	465: 0x18d9, 531: 0x832f, 567: 0x832f, 658: 0x18d9, 661: 0x18d9, 663: 0x18d9,
	708: 0x832f, 849: 0x832f, 852: 0x832f}
const CUSTOM := {
	&"dam_l1": COMPOUND, &"dam_l2": VALLEY,
	&"newyk_l3": MUSEUM, &"dam_l3": DAM, &"space_l1": VAB,
	&"space_l2": VLF, &"space_l3": MEER, &"dino_l1": DINO, &"dino_l2": DINO_UPSTAIRS,
	&"angkr_l1": JUNGLE, &"angkr_l3": BAD_PLACE, &"newyk_l2": LOWER_EAST_TANK,
	&"dino_l3": RUMPUS, &"final_l1": HMS, &"final_l2": V100, &"final_l3": ISLAND, &"final_hb": {},
}
const COMMON := {
	&"final_hb": {32: 0x832f},
	&"dam_l1": {257: 0x18d9, 422: 0xf11a, 456: 0xf11a, 536: 0xf11a, 537: 0xf11a,
		538: 0xf11a, 539: 0xf11a, 540: 0xf11a},
	&"final_l3": ISLAND_COMMON,
	&"final_l1": HMS_COMMON,
	&"newyk_l3": {399: 0x18d9, 402: 0xf11a},
	&"dam_l3": {76: 0x18d9, 82: 0xf11a},
	&"angkr_l1": {163: 0xf11a},
	&"angkr_l3": {631: 0x18d9, 632: 0x18d9, 633: 0x18d9},
	&"newyk_l2": LOWER_EAST_SECTIONS,
	&"dino_l1": {125: 0xf11a, 223: 0x18d9, 334: 0xf11a, 335: 0xf11a, 337: 0xf11a},
	&"dino_l2": {22: 0xf11a, 23: 0xf11a, 269: 0xf11a, 277: 0xf11a, 285: 0xf11a, 315: 0x18d9, 370: 0x18d9},
	&"dino_l3": {169: 0xf11a, 170: 0xf11a, 333: 0xf11a, 334: 0xf11a, 335: 0xf11a, 565: 0xf11a},
}
const WORLD_QUACK_POSTER := {816: 0x18d9}
const VEHICLE_PARTS_DIRECTORY := "res://scenes/vehicle_parts/"
# Missing chassis owners and attachments identified by the campaign's source parent links.
const VEHICLE_PARTS := {
	# APOS217 is a scripted transform. Its first parameter selects SCPT20,
	# not geometry 20, which belongs to the stationary target APOS113.
	&"angkr_l3": {220: 0x0d01, 225: 0x0d01, 303: 0x0d01, 304: 0x0d01},
	&"dam_l2": {117: 0xe4cc, 123: 0xf11a, 526: 0x0d01, 527: 0x0d01, 528: 0x0d01, 529: 0x0d01},
	&"space_l1": {623: 0x56e4, 624: 0xd270, 625: 0xd270, 626: 0xd270, 627: 0xd270,
		628: 0xd270, 629: 0xd270, 633: 0xd890, 638: 0x461b, 639: 0x461b, 640: 0x461b,
		641: 0x461b, 884: 0x0d01, 885: 0x0d01},
	&"space_l2": {502: 0x0d01, 503: 0x0d01},
	&"space_l3": {2: 0x88e4},
}


## Build source sections from the project’s converted data.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if "--vehicle-parts" in args:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(VEHICLE_PARTS_DIRECTORY))
		for key: StringName in VEHICLE_PARTS:
			var parts: Dictionary = VEHICLE_PARTS[key]
			var source_parts := parts.duplicate()
			var standard_parts := {}
			for index: int in parts:
				if parts[index] in [0xe4cc, 0xf11a]:
					standard_parts[index] = source_parts[index]
					source_parts.erase(index)
			var result := _bake_source_sections(key, source_parts, standard_parts, true)
			if result != OK:
				push_error("Cannot bake vehicle parts for %s: %s" % [key, error_string(result)])
				quit(1)
				return
		quit()
		return
	if "--append-museum-paths" in args:
		var installed := _bake_source_sections(&"newyk_l3", {86: 0x6cc5, 87: 0x6cc5}, MUSEUM_PATHS)
		quit(0 if installed == OK else 1)
		return
	if args == PackedStringArray(["--append-compound-bursts"]):
		var installed := _bake_source_sections(&"dam_l1", COMPOUND_BURSTS)
		quit(0 if installed == OK else 1)
		return
	if args == PackedStringArray(["--append-world-quack-poster"]):
		var installed := _bake_source_sections(&"newyk_l1", {}, WORLD_QUACK_POSTER)
		quit(0 if installed == OK else 1)
		return
	if args == PackedStringArray(["--append-lower-east"]):
		var installed := _bake_source_sections(&"newyk_l2", LOWER_EAST_TANK, LOWER_EAST_SECTIONS)
		quit(0 if installed == OK else 1)
		return
	if args.size() == 2 and args[0] == "--append-sarge-barrier" and SARGE_BARRIERS.has(StringName(args[1])):
		var installed := _bake_source_sections(StringName(args[1]), {}, SARGE_BARRIERS[StringName(args[1])])
		quit(0 if installed == OK else 1)
		return
	var key := StringName(args[0]) if args.size() == 1 else &""
	if not CUSTOM.has(key):
		push_error("Pass a supported level key: %s" % str(CUSTOM.keys()))
		quit(2)
		return
	var result := _bake_source_sections(key)
	if result != OK:
		push_error("Cannot bake editable source sections for %s: %s" % [key, error_string(result)])
	quit(0 if result == OK else 1)


## Bake source sections. Return [code]ERR_ALREADY_EXISTS[/code] when
## [code]FileAccess.file_exists(output) and not append_owners[/code].
func _bake_source_sections(key: StringName, appended_custom: Variant = null,
		appended_common: Dictionary = {}, vehicle_layer := false) -> Error:
	var append_owners := appended_custom != null and not vehicle_layer
	var folder := "contact_machinery" if key == &"final_hb" else "machinery"
	var output := "res://scenes/%s/%s.tscn" % [folder, key]
	if vehicle_layer:
		output = VEHICLE_PARTS_DIRECTORY + String(key) + ".tscn"
	if FileAccess.file_exists(output) and not append_owners:
		return ERR_ALREADY_EXISTS
	if append_owners and not FileAccess.file_exists(output):
		return ERR_FILE_NOT_FOUND
	var directory := "res://generated/%s/" % key
	var scene: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(directory + "scene.json"))
	var graph: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(directory + "level.gltf"))
	var collision: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(directory + "collision.json"))
	if scene.level_key != key or scene.source.sha256 != collision.source_sha256:
		return ERR_FILE_CORRUPT
	var visuals: Dictionary = {}
	var shapes: Dictionary = {}
	for node in graph.nodes:
		if node.get("extras", {}).get("dynamic", false):
			visuals[node.name] = _matrix(node.matrix)
	for section in collision.sections:
		if section.dynamic:
			shapes[section.id] = section
	var root_node := Node3D.new()
	root_node.name = "VehicleParts" if vehicle_layer else "Machinery"
	var custom: Dictionary = CUSTOM.get(key, {})
	var common: Dictionary = COMMON.get(key, {})
	if key == &"newyk_l3" and not append_owners:
		common = common.merged(MUSEUM_PATHS)
	if vehicle_layer:
		custom = appended_custom
		common = appended_common
	if append_owners:
		root_node.free()
		root_node = (load(output) as PackedScene).instantiate()
		custom = appended_custom
		common = appended_common
	var added := 0
	for index in custom.keys() + common.keys():
		var actor: Dictionary = scene.placements[index]
		var type: int = custom.get(index, common.get(index))
		var source_id := "dynamic_%04d" % int(actor.parameters[0])
		if int(actor.actor_type) != type or not visuals.has(source_id):
			root_node.free()
			return ERR_FILE_CORRUPT
		if root_node.has_node(NodePath("Section_" + str(actor.id))):
			continue
		var motion: PortSectionMotion
		if custom.has(index):
			var variant: Variant = CustomSection.new() if not vehicle_layer or type not in [0xd270, 0xd890] else PortSectionMotion.new()
			if type in [CustomSection.PUSH_SLIDER, CustomSection.PUSH_HINGE]:
				variant.contact_radius = CONTACT_RADII.get(key, {}).get(index, 0.0)
			motion = variant
			motion.name = "Section_" + str(actor.id)
			motion.placement_id = StringName(actor.id)
			motion.geometry_section = NodePath(source_id)
			motion.transform = _matrix(actor.matrix)
			motion.section_offset = motion.transform.affine_inverse() * Transform3D(visuals[source_id])
			motion.sync_to_physics = false
			motion.collision_layer = 0
			motion.collision_mask = 0
			var follows := type != CustomSection.EXHIBIT
			if type == CustomSection.PUSH_HINGE:
				follows = bool(int(actor.flags) & 32)
			elif type == CustomSection.PUSH_SLIDER:
				follows = bool(int(actor.flags) & 1)
			if actor.parent != null and follows:
				motion.follow_parent_id = StringName(actor.parent_key)
			if vehicle_layer and type in [0xd270, 0xd890]:
				motion.motion = PortSectionMotion.Motion.FOLLOW
				motion.accepts_script_commands = false
		else:
			motion = _create_motion(actor, source_id, visuals[source_id], false, true)
			if key == &"newyk_l3" and index == 243:
				motion.motion = PortSectionMotion.Motion.SCRIPTED_PUSH
				motion.city_mechanism = true
				motion.mechanism_flags = actor.flags
				motion.source_motion_parameters = PackedInt32Array(actor.parameters)
		root_node.add_child(motion)
		motion.owner = root_node
		added += 1
		if shapes.has(source_id):
			_add_collision(root_node, motion, shapes[source_id], true, key)
		if type == CustomSection.EXHIBIT:
			# Its damage owner forces render/query admission even with authored section flags 0x50.
			motion.show()
	if added == 0:
		root_node.free()
		return OK
	var packed := PackedScene.new()
	var result := packed.pack(root_node)
	root_node.free()
	if result == OK:
		result = ResourceSaver.save(packed, output)
	if result == OK:
		print("%s: added %d editable source-specific owners" % [key, added])
	return result
