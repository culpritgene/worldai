class_name WaiScriptController
extends WaiController
## Hand-written policy: a Callable (request: WaiDecisionRequest) -> WaiIntent.
## Returning null means "no answer" (the runner will time out and fall back).

var policy: Callable


static func make(p_policy: Callable) -> WaiScriptController:
	var c := WaiScriptController.new()
	c.policy = p_policy
	return c


func decide(request: WaiDecisionRequest) -> void:
	var intent: WaiIntent = policy.call(request)
	if intent != null:
		request.fulfill(intent)


func kind() -> String:
	return "script"
