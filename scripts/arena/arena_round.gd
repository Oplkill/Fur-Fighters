class_name PortArenaRound
extends RefCounted
## Host-side round clock, contender scores and winner selection.

var scores: Dictionary[int, int] = {}
var time_left: float
var score_limit: int
var finished := false
var teams: Dictionary = {}
var team_scores: Dictionary = {}


## Initialize the arena round from the supplied participants, the supplied seconds, and the supplied
## limit.
func _init(participants: Array[int], seconds: float, limit: int, assignments: Dictionary = {}) -> void:
	time_left = maxf(seconds, 0.0)
	score_limit = maxi(0, limit)
	teams = assignments.duplicate()
	if not teams.is_empty():
		team_scores = {1: 0, 2: 0}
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
		if not team_scores.is_empty():
			team_scores[int(teams[victim])] -= 1
		return
	if not team_scores.is_empty() and teams.get(attacker) == teams.get(victim):
		scores[attacker] -= 1
		team_scores[int(teams[attacker])] -= 1
		return
	scores[attacker] += 1
	var total: int = scores[attacker]
	if not team_scores.is_empty():
		team_scores[int(teams[attacker])] += 1
		total = team_scores[int(teams[attacker])]
	finished = score_limit > 0 and total >= score_limit


## Add a participant who joined after the round began.
func add_peer(peer: int, team := 0) -> void:
	if not scores.has(peer):
		scores[peer] = 0
	if not team_scores.is_empty():
		teams[peer] = team


## Remove the peer.
func remove_peer(peer: int) -> void:
	scores.erase(peer)
	teams.erase(peer)


## Return the winner from the current state.
func winner() -> int:
	if not team_scores.is_empty():
		var team := winning_team()
		if team == 0:
			return 0
		var candidates := scores.keys()
		candidates.sort()
		var selected := 0
		for candidate in candidates:
			if int(teams.get(candidate, 0)) == team \
					and (selected == 0 or scores[candidate] > scores[selected]):
				selected = candidate
		return selected
	var top := -2147483648
	var peer := 0
	for candidate in scores:
		if scores[candidate] > top:
			top = scores[candidate]
			peer = candidate
		elif scores[candidate] == top:
			peer = 0
	return peer


func winning_team() -> int:
	if team_scores.is_empty() or team_scores[1] == team_scores[2]:
		return 0
	return 1 if team_scores[1] > team_scores[2] else 2
