class_name WaiRuleset
extends RefCounted
## Base class for a game's rules. All hard rules live here.
## Contract:
##   - apply() is the reducer: the ONLY place state changes, deterministic, driven by events.
##   - resolve()/setup() decide outcomes (randomness included) and return events; they never mutate state.
##   - validate() returns "" when an intent is legal, else a reason.

## Short id used to namespace this game's event types, e.g. "color_vote".
func game_id() -> String:
	return "game"


## Events that set the match up (roles, board). Called once after match.started.
func setup(_state: WaiWorldState, _actor_ids: PackedStringArray, _rng: RandomNumberGenerator) -> Array[WaiEvent]:
	return []


## Reducer. Must handle every event type this game emits, and may ignore core types.
func apply(_state: WaiWorldState, _event: WaiEvent) -> void:
	pass


func is_over(_state: WaiWorldState) -> bool:
	return true


func next_step(_state: WaiWorldState) -> WaiStep:
	return null


## Action specs this actor may take right now (already filtered by phase).
func available_actions(_actor_id: String, _state: WaiWorldState) -> Array[Dictionary]:
	return []


## What this actor knows: built from state and the events it could perceive.
func observe(_actor_id: String, _state: WaiWorldState, _seen: Array[WaiEvent]) -> Dictionary:
	return {}


func validate(_actor_id: String, _intent: WaiIntent, _state: WaiWorldState) -> String:
	return ""


## Safe default when an actor times out, is rejected or is out of budget.
func fallback(_actor_id: String, _state: WaiWorldState) -> WaiIntent:
	return null


## Turn the step's accepted intents (actor_id -> WaiIntent) into events.
func resolve(_intents: Dictionary, _state: WaiWorldState, _rng: RandomNumberGenerator) -> Array[WaiEvent]:
	return []


func result(_state: WaiWorldState) -> Dictionary:
	return {}
