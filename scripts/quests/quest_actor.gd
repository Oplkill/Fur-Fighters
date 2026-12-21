class_name PortQuestActor
extends Node3D
## Editable quest object keyed by the source actor and item number.

const LevelMemory := preload("res://scripts/machinery/level_memory.gd")

## Quest item lifecycle shared by placed and script-created pickups.
enum PickupState { REMOVED = -1, WAITING = 0, AVAILABLE = 1, COLLECTING = 2, QUEUED = 6, DISABLED = 100 }
## Quest socket state, including replay of an already committed use.
enum UseState { READY = 0, PLAY_USED = 1, MISSING_ITEM = 2, WAIT_FOR_EXIT = 3, COMMIT_PENDING = 4, RESTORE_USED = 5 }

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Stable ID of the authored parent or recipient, as defined by this actor family.
@export var parent_id: StringName
## Source actor type code used for dispatch.
@export var actor_type: int
## Quest item identifier shared with inventory counts and usage checks.
@export var item_id: int
## Serialized source ordinal used to associate progress with this placement.
@export var persistent_id: int
## Authored flags interpreted by this actor family.
@export var flags: int
## Raw authored parameters in source order. The actor family determines their meanings.
@export var parameters: PackedInt32Array
## Encoded groups of input digits used by the authored quest comparator.
@export var sequence_text: String
## Keep the pickup hidden until its associated actor retires.
@export var spawn_on_retirement := false
## Show the installed object once the corresponding quest use has been recorded.
@export var show_installed_item := false

var initial_pose: Transform3D
var relative_pose: Transform3D
var parent_pose: Node3D
var pickup_state := PickupState.WAITING
var use_state := UseState.READY
var memory_state := LevelMemory.State.DISABLED
var timer := -1
var frame := 0
var enabled := true
var spawned := false
var flight_velocity := Vector3.ZERO
var flight_age := 0


## Connect the quest actor to the supplied source parent.
func configure(source_parent: Node3D) -> void:
	initial_pose = global_transform
	parent_pose = source_parent
	if is_instance_valid(parent_pose):
		relative_pose = parent_pose.global_transform.affine_inverse() * initial_pose


## Follow parent.
func follow_parent() -> void:
	if is_instance_valid(parent_pose):
		global_transform = parent_pose.global_transform * relative_pose


## Show the item.
func show_item(is_visible: bool) -> void:
	visible = is_visible
