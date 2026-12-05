class_name WaiEvent
extends RefCounted
## One committed, immutable fact about the world: the unit of the event log.
## See protocol/event.schema.json. Payload values must be JSON-safe.

const PUBLIC := "public"

var seq: int = -1
var tick: int = 0
var wall_ms: int = 0
var type: String = ""
var actor: String = ""
var cause: int = -1
## "public" or an Array of actor ids.
var visibility: Variant = PUBLIC
var payload: Dictionary = {}


static func make(p_type: String, p_payload: Dictionary = {}, p_actor: String = "",
		p_visibility: Variant = PUBLIC, p_cause: int = -1) -> WaiEvent:
	var e := WaiEvent.new()
	e.type = p_type
	e.payload = p_payload
	e.actor = p_actor
	e.visibility = p_visibility
	e.cause = p_cause
	return e


func is_visible_to(actor_id: String) -> bool:
	if typeof(visibility) == TYPE_STRING:
		return visibility == PUBLIC
	return actor_id in visibility


func to_dict() -> Dictionary:
	return {
		"seq": seq, "tick": tick, "wall_ms": wall_ms, "type": type, "actor": actor,
		"cause": cause, "visibility": visibility, "payload": payload,
	}


static func from_dict(d: Dictionary) -> WaiEvent:
	var e := WaiEvent.new()
	e.seq = int(d.get("seq", -1))
	e.tick = int(d.get("tick", 0))
	e.wall_ms = int(d.get("wall_ms", 0))
	e.type = str(d.get("type", ""))
	e.actor = str(d.get("actor", ""))
	e.cause = int(d.get("cause", -1))
	var v: Variant = d.get("visibility", PUBLIC)
	e.visibility = v if typeof(v) == TYPE_STRING else Array(v)
	e.payload = d.get("payload", {})
	return e
