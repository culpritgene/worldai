class_name WaiBehavior
extends RefCounted
## "System 1": in-engine code that acts every physics tick with no model call
## (pathfinding, an approach-and-use routine, later a trained policy). A mind
## starts, adjusts and stops it with directives and hears back through reports.
##
## Subclasses override spec(), check(), begin(), tick() and call finish() or
## fail(). They touch the world only by driving host.body and by host.submit(),
## which runs the same role and rule checks as the mind's own intents.

enum Status { RUNNING, FINISHED, FAILED }

var host: WaiBehaviorHost
var args: Dictionary = {}
var status: Status = Status.RUNNING
## finish(): the result. fail(): {reason, ...detail}.
var outcome: Dictionary = {}


## {name, description, args (JSON Schema)}: offered to the mind as-is.
func spec() -> Dictionary:
	return {"name": "", "description": "", "args": {"type": "object", "properties": {}}}


## "" when these start arguments are usable right now, else a reason. Must not change anything.
func check(_args: Dictionary) -> String:
	return ""


## How long it may run when the mind sets no timeout_s.
func default_timeout_s() -> float:
	return WaiBehaviorHost.DEFAULT_TIMEOUT_S


func begin() -> void:
	pass


func tick(_delta: float) -> void:
	pass


## "" when these parameter changes are acceptable, else a reason.
func check_adjust(_changes: Dictionary) -> String:
	return "this behaviour has no adjustable parameters"


func adjust(_changes: Dictionary) -> void:
	pass


## Called once when the behaviour ends for any reason. Leave the body at rest.
func end() -> void:
	pass


## Small JSON-safe dict for throttled progress reports.
func progress() -> Dictionary:
	return {}


## Many behaviours take a place: an entity (`target`) or a point (`x`, `z`).
static func names_place(a: Dictionary) -> bool:
	return a.has("target") or a.has("x") or a.has("z")


func check_place(a: Dictionary) -> String:
	if a.has("target"):
		if typeof(a["target"]) != TYPE_STRING or not host.world.has_entity(a["target"]):
			return "unknown target %s" % [a["target"]]
		return "target is yourself" if a["target"] == host.actor_id else ""
	return "" if is_num(a.get("x")) and is_num(a.get("z")) else "give a target entity id, or both x and z"


func place(a: Dictionary) -> Vector3:
	if a.has("target"):
		return host.world.position_of(a["target"])
	return Vector3(float(a["x"]), host.body.global_position.y, float(a["z"]))


static func is_num(v: Variant) -> bool:
	return typeof(v) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(v))


func finish(result: Dictionary = {}) -> void:
	status = Status.FINISHED
	outcome = result


func fail(reason: String, detail: Dictionary = {}) -> void:
	status = Status.FAILED
	outcome = detail.merged({"reason": reason}, true)
