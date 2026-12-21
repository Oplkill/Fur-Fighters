extends "res://scripts/cinematics/cinematic_actor.gd"
## 9A02 animated model and 0B30 projection recipients used by Gwynth's scripts.

## Animation pairs for the General’s introductory and looping projection poses.
enum GeneralClip { INTRO_LISTEN = 0, INTRO_TALK = 1, LISTEN = 2, TALK = 3 }

const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const GENERAL := 0x0b30
const ATTACHED_NPC := 0xe195

var _rates: Array
var _materials: Array[StandardMaterial3D] = []


## Connect the Gwynth cast to the supplied rates and the supplied parent pose. Return false when its
## required bindings cannot be resolved.
func configure(rates: Array, parent_pose: Transform3D) -> bool:
	initialise()
	clips = Dialogue.read_object(model_data_path).get("clips", [])
	if model == null or animation == null or skeleton == null or clips.is_empty():
		return false
	_rates = rates
	if actor_type == ATTACHED_NPC:
		reference = parent_pose.affine_inverse() * global_transform
		visible = not bool(flags & 0x200)
		switch_clip(parameters[2], parameters[3] / 128.0, 10.0)
		pose_model()
		return true
	if actor_type == GENERAL:
		# 00420879 draws Bristol below and behind his constructor/camera origin.
		model.position -= Vector3(0.0, 2.0, 1.0)
		model.position += global_basis.inverse() * Vector3(0.0, 0.25, 0.0)
		mode = 3 if flags & 1 else 0
		timer = 10
		switch_clip(parameters[0], _rates[parameters[0]], 10.0)
		for node in model.find_children("*", "MeshInstance3D", true, false):
			var part := node as MeshInstance3D
			for face in range(part.mesh.get_surface_count()):
				var original := part.get_active_material(face) as StandardMaterial3D
				if original == null:
					continue
				var material := original.duplicate() as StandardMaterial3D
				material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				part.set_surface_override_material(face, material)
				_materials.append(material)
		_general_visibility()
	else:
		reference = parent_pose.affine_inverse() * global_transform
		visible = not bool(flags & 0x100)
		sample = parameters[3]
		sample_rate = parameters[1] / 128.0 if flags & 8 else 0.0
	pose_model()
	return true


## Route an incoming message to the Gwynth cast.
func receive(message: int, argument: int) -> void:
	if actor_type == ATTACHED_NPC:
		match message:
			6: switch_clip(argument, parameters[3] / 128.0, 10.0)
			17: show()
			18: hide()
		return
	if actor_type == GENERAL:
		_receive_general(message, argument)
		return
	match message:
		6: switch_clip(argument)
		7: sample_rate = 0.0
		17: show()
		18: hide()


## Run one simulation update for the Gwynth cast.
func tick(parent_pose: Transform3D, send: Callable, speaker := 0) -> void:
	if actor_type == ATTACHED_NPC:
		if visible:
			global_transform = parent_pose * reference
			advance_clip()
		return
	if actor_type == GENERAL:
		if mode == 8:
			return
		advance_clip()
		if mode == 3 and speaker == 3:
			mode = 4
			switch_clip(int(GeneralClip.TALK), _rates[int(GeneralClip.TALK)], 10.0)
		elif mode == 4 and speaker != 3:
			mode = 3
			switch_clip(int(GeneralClip.LISTEN), _rates[int(GeneralClip.LISTEN)], 10.0)
		if timer == 0:
			if mode == 1:
				mode = 3 if clip in [int(GeneralClip.INTRO_LISTEN), int(GeneralClip.LISTEN)] else 4
			elif mode == 2:
				mode = 0
			timer = 10
		timer -= 1
		_general_visibility()
		return
	if flags & 1 and not parent_id.is_empty():
		global_transform = parent_pose * reference
	var events := advance_clip()
	if events & 0x800000:
		if flags & 2 and not parent_id.is_empty():
			send.call(parent_id, 6, 0)
		if flags & 0x200:
			hide()
	if flags & 0x1000 and not parent_id.is_empty():
		for bit in range(4):
			if events & (1 << bit):
				send.call(parent_id, 6, bit + 1)


## Receive general.
func _receive_general(message: int, argument: int) -> void:
	match message:
		6:
			if mode == 0:
				mode = 1
				timer = 43
			elif mode == 3 and argument in [int(GeneralClip.INTRO_TALK), int(GeneralClip.TALK)]:
				mode = 4
				timer = 10
			elif mode == 4 and argument in [int(GeneralClip.INTRO_LISTEN), int(GeneralClip.LISTEN)]:
				mode = 3
				timer = 10
			if mode in [1, 2, 3, 4] and argument in range(_rates.size()) and argument != clip:
				switch_clip(argument, _rates[argument], 10.0)
		7:
			if mode not in [8, 0, 2]:
				mode = 0 if argument == 100 else 2
				timer = 10 if argument == 100 else 43
		17: mode = 0
		18: mode = 8
	_general_visibility()


## Perform the general visibility step for the Gwynth cast.
func _general_visibility() -> void:
	visible = mode > 0 and mode != 8
	var alpha := 128
	if mode == 1:
		alpha -= clampi(timer * 3, 0, 127)
	elif mode == 2:
		alpha = clampi(timer * 3, 0, 128)
	for material in _materials:
		material.albedo_color.a = alpha / 255.0
