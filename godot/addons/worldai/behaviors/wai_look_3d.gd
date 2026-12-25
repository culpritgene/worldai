class_name WaiLook3D
extends WaiBehavior
## Turn on the spot to face something. Whoever sees through the body's eyes
## (WaiEyes) sees that way next.

const CLOSE_RAD := 0.04

var _way: Vector3


func spec() -> Dictionary:
	return {
		"name": "look",
		"description": "Turn to face an entity (target) or a point (x, z), or by an angle (turn_deg), to see what is there.",
		"args": {"type": "object", "additionalProperties": false, "properties": {
			"target": {"type": "string"}, "x": {"type": "number"}, "z": {"type": "number"},
			"turn_deg": {"type": "number", "minimum": -180, "maximum": 180, "description": "From the way you look now; positive is to the right."},
		}},
	}


func check(a: Dictionary) -> String:
	if a.has("turn_deg") and not names_place(a):
		return "" if is_num(a["turn_deg"]) else "turn_deg must be a number"
	return check_place(a)


func begin() -> void:
	var body := host.body as WaiBody3D
	if names_place(args):
		_way = place(args) - body.global_position
	else:
		_way = body.gaze().rotated(Vector3.UP, -deg_to_rad(float(args["turn_deg"])))
	_way.y = 0.0
	if _way.length() < 0.05:
		_way = body.facing()


func tick(delta: float) -> void:
	var body := host.body as WaiBody3D
	body.turn_to(_way, delta)
	if body.facing().angle_to(_way) < CLOSE_RAD:
		finish()
