class_name PilotRoomScriptPolicy
extends RefCounted
## A hand-written "system 2" for the pilot: the same decisions a model would
## make, as a few rules. Used for tests and for watching the demo with no model.


static func decide(req: WaiDecisionRequest) -> WaiIntent:
	if req.running_behavior != "":
		return WaiIntent.make("wait")
	var facts: Dictionary = req.observation["parts"][1]["facts"]
	var holding: String = facts["you"]["holding"]
	var door_open := false
	for ent: Dictionary in facts["entities"]:
		if ent["id"] == PilotRoomRules.DOOR:
			door_open = ent["status"] == "open"
	if holding == "gem":
		return _interact(PilotRoomRules.PEDESTAL, "use") if door_open else WaiIntent.make("drop")
	if not door_open:
		return _interact(PilotRoomRules.DOOR, "use") if holding == "key" else _interact("key", "pick_up")
	return _interact("gem", "pick_up")


static func controller() -> WaiScriptController:
	return WaiScriptController.make(decide)


static func _interact(target: String, verb: String) -> WaiIntent:
	return WaiIntent.start("interact", {"target": target, "verb": verb})
