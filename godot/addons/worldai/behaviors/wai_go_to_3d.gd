class_name WaiGoTo3D
extends WaiBehavior
## Walk to an entity or a point along the world's navigation path. Re-plans
## while it walks, so it follows moving targets. Reports failed with reason
## "no_path", "unreachable" (the path ends short of the goal) or "blocked"
## (something not on the navigation map is in the way; `by` names it if known).

const REPLAN_S := 0.5
const STUCK_S := 1.0
const STUCK_MOVE_M := 0.1
const WAYPOINT_M := 0.25

var default_arrive_m: float = 1.0

var _speed := 0.0
var _arrive := 0.0
var _path := PackedVector3Array()
var _next := 0
var _replan_in := 0.0
var _stuck_t := 0.0
var _stuck_from := Vector3.ZERO


func spec() -> Dictionary:
	return {
		"name": "go_to",
		"description": "Walk to an entity (target) or a point (x, z), finding a path around walls. Ends with finished on arrival, or failed with a reason such as blocked (and by what), no_path or timeout.",
		"args": {"type": "object", "properties": {
			"target": {"type": "string", "description": "Entity id to walk to."},
			"x": {"type": "number"}, "z": {"type": "number"},
			"speed": {"type": "number", "exclusiveMinimum": 0, "description": "Metres per second; defaults to the body's top speed."},
			"arrive_distance": {"type": "number", "exclusiveMinimum": 0, "description": "Stop this close to the goal, in metres."},
		}},
	}


func check(a: Dictionary) -> String:
	if a.has("target"):
		if typeof(a["target"]) != TYPE_STRING or not host.world.has_entity(a["target"]):
			return "unknown target %s" % [a["target"]]
		if a["target"] == host.actor_id:
			return "target is yourself"
	elif not (_is_num(a.get("x")) and _is_num(a.get("z"))):
		return "give a target entity id, or both x and z"
	return check_adjust(a)


func check_adjust(a: Dictionary) -> String:
	for k: String in ["speed", "arrive_distance"]:
		if a.has(k) and (not _is_num(a[k]) or float(a[k]) <= 0.0):
			return "%s must be a positive number" % k
	return ""


func begin() -> void:
	var b := host.body as WaiBody3D
	_speed = b.max_speed
	_arrive = default_arrive_m
	adjust(args)
	_stuck_from = b.global_position
	_replan()


func adjust(a: Dictionary) -> void:
	if a.has("speed"):
		_speed = minf(float(a["speed"]), (host.body as WaiBody3D).max_speed)
	if a.has("arrive_distance"):
		_arrive = float(a["arrive_distance"])


func tick(delta: float) -> void:
	var b := host.body as WaiBody3D
	var pos := b.global_position
	var remaining := _flat(_goal() - pos).length()
	if remaining <= _arrive:
		finish({"distance_to_goal": snappedf(remaining, 0.01)})
		return
	_replan_in -= delta
	if _replan_in <= 0.0:
		_replan()
	if _path.is_empty():
		fail("no_path")
		return
	while _next < _path.size() - 1 and _flat(_path[_next] - pos).length() < WAYPOINT_M:
		_next += 1
	var leg := _flat(_path[_next] - pos)
	if _next == _path.size() - 1 and leg.length() < 0.1:
		fail("unreachable", {"distance_to_goal": snappedf(remaining, 0.01)})
		return
	b.drive(leg.normalized() * _speed, delta)
	_stuck_t += delta
	if _stuck_t >= STUCK_S:
		if (b.global_position - _stuck_from).length() < STUCK_MOVE_M * minf(1.0, _speed):
			var detail := {"distance_to_goal": snappedf(remaining, 0.01)}
			var by := host.world.entity_of(b.blocker())
			if by != "":
				detail["by"] = by
			fail("blocked", detail)
		_stuck_t = 0.0
		_stuck_from = b.global_position


func end() -> void:
	(host.body as WaiBody3D).halt()


func progress() -> Dictionary:
	return {"distance_to_goal": snappedf(_flat(_goal() - host.body.global_position).length(), 0.01)}


func _goal() -> Vector3:
	if args.has("target"):
		return host.world.position_of(args["target"])
	return Vector3(float(args["x"]), host.body.global_position.y, float(args["z"]))


func _replan() -> void:
	_path = host.world.path(host.body.global_position, _goal())
	_next = 0
	_replan_in = REPLAN_S


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


static func _is_num(v: Variant) -> bool:
	return typeof(v) in [TYPE_INT, TYPE_FLOAT]
