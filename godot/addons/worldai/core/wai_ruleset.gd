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


## Everything available_actions() may ever offer this actor. Optional: with it, a mind
## can keep one conversation open for a whole match while the offers change.
func all_actions(_actor_id: String) -> Array[Dictionary]:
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


## Real-time games (see WaiMatchRunner): the world runs every physics tick and
## each actor decides on its own clock, instead of the next_step()/resolve() turns.
## resolve() is then called with one actor's intent at a time.
func is_realtime() -> bool:
	return false


## Real-time: should this committed event wake the actor for a new decision?
## Default: its behaviour ended on its own, or its intent was rejected.
func wakes(actor_id: String, event: WaiEvent) -> bool:
	if event.actor != actor_id:
		return false
	match event.type:
		"behavior.finished", "behavior.failed", "intent.rejected":
			return true
		"behavior.interrupted":
			return event.payload.get("by", "") != "directive"
	return false


## Real-time: when an actor is first asked. INF = not before something wakes it
## (a person's actor, say, which nobody asks).
func first_wake_s(_actor_id: String) -> float:
	return 0.0


## Real-time: seconds until an actor that set no wake_after_ms is asked again.
## INF = only when something wakes it.
func default_wake_s() -> float:
	return 10.0


## Real-time: may this actor be asked again just because it wants to be
## (wake_after_ms)? A game can cap how much an actor does with nobody around.
func may_go_on(_actor_id: String) -> bool:
	return true


## Real-time: true when the action needs the actor's body, so the mind may not
## use it while a behaviour holds the body (the behaviour itself may).
func holds_body(_action: String) -> bool:
	return false


func result(_state: WaiWorldState) -> Dictionary:
	return {}
