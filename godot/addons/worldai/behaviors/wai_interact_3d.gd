class_name WaiInteract3D
extends WaiBehavior
## Walk up to an entity, then do one game action on it. The action goes through
## host.submit(), so the role and the ruleset decide whether it happens, exactly
## as if the mind had asked. Fails with the walk's reason, or "rejected" plus
## the rules' reason.

## Game actions this behaviour may perform; each must take {target}.
var verbs: PackedStringArray = []
## Stop this close before acting. Keep it inside the game's reach.
var act_distance_m: float = 1.2

var _walk: WaiGoTo3D


static func make(p_verbs: PackedStringArray, p_act_distance_m: float) -> WaiInteract3D:
	var b := WaiInteract3D.new()
	b.verbs = p_verbs
	b.act_distance_m = p_act_distance_m
	return b


func spec() -> Dictionary:
	return {
		"name": "interact",
		"description": "Walk up to an entity and then do one action on it. Ends with finished when the action happened, or failed with the reason (for example blocked on the way, or rejected by the rules).",
		"args": {"type": "object", "required": ["target", "verb"], "properties": {
			"target": {"type": "string", "description": "Entity id."},
			"verb": {"type": "string", "enum": Array(verbs)},
			"speed": {"type": "number", "exclusiveMinimum": 0},
		}},
	}


func check(a: Dictionary) -> String:
	if not a.get("verb", "") in verbs:
		return "verb must be one of %s" % [Array(verbs)]
	if not a.has("target"):
		return "target is required"
	return _walker(a).check(_walk_args(a))


func check_adjust(a: Dictionary) -> String:
	return "only speed can be adjusted" if a.keys() != ["speed"] else _walk.check_adjust(a)


func begin() -> void:
	_walk = _walker(args)
	_walk.args = _walk_args(args)
	_walk.begin()


func adjust(a: Dictionary) -> void:
	_walk.adjust(a)


func tick(delta: float) -> void:
	_walk.tick(delta)
	match _walk.status:
		Status.FAILED:
			fail(_walk.outcome["reason"], _walk.outcome)
		Status.FINISHED:
			var reason: String = host.submit.call(WaiIntent.make(args["verb"], {"target": args["target"]}))
			if reason == "":
				finish({"did": args["verb"], "target": args["target"]})
			else:
				fail("rejected", {"why": reason})


func end() -> void:
	_walk.end()


func progress() -> Dictionary:
	return _walk.progress()


func _walker(_a: Dictionary) -> WaiGoTo3D:
	var w := WaiGoTo3D.new()
	w.host = host
	return w


func _walk_args(a: Dictionary) -> Dictionary:
	var w := {"target": a["target"], "arrive_distance": act_distance_m}
	if a.has("speed"):
		w["speed"] = a["speed"]
	return w
