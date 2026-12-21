extends RefCounted
## Source counters, countdowns and live-parent contact relays.

const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const COUNTER := 0xa52e
const WEIGHTED_COUNTER := 0x6b04
const TIMER := 0x041d
const MOVING_CONTACT := 0x8ef6
const SWEEP_TRIGGER := 0xd9ac

## Notifies listeners of the last seconds beep event.
signal last_seconds_beep

## Current value and remaining capacity of an authored message counter.
class Counter:
	var enabled: bool
	var count := 0
	var remaining: int

## Countdown behavior, including the HUD-visible state that freezes elapsed time.
enum CountdownMode { STOPPED = 0, RUNNING = 1, DISPLAY_ONLY = 2 }
## Entry, exit and one-shot retirement states for a moving contact volume.
enum ContactState { OUTSIDE = 0, INSIDE = 1, RETIRED = 255 }

## One authored timer and its elapsed tick count.
class CountdownState:
	var actor: PortPlacement
	var state := CountdownMode.STOPPED
	var elapsed := 0

	## Report whether the paused condition is satisfied.
	func paused(paused_world: bool) -> bool:
		return paused_world and bool(actor.flags & 0x100)

## Parent-relative contact region with a persistent entry or exit latch.
class MovingContact:
	var enabled: bool
	var state := ContactState.OUTSIDE
	var toggled := false
	var offset: Transform3D

var paused_world := false
var _key: StringName
var _tracks: Array[PortScriptTrack]
var _send: Callable
var _submit: Callable
var _pose: Callable
var _counters: Dictionary[StringName, Counter] = {}
var _weights: Dictionary[StringName, int] = {}
var _timers: Dictionary[StringName, CountdownState] = {}
var _crossings: Dictionary[StringName, Crossing] = {}
var _contacts: Dictionary[StringName, MovingContact] = {}


## Connect the script events to the map key, the authored script tracks, and the supplied send.
func configure(key: StringName, tracks: Array[PortScriptTrack], send: Callable,
		submit: Callable, pose: Callable) -> void:
	_key = key
	_tracks = tracks
	_send = send
	_submit = submit
	_pose = pose


## Register supported counters, timers and contacts with the placement’s source parameters.
func bind(actor: PortPlacement, can_follow: bool) -> bool:
	var id := actor.source_id
	match actor.actor_type:
		COUNTER:
			var counter := Counter.new()
			counter.enabled = not bool(actor.flags & 0x80)
			counter.remaining = actor.parameters[0]
			_counters[id] = counter
		WEIGHTED_COUNTER:
			# City SCPT15 increments 785 for each spent socket, including restore.
			if _key in [&"angkr_l1", &"angkr_l2"] or (_key == &"newyk_l1" and id == &"apos_0785"):
				_weights[id] = actor.parameters[0]
		TIMER:
			if _key == &"newyk_l2" and id in [&"apos_0301", &"apos_0304"]:
				return false
			var timer := CountdownState.new()
			timer.actor = actor
			timer.state = CountdownMode.RUNNING if actor.flags & 1 else CountdownMode.STOPPED
			_timers[id] = timer
			return true
		SWEEP_TRIGGER:
			var managed_train := _key == &"newyk_l2" and id in [&"apos_0300", &"apos_0303", &"apos_0449"]
			if not can_follow or String(_key).ends_with("_bs") or managed_train:
				return false
			var index := String(id).get_slice("_", 1).to_int()
			if _key == &"newyk_l3" and (index == 125 or index in range(134, 142)):
				return false
			var crossing := Crossing.new()
			var parent: Node3D = _pose.call(actor.parent_id)
			if not crossing.bind(actor, _tracks, parent.global_position):
				return false
			if _key == &"dam_l2" and actor.flags & 4:
				crossing.predicate = Crossing.Predicate.POINT_OUTSIDE
			elif _key == &"space_l1":
				crossing.predicate = Crossing.Predicate.MOVING_OR_INSIDE
			elif _key == &"space_l3":
				if actor.flags & 4:
					crossing.predicate = Crossing.Predicate.OUTSIDE_OR_REVERSE
				elif id in [&"apos_0067", &"apos_0068", &"apos_0069"]:
					crossing.predicate = Crossing.Predicate.ENTERING_OR_INSIDE
			_crossings[id] = crossing
			return true
		MOVING_CONTACT:
			if not can_follow or String(_key).ends_with("_bs"):
				return false
			if _key == &"newyk_l1" and id != &"apos_0763":
				return false
			var contact := MovingContact.new()
			contact.enabled = not bool(actor.flags & 0x40)
			var parent: Node3D = _pose.call(actor.parent_id)
			contact.offset = parent.global_transform.affine_inverse() * actor.global_transform
			_contacts[id] = contact
			return true
	return false


## Route a source message to the registered counter, timer or contact owner.
func receive(actor: PortPlacement, message: int, argument := 0) -> bool:
	var id := actor.source_id
	if _counters.has(id):
		_count(actor, _counters[id], message)
	elif _weights.has(id):
		if message in [6, 7]:
			_weights[id] += argument if message == 6 else -argument
			if not actor.parent_id.is_empty():
				_send.call(actor.parent_id, 6, _weights[id])
			var receiver := StringName("apos_%04d" % actor.parameters[2])
			_send.call(receiver, 6 if _weights[id] == actor.parameters[1] else 7, 0)
	elif _timers.has(id):
		var timer := _timers[id]
		match message:
			6:
				if timer.state != CountdownMode.RUNNING:
					timer.state = CountdownMode.RUNNING
					timer.elapsed = 0
			7:
				if timer.state == CountdownMode.RUNNING:
					timer.state = CountdownMode.STOPPED
			17: timer.state = CountdownMode.DISPLAY_ONLY
	elif _crossings.has(id):
		_crossings[id].receive(message)
	elif _contacts.has(id):
		var contact := _contacts[id]
		if message == 17:
			contact.enabled = true
			if contact.state != ContactState.RETIRED:
				contact.state = ContactState.OUTSIDE
		elif message == 18:
			contact.enabled = false
	else:
		return false
	return true


## Advance the script events by the supplied simulation ticks. Advance timer and advance contact.
func advance(actor: PortPlacement, ticks: int, player_root: Vector3, player_alive: bool) -> void:
	var id := actor.source_id
	if _timers.has(id):
		_advance_timer(_timers[id], ticks)
	elif _crossings.has(id):
		var parent: Node3D = _pose.call(actor.parent_id)
		_crossings[id].advance(parent.global_position, ticks, _submit)
	elif _contacts.has(id) and player_alive and _contacts[id].enabled:
		_advance_contact(actor, _contacts[id], player_root)


## Return active countdown values eligible for the HUD.
func hud_seconds() -> Dictionary[int, int]:
	var result: Dictionary[int, int] = {}
	for timer: CountdownState in _timers.values():
		var flags := timer.actor.flags
		var remaining := timer.actor.parameters[0] - timer.elapsed
		if timer.state == CountdownMode.STOPPED or not (flags & 4) or timer.paused(paused_world) or remaining < 0:
			continue
		var position := 320
		for slot in [Vector2i(64, 512), Vector2i(32, 384), Vector2i(16, 256), Vector2i(8, 128)]:
			if flags & slot.x:
				position = slot.y
				break
		result[position] = floori(remaining / 30.0)
	return result


## Update remaining, enabled, and count.
func _count(actor: PortPlacement, counter: Counter, message: int) -> void:
	match message:
		6:
			if not counter.enabled:
				return
			if actor.flags & 1:
				counter.remaining -= 1
				if counter.remaining == 0:
					_send.call(actor.parent_id, 6, 1)
					counter.enabled = false
			else:
				counter.count += 1
				if counter.count == actor.parameters[0]:
					_send.call(actor.parent_id, 6, 1)
		7: counter.count -= 1
		17: counter.enabled = true
		18:
			counter.enabled = false
			counter.remaining = actor.parameters[0]


## Advance an enabled timer and dispatch its configured event on expiry.
func _advance_timer(timer: CountdownState, ticks: int) -> void:
	if timer.state != CountdownMode.RUNNING or timer.paused(paused_world):
		return
	var remaining := timer.actor.parameters[0] - timer.elapsed
	if (timer.actor.flags & 4) and floori(remaining / 30.0) < 4 and remaining % 30 < (remaining - ticks) % 30:
		last_seconds_beep.emit()
	timer.elapsed += ticks
	if timer.elapsed >= timer.actor.parameters[0]:
		if not timer.actor.parent_id.is_empty():
			_send.call(timer.actor.parent_id, 6, 1)
		if timer.actor.flags & 2:
			timer.elapsed = 0
		else:
			timer.state = CountdownMode.STOPPED


## Advance the contact. Update toggled and state.
func _advance_contact(actor: PortPlacement, contact: MovingContact, root: Vector3) -> void:
	var parent: Node3D = _pose.call(actor.parent_id)
	var pose := parent.global_transform * contact.offset
	var point := pose.affine_inverse() * root
	var inside := Motion.crossed_volume(point, point, actor.parameters)
	var flags := actor.flags
	var target := StringName("apos_%04d" % actor.parameters[3])
	if inside and contact.state == ContactState.OUTSIDE:
		var message := 7 if flags & 2 else 6
		if flags & 8:
			message = 7 if contact.toggled else 6
			contact.toggled = not contact.toggled
		if flags & 32:
			message = 7
		_send.call(target, message, 1)
		contact.state = ContactState.RETIRED if flags & 48 else ContactState.INSIDE
	elif not inside and contact.state == ContactState.INSIDE:
		if (flags & 4) or not (flags & 0x3b):
			_send.call(target, 7, 1)
		contact.state = ContactState.OUTSIDE
