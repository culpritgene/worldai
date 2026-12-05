class_name WaiController
extends RefCounted
## Decides for one actor. Subclasses answer a request by calling request.fulfill(),
## now or later (async). Not answering is allowed: the runner times out and
## uses the ruleset's fallback.

var actor: WaiActor


func decide(_request: WaiDecisionRequest) -> void:
	pass


func on_perceive(_event: WaiEvent) -> void:
	pass


## Short label written into logs ("script", "llm", "human", ...).
func kind() -> String:
	return "none"
