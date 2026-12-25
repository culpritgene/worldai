class_name WaiLLMController
extends WaiController
## Forwards decisions to the mind service over the Actor Protocol. The model,
## memory and API keys all live there; this side only sees intents.
##
## The service's memory of an actor is a function of the events the actor
## perceived. Whenever a connection opens, the whole history is sent again, so a
## service that crashed or restarted mid-match gets its memory back from the log.

var client: WaiMindClient
## Mind configuration understood by the service: kind or kind:model
## (e.g. "random_legal", "claude_code:opus").
var mind: String = "random_legal"


static func make(p_client: WaiMindClient, p_mind: String) -> WaiLLMController:
	var c := WaiLLMController.new()
	c.client = p_client
	c.mind = p_mind
	p_client.connected.connect(c._send_history)
	return c


func decide(request: WaiDecisionRequest) -> void:
	if client.is_lost:
		request.fail("mind service is not connected")
		return
	client.request_decision(request, mind)


func is_reachable() -> bool:
	return client != null and client.is_reachable()


func on_perceive(event: WaiEvent) -> void:
	if actor and client.is_ready:  # otherwise it is part of the history sent on connect
		client.send_perceive(actor.actor_id, event)


func cancel(decision_id: String) -> void:
	client.cancel(decision_id)


func takes_pictures() -> bool:
	return true


func kind() -> String:
	return "llm"


func _send_history() -> void:
	if actor and not actor.seen.is_empty():
		client.send_history(actor.actor_id, actor.seen)
