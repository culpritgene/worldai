class_name PilotRoomRules
extends WaiRuleset
## Pilot game for a mind steering a 3D body. Two rooms joined by a locked door;
## the goal is to put the gem on the pedestal in the far room. The body carries
## one thing at a time and can only touch what is within REACH_M.
##
## Logical state (who holds what, door, goal) lives here and changes only by
## events. Where things are is the scene's business, read through `world`.

const REACH_M := 1.6
const ITEMS: PackedStringArray = ["key", "gem"]
const DOOR := "door"
const PEDESTAL := "pedestal"
const GOAL := "Put the gem on the pedestal. The pedestal is in the far room, behind a locked door. You can carry one thing at a time."
## Event types worth telling the mind about in its next observation.
const NEWS: PackedStringArray = ["behavior.finished", "behavior.failed", "behavior.interrupted", "intent.rejected",
	"pilot_room.picked_up", "pilot_room.dropped", "pilot_room.door_opened", "pilot_room.gem_placed"]

## Read-only view of the scene. Needed to play, not to replay a log.
var world: WaiWorldQuery
## Seconds before an idle mind is asked again when nothing wakes it sooner.
var wake_s: float = 10.0


func game_id() -> String:
	return "pilot_room"


func is_realtime() -> bool:
	return true


func default_wake_s() -> float:
	return wake_s


func setup(_state: WaiWorldState, actor_ids: PackedStringArray, _rng: RandomNumberGenerator) -> Array[WaiEvent]:
	return [WaiEvent.make("pilot_room.setup", {"actors": Array(actor_ids), "items": Array(ITEMS)})]


func apply(state: WaiWorldState, e: WaiEvent) -> void:
	var d := state.data
	match e.type:
		"pilot_room.setup":
			d["holding"] = {}
			for a: String in e.payload["actors"]:
				d["holding"][a] = ""
			d["items"] = {}
			for i: String in e.payload["items"]:
				d["items"][i] = "floor"  # floor | held | used
			d["door_open"] = false
			d["gem_placed"] = false
		"pilot_room.picked_up":
			d["holding"][e.actor] = e.payload["item"]
			d["items"][e.payload["item"]] = "held"
		"pilot_room.dropped":
			d["holding"][e.actor] = ""
			d["items"][e.payload["item"]] = "floor"
		"pilot_room.door_opened":
			d["door_open"] = true
			d["holding"][e.actor] = ""
			d["items"]["key"] = "used"
		"pilot_room.gem_placed":
			d["gem_placed"] = true
			d["holding"][e.actor] = ""
			d["items"]["gem"] = "used"


func is_over(state: WaiWorldState) -> bool:
	return state.data.get("gem_placed", false)


func result(state: WaiWorldState) -> Dictionary:
	return {"success": state.data.get("gem_placed", false), "door_open": state.data.get("door_open", false)}


func holds_body(action: String) -> bool:
	return action in ["pick_up", "drop", "use"]


## Only what is legal this instant is offered; validate() checks again when it is used.
func available_actions(actor_id: String, state: WaiWorldState) -> Array[Dictionary]:
	var out: Array[Dictionary] = [{
		"name": "wait", "description": "Do nothing for now and let the running behaviour carry on.",
		"args": {"type": "object", "properties": {}},
	}]
	if state.data["holding"][actor_id] != "":
		out.append({"name": "drop", "description": "Put down what you are holding, at your feet.", "args": {"type": "object", "properties": {}}})
	for action: String in ["pick_up", "use"]:
		var targets: Array = []
		for id: String in Array(ITEMS) + [DOOR, PEDESTAL]:
			if validate(actor_id, WaiIntent.make(action, {"target": id}), state) == "":
				targets.append(id)
		if not targets.is_empty():
			out.append({
				"name": action,
				"description": "Pick up an item within reach." if action == "pick_up" else "Use something within reach: a door (with its key in hand) or the pedestal (with the gem in hand).",
				"args": {"type": "object", "required": ["target"], "properties": {"target": {"type": "string", "enum": targets}}},
			})
	return out


func validate(actor_id: String, intent: WaiIntent, state: WaiWorldState) -> String:
	var d := state.data
	var holding: String = d["holding"][actor_id]
	var target := str(intent.args.get("target", ""))
	match intent.action:
		"wait":
			return ""
		"drop":
			return "" if holding != "" else "you are not holding anything"
		"pick_up":
			if not target in ITEMS:
				return "%s cannot be picked up" % target
			if d["items"][target] != "floor":
				return "%s is not lying around any more" % target
			if holding != "":
				return "your hands are full (holding %s)" % holding
			return _reach(actor_id, target)
		"use":
			if target == DOOR:
				if d["door_open"]:
					return "the door is already open"
				if holding != "key":
					return "the door is locked; you need the key in hand"
			elif target == PEDESTAL:
				if holding != "gem":
					return "the pedestal is empty; you need the gem in hand"
			else:
				return "%s cannot be used" % target
			return _reach(actor_id, target)
	return "unknown action %s" % intent.action


func resolve(intents: Dictionary, state: WaiWorldState, _rng: RandomNumberGenerator) -> Array[WaiEvent]:
	var out: Array[WaiEvent] = []
	for actor_id: String in intents:
		var intent: WaiIntent = intents[actor_id]
		var target := str(intent.args.get("target", ""))
		match intent.action:
			"pick_up":
				out.append(WaiEvent.make("pilot_room.picked_up", {"item": target}, actor_id))
			"drop":
				var at := world.position_of(actor_id)
				out.append(WaiEvent.make("pilot_room.dropped", {"item": state.data["holding"][actor_id], "position": [snappedf(at.x, 0.01), 0.0, snappedf(at.z, 0.01)]}, actor_id))
			"use":
				out.append(WaiEvent.make("pilot_room.door_opened" if target == DOOR else "pilot_room.gem_placed", {"target": target}, actor_id))
	return out


## Typed parts: the goal as text, the scene as facts, and what happened since
## this actor was last asked.
func observe(actor_id: String, state: WaiWorldState, seen: Array[WaiEvent]) -> Dictionary:
	var d := state.data
	var entities: Array = []
	for id: String in Array(ITEMS) + [DOOR, PEDESTAL]:
		var ent := {"id": id, "kind": "item" if id in ITEMS else id}
		if id in ITEMS:
			ent["status"] = d["items"][id]
			if d["items"][id] != "floor":
				entities.append(ent)
				continue
		elif id == DOOR:
			ent["status"] = "open" if d["door_open"] else "locked"
		else:
			ent["status"] = "holds the gem" if d["gem_placed"] else "empty"
		var dist := world.distance(actor_id, id)
		ent["position"] = _xz(world.position_of(id))
		ent["distance_m"] = snappedf(dist, 0.1)
		ent["in_reach"] = dist <= REACH_M
		entities.append(ent)
	var news: Array = []
	for i in range(seen.size() - 1, -1, -1):
		var e := seen[i]
		if e.type == "decision.requested":
			break
		if e.type in NEWS:
			news.push_front(e.payload.merged({"event": e.type}))
	return {"parts": [
		{"type": "text", "text": GOAL},
		{"type": "facts", "facts": {
			"you": {"id": actor_id, "position": _xz(world.position_of(actor_id)), "holding": d["holding"][actor_id], "reach_m": REACH_M},
			"entities": entities,
		}},
		{"type": "events", "events": news},
	]}


func _reach(actor_id: String, target: String) -> String:
	var dist := world.distance(actor_id, target)
	return "" if dist <= REACH_M else "%s is %.1f m away; your reach is %.1f m" % [target, dist, REACH_M]


static func _xz(v: Vector3) -> Dictionary:
	return {"x": snappedf(v.x, 0.1), "z": snappedf(v.z, 0.1)}
