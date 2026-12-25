@tool
extends RefCounted
## Named gameplay motions and confirmed source clips for each playable model.

const ClipName := preload("res://scripts/animation_clip.gd")

## Shared named Godot tracks. Source indices differ between characters.
enum Motion { IDLE, WALK, RUN, WALK_BACKWARD, STRAFE_LEFT, STRAFE_RIGHT, JUMP, FALL }

## Animation slots in the legacy profile arrays.
enum WaterSlot { SURFACE, TREAD, DIVE, UNDERWATER_IDLE }
enum DigSlot { ENTER, EXIT }
enum ClimbSide { LEFT, RIGHT }

## Confirmed animation roles for the Roofus source skeleton.
enum Roofus {
	WALK = 0,
	CLIMB = 1,
	IDLE = 2,
	IDLE_VARIANT_ONE = 3,
	VLF_LAUNCH_SEAT = 4,
	JUMP = 5,
	TREAD_WATER = 6,
	CLIMB_OVER_LEDGE = 7,
	FALL = 8,
	HIT_REACTION = 9,
	RUN = 10,
	STRAFE_LEFT = 11,
	STRAFE_RIGHT = 12,
	WALK_BACKWARD = 13,
	DEATH = 14,
	SWIM_SURFACE = 15,
	PICK_UP_QUEST_ITEM = 16,
	DIG_ENTER = 17,
	DIG_EXIT = 18,
	WEAPON_HOLD = 19,
	RESCUE_CHILD = 21,
	MELEE_ATTACK = 22,
	IDLE_VARIANT_TWO = 23,
	USE_QUEST_ITEM = 25,
}

## Confirmed animation roles for the Juliette source skeleton.
enum Juliette {
	RUN = 0,
	WALK = 1,
	DEATH = 2,
	CLIMB = 3,
	VLF_LAUNCH_SEAT = 4,
	IDLE = 5,
	IDLE_VARIANT_ONE = 6,
	CLIMB_LEFT = 7,
	CLIMB_RIGHT = 8,
	HIT_REACTION = 9,
	FALL = 10,
	STRAFE_RIGHT = 11,
	STRAFE_LEFT = 12,
	WALK_BACKWARD = 13,
	CLIMB_OVER_LEDGE = 14,
	JUMP = 15,
	SWIM_SURFACE = 16,
	TREAD_WATER = 17,
	PICK_UP_QUEST_ITEM = 18,
	WEAPON_HOLD = 19,
	RESCUE_CHILD = 21,
	MELEE_ATTACK = 22,
	IDLE_VARIANT_TWO = 23,
	USE_QUEST_ITEM = 25,
}

## Confirmed animation roles for the Bungalow source skeleton.
enum Bungalow {
	WALK_AND_RUN = 0,
	STRAFE_RIGHT = 1,
	STRAFE_LEFT = 2,
	JUMP = 3,
	WALK_BACKWARD = 4,
	CLIMB = 5,
	SWIM_SURFACE = 6,
	IDLE = 7,
	VLF_LAUNCH_SEAT = 8,
	IDLE_VARIANT_ONE = 9,
	DEATH = 10,
	TREAD_WATER = 11,
	FALL = 12,
	HIT_REACTION = 13,
	CLIMB_OVER_LEDGE = 14,
	PICK_UP_QUEST_ITEM = 16,
	WEAPON_HOLD = 17,
	RESCUE_CHILD = 19,
	MELEE_ATTACK = 20,
	IDLE_VARIANT_TWO = 21,
	USE_QUEST_ITEM = 23,
}

## Confirmed animation roles for the Tweek source skeleton.
enum Tweek {
	RUN = 0,
	GLIDE = 1,
	CLIMB = 2,
	CLIMB_OVER_LEDGE = 3,
	IDLE = 4,
	VLF_LAUNCH_SEAT = 5,
	IDLE_VARIANT_ONE = 6,
	SWIM_SURFACE = 7,
	FALL = 8,
	HIT_REACTION = 9,
	TREAD_WATER = 10,
	DEATH = 11,
	WALK = 12,
	STRAFE_RIGHT = 13,
	STRAFE_LEFT = 14,
	WALK_BACKWARD = 15,
	JUMP = 16,
	PICK_UP_QUEST_ITEM = 17,
	WEAPON_HOLD = 18,
	RESCUE_CHILD = 20,
	MELEE_ATTACK = 21,
	IDLE_VARIANT_TWO = 22,
	USE_QUEST_ITEM = 24,
}

## Confirmed animation roles for the Rico source skeleton.
enum Rico {
	RUN = 0,
	DEATH = 1,
	WALK = 2,
	CLIMB = 3,
	CLIMB_OVER_LEDGE = 4,
	JUMP = 5,
	SWIM_UNDERWATER = 6,
	IDLE_VARIANT_ONE = 7,
	VLF_LAUNCH_SEAT = 8,
	IDLE = 9,
	HIT_REACTION = 10,
	FALL = 11,
	SWIM_SURFACE = 12,
	TREAD_WATER = 13,
	STRAFE_RIGHT = 14,
	STRAFE_LEFT = 15,
	WALK_BACKWARD = 16,
	PICK_UP_QUEST_ITEM = 17,
	WEAPON_HOLD = 18,
	RESCUE_CHILD = 20,
	MELEE_ATTACK = 21,
	IDLE_VARIANT_TWO = 22,
	USE_QUEST_ITEM = 24,
	TREAD_UNDERWATER = 25,
}

## Confirmed animation roles for the Chang source skeleton.
enum Chang {
	RUN = 0,
	IDLE = 1,
	IDLE_VARIANT_TWO = 2,
	JUMP = 3,
	WALK = 4,
	SWIM_SURFACE = 5,
	CLIMB = 6,
	DEATH = 7,
	IDLE_VARIANT_ONE = 8,
	VLF_LAUNCH_SEAT = 9,
	CLIMB_OVER_LEDGE = 10,
	FALL = 11,
	HIT_REACTION = 12,
	TREAD_WATER = 13,
	STRAFE_RIGHT = 14,
	STRAFE_LEFT = 15,
	WALK_BACKWARD = 16,
	PICK_UP_QUEST_ITEM = 17,
	WEAPON_HOLD = 18,
	RESCUE_CHILD = 20,
	MELEE_ATTACK = 21,
	USE_QUEST_ITEM = 23,
}

const MOTION_NAMES := [
	&"idle", &"forward", &"forward_fast", &"backward", &"strafe_left", &"strafe_right", &"jump", &"fall",
]
const CHARACTER_CLIPS := [Roofus, Juliette, Bungalow, Tweek, Rico, Chang]
const SOURCE_CLIP_COUNTS := [26, 26, 24, 25, 26, 24]
## Source player animation table slots 10 (hit pose) and 22 (ready weapon arm).
## These are existing SKL clips; only the ready-arm joints are layered onto movement.
const HIT_CLIPS := [Roofus.HIT_REACTION, Juliette.HIT_REACTION, Bungalow.HIT_REACTION,
	Tweek.HIT_REACTION, Rico.HIT_REACTION, Chang.HIT_REACTION]
const WEAPON_HOLD_CLIPS := [Roofus.WEAPON_HOLD, Juliette.WEAPON_HOLD, Bungalow.WEAPON_HOLD,
	Tweek.WEAPON_HOLD, Rico.WEAPON_HOLD, Chang.WEAPON_HOLD]

## Exceptions to numbered clip names, kept in the order used by character profiles.
const TRACK_NAMES := [
	{0: &"forward", 2: &"idle", 3: &"idle_variant1", 5: &"jump", 8: &"fall", 10: &"forward_fast", 11: &"strafe_left", 12: &"strafe_right", 13: &"backward", 23: &"idle_variant2"},
	{0: &"forward_fast", 1: &"forward", 5: &"idle", 6: &"idle_variant1", 10: &"fall", 11: &"strafe_right", 12: &"strafe_left", 13: &"backward", 15: &"jump", 23: &"idle_variant2"},
	{0: &"forward", 1: &"strafe_right", 2: &"strafe_left", 3: &"jump", 4: &"backward", 7: &"idle", 9: &"idle_variant1", 12: &"fall", 21: &"idle_variant2"},
	{0: &"forward_fast", 4: &"idle", 6: &"idle_variant1", 8: &"fall", 12: &"forward", 13: &"strafe_right", 14: &"strafe_left", 15: &"backward", 16: &"jump", 22: &"idle_variant2"},
	{0: &"forward_fast", 2: &"forward", 5: &"jump", 7: &"idle_variant1", 9: &"idle", 11: &"fall", 14: &"strafe_right", 15: &"strafe_left", 16: &"backward", 22: &"idle_variant2"},
	{0: &"forward_fast", 1: &"idle", 2: &"idle_variant2", 3: &"jump", 4: &"forward", 8: &"idle_variant1", 11: &"fall", 14: &"strafe_right", 15: &"strafe_left", 16: &"backward"},
]

## Source jump indices also used by the authored Sarge flight commands.
const JUMP_CLIPS := [Roofus.JUMP, Juliette.JUMP, Bungalow.JUMP, Tweek.JUMP, Rico.JUMP, Chang.JUMP]
## The seated launch pose is distinct from the ordinary jump animation.
const VLF_SEATED_CLIPS := [Roofus.VLF_LAUNCH_SEAT, Juliette.VLF_LAUNCH_SEAT, Bungalow.VLF_LAUNCH_SEAT, Tweek.VLF_LAUNCH_SEAT, Rico.VLF_LAUNCH_SEAT, Chang.VLF_LAUNCH_SEAT]


## Roo's side cycles need the same speed correction as its shared walk/run cycle.
static func movement_rate(character: int, clip: StringName, run_rate: float) -> float:
	if clip == &"forward_fast" or (character == 2 and clip in [&"strafe_left", &"strafe_right"]):
		return run_rate
	return 1.0


## Convert the common motion enum to the existing imported Godot track key.
static func motion_name(motion: Motion) -> StringName:
	return MOTION_NAMES[int(motion)]


## Resolve a model-specific clip index without renaming imported tracks.
static func track_name(character: int, index: int) -> StringName:
	if index < 0:
		return &""
	if character not in range(TRACK_NAMES.size()):
		return ClipName.numbered(index)
	return TRACK_NAMES[character].get(index, ClipName.numbered(index))


## Reverse the track lookup for an Inspector enum. Custom track keys stay in the profile.
static func track_index(character: int, track: StringName) -> int:
	if track.is_empty():
		return -1
	if character not in range(TRACK_NAMES.size()):
		return -2
	if track == &"forward_fast" and character == 2:
		return int(Bungalow.WALK_AND_RUN)
	var alias: Variant = TRACK_NAMES[character].find_key(track)
	if alias != null:
		return int(alias)
	var name := String(track)
	if name.begins_with("clip_") and name.substr(5).is_valid_int():
		var index := int(name.substr(5))
		if has_source_clip(character, index):
			return index
	return -2


## Return whether this ordinal belongs to the playable model's imported clip table.
static func has_source_clip(character: int, index: int) -> bool:
	return character in range(SOURCE_CLIP_COUNTS.size()) and index in range(SOURCE_CLIP_COUNTS[character])


## Format the model’s named clip choices for a Godot Inspector enum hint.
static func inspector_choices(character: int) -> String:
	var options := PackedStringArray(["Unassigned:-1"])
	if character not in range(CHARACTER_CLIPS.size()):
		return ",".join(options)
	var labels: Dictionary = CHARACTER_CLIPS[character]
	for index in SOURCE_CLIP_COUNTS[character]:
		var label: Variant = labels.find_key(index)
		var display := String(label).capitalize() if label != null else "Source Clip %02d" % index
		options.append("%s:%d" % [display, index])
	return ",".join(options)
