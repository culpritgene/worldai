class_name WaiDecisionRequest
extends RefCounted
## One pending decision for one actor. A controller answers by calling fulfill();
## answers after the request is closed (timeout, cancel) are ignored.

signal fulfilled(request: WaiDecisionRequest)
## No answer is coming (service error, connection lost). `failure` says why.
signal failed(request: WaiDecisionRequest)

var decision_id: String
var actor_id: String
var observation: Dictionary = {}
## Action specs: {name, description, args (JSON Schema)}. See protocol/actor_protocol.schema.json.
var actions: Array[Dictionary] = []
## Specs that are not on offer now but may be at other moments.
var other_actions: Array[Dictionary] = []
## Behaviour specs the actor may start now: {name, description, args (JSON Schema)}.
var behaviors: Array[Dictionary] = []
## Name of the behaviour running when this was issued, or "". adjust and stop need one.
var running_behavior: String = ""
## Wall-clock wait in ms; 0 = wait until answered (lockstep).
var deadline_ms: int = 0
var issued_at_ms: int = 0
var intent: WaiIntent = null
var closed: bool = false
var failure: String = ""


func fulfill(p_intent: WaiIntent) -> void:
	if closed:
		return
	intent = p_intent
	closed = true
	fulfilled.emit(self)


func fail(reason: String) -> void:
	if closed:
		return
	failure = reason
	closed = true
	failed.emit(self)


func close() -> void:
	closed = true


func is_answered() -> bool:
	return intent != null


func expired(now_ms: int) -> bool:
	return deadline_ms > 0 and now_ms - issued_at_ms >= deadline_ms


func action_names() -> PackedStringArray:
	var names := PackedStringArray()
	for a in actions:
		names.append(a["name"])
	return names


func behavior_names() -> PackedStringArray:
	var names := PackedStringArray()
	for b in behaviors:
		names.append(b["name"])
	return names


func to_protocol(mind: String) -> Dictionary:
	var d := {
		"type": "decide", "decision_id": decision_id, "actor_id": actor_id, "mind": mind,
		"observation": observation, "actions": actions, "deadline_ms": deadline_ms,
	}
	if not behaviors.is_empty():
		d["behaviors"] = behaviors
	if not other_actions.is_empty():
		d["other_actions"] = other_actions
	if running_behavior != "":
		d["running_behavior"] = running_behavior
	return d
