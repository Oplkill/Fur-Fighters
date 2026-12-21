extends "res://scripts/bosses/gwynth_cast.gd"
## Source-positioned General projection and Sarge lesson models.

const SargeClips := preload("res://scripts/minigames/sarge_animations.gd")

const SARGE := 0x0e41

## Construction offset relative to its local origin.
@export var construction_offset := Vector3.ZERO


## Bind the placement. Return whether the request succeeded. Return [code]false[/code] when
## [code]model == null or animation == null or skeleton == null or clips.size() < 9[/code].
func bind_placement(placement: PortPlacement, rates: Array) -> bool:
	if placement == null or placement.actor_type not in [GENERAL, SARGE]:
		return false
	actor_type = placement.actor_type
	flags = placement.flags
	parameters = placement.parameters
	global_transform = placement.global_transform
	global_position += construction_offset
	if actor_type == GENERAL:
		return configure(rates, Transform3D.IDENTITY)
	initialise()
	clips = Dialogue.read_object(model_data_path).get("clips", [])
	if model == null or animation == null or skeleton == null or clips.size() < 9:
		return false
	visible = not bool(flags & 1)
	switch_clip(int(SargeClips.Clip.LISTEN), 0.4, 5.0)
	pose_model()
	return true


## Route an incoming message to the lesson actor.
func receive(message: int, argument: int) -> void:
	if actor_type == GENERAL:
		super.receive(message, argument)
		return
	match message:
		17: show()
		18: hide()
		7:
			if visible and argument in range(9):
				switch_clip(argument, 0.2 if argument in [int(SargeClips.Clip.TALK), int(SargeClips.Clip.LISTEN)] else 0.5, 10.0 if argument in [int(SargeClips.Clip.TALK), int(SargeClips.Clip.LISTEN)] else 8.0)


## Run one simulation update for the lesson actor.
func tick(parent_pose: Transform3D, send: Callable, speaker := 0) -> void:
	if actor_type == GENERAL:
		super.tick(parent_pose, send, speaker)
		return
	if visible:
		if clip in [int(SargeClips.Clip.TALK), int(SargeClips.Clip.LISTEN)]:
			var wanted := int(SargeClips.Clip.TALK if speaker == 2 else SargeClips.Clip.LISTEN)
			if wanted != clip:
				switch_clip(wanted, 0.2, 10.0)
		advance_clip()
