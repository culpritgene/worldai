class_name WaiController
extends RefCounted
## Decides for one actor. Subclasses answer a request by calling request.fulfill(),
## now or later (async). Not answering is allowed: the runner times out and
## uses the ruleset's fallback.

var actor: WaiActor


func decide(_request: WaiDecisionRequest) -> void:
	pass


## False while the mind behind this controller cannot answer (service down,
## heartbeat missed). The runner logs every change and stops waiting on it.
func is_reachable() -> bool:
	return true


func on_perceive(_event: WaiEvent) -> void:
	pass


## The runtime stopped waiting for this decision.
func cancel(_decision_id: String) -> void:
	pass


## Can the mind behind this controller use a picture?
func takes_pictures() -> bool:
	return false


## Short label written into logs ("script", "llm", "human", ...).
func kind() -> String:
	return "none"
