extends Resource
## One authored PGMS texture target and its fixed-clock frames.

## Source slot used by the surface frame track.
@export var source_slot: int
## Period ticks in source ticks.
@export_range(1, 65535) var period_ticks := 1
## Target used by the surface frame track.
@export var target: Texture2D
## Frames used by this scene, in authored order.
@export var frames: Array[Texture2D]
