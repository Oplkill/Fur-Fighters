class_name PortPlacement
extends Marker3D
## Retains one authored placement. Each implemented family can bind this source data.

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Source actor type code used for dispatch.
@export var actor_type: int
## Stable ID of the authored parent or recipient, as defined by this actor family.
@export var parent_id: StringName
## Raw authored parameters in source order. The actor family determines their meanings.
@export var parameters: PackedInt32Array
## Source parameter bytes retained for fields that are decoded by actor-specific handlers.
@export var parameter_bytes: PackedByteArray
## Authored flags interpreted by this actor family.
@export var flags: int
