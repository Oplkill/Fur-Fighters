extends Resource
## Groups the editable frame tracks used by the level surface animation player.

const Track := preload("res://scripts/materials/surface_frame_track.gd")

## Tracks used by this scene, in authored order.
@export var tracks: Array[Track]
