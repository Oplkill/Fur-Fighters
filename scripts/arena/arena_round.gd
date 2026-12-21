class_name PortArenaRound
extends RefCounted
## Host-side round clock, contender scores and winner selection.

var scores: Dictionary[int, int] = {}
var time_left: float
var score_limit: int
var finished := false


## Initialize the arena round from the supplied participants, the supplied seconds, and the supplied
## limit.
func _init(participants: Array[int], seconds: float, limit: int) -> void:
	time_left = maxf(seconds, 0.0)
	score_limit = maxi(0, limit)
	for peer in participants:
		scores[peer] = 0


## Advance the arena round for the supplied frame interval.
func advance(delta: float) -> void:
	if not finished and time_left > 0.0:
		time_left = maxf(0.0, time_left - delta)
		finished = time_left == 0.0


## Perform the death step for the arena round.
func death(victim: int, attacker: int) -> void:
	if finished or not scores.has(victim):
		return
	if attacker == victim or not scores.has(attacker):
		scores[victim] -= 1
		return
	scores[attacker] += 1
	finished = score_limit > 0 and scores[attacker] >= score_limit


## Add a participant who joined after the round began.
func add_peer(peer: int) -> void:
	if not scores.has(peer):
		scores[peer] = 0


## Remove the peer.
func remove_peer(peer: int) -> void:
	scores.erase(peer)
	if scores.size() < 2:
		finished = true


## Return the winner from the current state.
func winner() -> int:
	var top := -2147483648
	var peer := 0
	for candidate in scores:
		if scores[candidate] > top:
			top = scores[candidate]
			peer = candidate
		elif scores[candidate] == top:
			peer = 0
	return peer
