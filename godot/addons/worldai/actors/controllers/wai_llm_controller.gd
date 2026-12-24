class_name WaiLLMController
extends WaiController
## Forwards decisions to the mind service over the Actor Protocol. The model,
## memory and API keys all live there; this side only sees intents.

var client: WaiMindClient
## Mind configuration name understood by the service (e.g. "random_legal").
var mind: String = "random_legal"


static func make(p_client: WaiMindClient, p_mind: String) -> WaiLLMController:
	var c := WaiLLMController.new()
	c.client = p_client
	c.mind = p_mind
	return c


func decide(request: WaiDecisionRequest) -> void:
	client.request_decision(request, mind)


func is_reachable() -> bool:
	return client != null and client.is_reachable()


func on_perceive(event: WaiEvent) -> void:
	if actor:
		client.send_perceive(actor.actor_id, event)


func kind() -> String:
	return "llm"
