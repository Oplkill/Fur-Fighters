class_name PortScriptCommand
extends Resource
## An editable source command. A negative target or selector retains its native value.

## Source frame at which the command becomes eligible for dispatch.
@export var frame: int
## Source message code interpreted by the receiving actor.
@export var message: int
## Payload passed unchanged to the receiving actor.
@export var argument: int
## Original target index from the authored command.
@export var target_index: int
## Stable placement ID of the recipient resolved from the source target.
@export var target_id: StringName
## Route selector for this command. A value of -1 matches every selector.
@export var selector: int = -1
