class_name WaiJump3D
extends WaiBehavior
## One jump, in place or towards somewhere. The body decides what is in the way
## and where it lands; this only picks the leap.

const MAX_HEIGHT_M := 1.2
const MAX_DISTANCE_M := 4.0

var _start: Vector3


func spec() -> Dictionary:
	return {
		"name": "jump",
		"description": "Jump: up on the spot, or forward towards an entity (target) or a point (x, z).",
		"args": {"type": "object", "additionalProperties": false, "properties": {
			"height_m": {"type": "number", "minimum": 0.1, "maximum": MAX_HEIGHT_M, "description": "Default 0.5."},
			"distance_m": {"type": "number", "minimum": 0, "maximum": MAX_DISTANCE_M, "description": "How far to leap; default 0, on the spot. Needs a direction, or uses the way you face."},
			"target": {"type": "string"}, "x": {"type": "number"}, "z": {"type": "number"},
		}},
	}


func check(a: Dictionary) -> String:
	for k: String in ["height_m", "distance_m"]:
		if a.has(k) and (not is_num(a[k]) or float(a[k]) < 0.0):
			return "%s must be a number, 0 or more" % k
	return check_place(a) if names_place(a) else ""


func begin() -> void:
	var body := host.body as WaiBody3D
	_start = body.global_position
	var way := body.facing()
	if names_place(args):
		way = place(args) - _start
	way.y = 0.0
	var height := clampf(float(args.get("height_m", 0.5)), 0.1, MAX_HEIGHT_M)
	var up := sqrt(2.0 * body.gravity * height)
	var seconds := 2.0 * up / body.gravity
	body.jump(up, way.normalized() * clampf(float(args.get("distance_m", 0.0)), 0.0, MAX_DISTANCE_M) / seconds)
	host.commit.call(WaiEvent.make("body.jumped", {"height_m": snappedf(height, 0.01), "distance_m": args.get("distance_m", 0)}, host.actor_id))


func tick(delta: float) -> void:
	var body := host.body as WaiBody3D
	body.glide(delta)
	if not body.airborne():
		finish({"leapt_m": snappedf((body.global_position - _start).length(), 0.01)})


func end() -> void:
	(host.body as WaiBody3D).halt()
