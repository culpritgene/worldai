class_name GolfKick
extends WaiBehavior
## Walk to a resting ball, yours or anyone's, and kick it. It is played from where
## it comes to rest, and the kicker pays a stroke.

var rules: GolfRules
var state: WaiWorldState
var _walk: WaiGoTo3D
var _t := -1.0


static func make(p_rules: GolfRules, p_state: WaiWorldState) -> GolfKick:
	var b := GolfKick.new()
	b.rules = p_rules
	b.state = p_state
	return b


func spec() -> Dictionary:
	return {
		"name": "kick",
		"description": "Walk to a resting ball and kick it, up to about 6 m on fairway and 20 m on a green, towards an entity (target) or a point (x, z). Costs you %d stroke, whoever the ball belongs to. Not for a ball on the tee." % GolfRules.KICK_COST,
		"args": {"type": "object", "additionalProperties": false, "required": ["ball", "power"], "properties": {
			"ball": {"type": "string", "description": "Whose ball: a golfer's id."},
			"power": {"type": "number", "minimum": 0.1, "maximum": 1},
			"target": {"type": "string"}, "x": {"type": "number"}, "z": {"type": "number"},
			"aim_deg": {"type": "number", "minimum": -180, "maximum": 180, "description": "Turn the direction by this much; positive is to the right."},
		}},
	}


func default_timeout_s() -> float:
	return 120.0


func check(a: Dictionary) -> String:
	if not str(a.get("ball", "")) in rules.golfers:
		return "no such golfer"
	if not is_num(a.get("power")) or (a.has("aim_deg") and not is_num(a["aim_deg"])):
		return "power and aim_deg must be numbers"
	if not rules.owes_shot(state, a["ball"]) or int(state.data["balls"][a["ball"]]["strokes"]) == 0:
		return "that ball is not lying on the course"
	return check_place(a) if names_place(a) else ""


func _ball() -> Vector2:
	return GolfRules.ball_at(state, args["ball"])


func _heading() -> float:
	var way := GolfCourse.to_map(place(args)) - _ball() if names_place(args) else GolfCourse.to_map(host.body.facing())
	return way.angle() + deg_to_rad(float(args.get("aim_deg", 0.0)))


func begin() -> void:
	_walk = GolfWalk.new()
	_walk.host = host
	var p := GolfCourse.to_3d(_ball().x, 0, _ball().y)
	_walk.args = {"x": p.x, "z": p.z, "arrive_distance": 1.1}
	_walk.begin()


func tick(delta: float) -> void:
	var body := host.body as GolfBody
	if _t < 0.0:
		_walk.tick(delta)
		if _walk.status == Status.RUNNING:
			return
		_walk.end()
		if body.at().distance_to(_ball()) > GolfRules.KICK_REACH:
			fail("blocked", {"distance_to_ball": snappedf(body.at().distance_to(_ball()), 0.1)})
			return
		_t = 0.0
		body.do_gesture("kick")
	_t += delta
	body.face(_ball() + Vector2.from_angle(_heading()), delta)
	if _t >= 0.45:
		var why: String = host.submit.call(WaiIntent.make("kick", {"ball": args["ball"], "heading": _heading(), "power": args["power"]}))
		if why != "":
			fail("rejected", {"why": why})
		else:
			finish({"kicked": args["ball"]})


func end() -> void:
	if _walk:
		_walk.end()
