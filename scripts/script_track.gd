class_name PortScriptTrack
extends Resource
## Ordered authored commands and their last frame. Playback state belongs to each recipient.

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Inclusive final frame of the authored track.
@export var last_frame: int
## Commands in source order. Commands sharing a frame retain their authored order.
@export var commands: Array[PortScriptCommand]
