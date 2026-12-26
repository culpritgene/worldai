class_name GolfSwing
extends WaiBehavior
## Swing a club anywhere, in any direction. If your own ball lies within reach
## and it is your turn, that is a stroke, judged by the rules. Otherwise the club
## moves no ball, but a creature of the World's in its way feels it.

enum Stage { SETTLE, BACK, DOWN, THROUGH }

const REACH_M := GolfRules.BALL_REACH

var rules: GolfRules
var state: WaiWorldState
var _stage := Stage.SETTLE
var _t := 0.0
var _heading := 0.0
var _at_ball := false


static func make(p_rules: GolfRules, p_state: WaiWorldState) -> GolfSwing:
	var b := GolfSwing.new()
	b.rules = p_rules
	b.state = p_state
	return b


func spec() -> Dictionary:
	return {
		"name": "swing",
		"description": "Swing a club where you stand, towards an entity (target) or a point (x, z), or the way you face. With your ball within %.1f m on your turn it is a stroke; anywhere else it moves no ball, but it hits a creature within reach." % REACH_M,
		"args": {"type": "object", "additionalProperties": false, "required": ["club", "power"], "properties": {
			"club": {"type": "string", "enum": Array(GolfPhysics.CLUB_NAMES)},
			"power": {"type": "number", "minimum": 0.01, "maximum": 1},
			"target": {"type": "string"}, "x": {"type": "number"}, "z": {"type": "number"},
			"aim_deg": {"type": "number", "minimum": -180, "maximum": 180, "description": "Turn the direction by this much; positive is to the right."},
			"spin": {"type": "number", "minimum": -1, "maximum": 1, "description": "1 is full backspin (higher, stops short or draws back), -1 full topspin (lower, runs on). Default 0."},
			"curve": {"type": "number", "minimum": -1, "maximum": 1, "description": "Bends the flight: 1 to the right, -1 to the left. Default 0."},
		}},
	}


func check(a: Dictionary) -> String:
	if not GolfPhysics.CLUBS.has(a.get("club")):
		return "no such club"
	if not is_num(a.get("power")) or float(a["power"]) <= 0.0 or float(a["power"]) > 1.0:
		return "power must be between 0 and 1"
	if a.has("aim_deg") and not is_num(a["aim_deg"]):
		return "aim_deg must be a number"
	var why := shape_problem(a)
	if why != "":
		return why
	return check_place(a) if names_place(a) else ""


static func shape_problem(a: Dictionary) -> String:
	for k: String in ["spin", "curve"]:
		if a.has(k) and not (is_num(a[k]) and absf(a[k]) <= 1.0):
			return "%s must be between -1 and 1" % k
	return ""


func begin() -> void:
	var body := host.body as GolfBody
	var ball := GolfRules.ball_at(state, host.actor_id)
	_at_ball = rules.turn(state) == host.actor_id and body.at().distance_to(ball) <= REACH_M
	var facing := GolfCourse.to_map(body.facing())
	var from := ball if _at_ball else body.at() + facing * 0.85
	var way := facing
	if names_place(args):
		way = GolfCourse.to_map(place(args)) - from
	_heading = way.angle() + deg_to_rad(float(args.get("aim_deg", 0.0)))
	body.club = args["club"]
	body.swing = 0.0
	if _at_ball:
		body.address(ball, _heading)
	else:
		body.address_air(_heading)


func tick(delta: float) -> void:
	var body := host.body as GolfBody
	var size := length_of(args["club"], float(args["power"]))
	_t += delta
	match _stage:
		Stage.SETTLE:
			if _t > 1.2:
				_go(Stage.BACK)
		Stage.BACK:
			body.swing = -smoothstep(0.0, GolfBody.SWING_S["back"], _t) * size
			if _t >= GolfBody.SWING_S["back"]:
				_go(Stage.DOWN)
		Stage.DOWN:
			body.swing = -size * (1.0 - pow(minf(1.0, _t / GolfBody.SWING_S["down"]), 2.0))
			if _t >= GolfBody.SWING_S["down"]:
				_impact()
				_go(Stage.THROUGH)
		Stage.THROUGH:
			body.swing = size * smoothstep(0.0, GolfBody.SWING_S["through"], _t)
			if _t > 1.6:
				finish({"hit": "your ball" if _at_ball else "nothing"})


func _impact() -> void:
	if _at_ball and rules.turn(state) == host.actor_id:
		var line := (rules.course(state).cup - GolfRules.ball_at(state, host.actor_id)).angle()
		var why: String = host.submit.call(WaiIntent.make("swing", {
			"club": args["club"], "power": args["power"], "aim_deg": rad_to_deg(wrapf(_heading - line, -PI, PI)),
			"spin": args.get("spin", 0.0), "curve": args.get("curve", 0.0)}))
		if why != "":
			fail("rejected", {"why": why})
		return
	_at_ball = false
	host.commit.call(WaiEvent.make("golf.swung", {"club": args["club"], "power": args["power"], "hit": "nothing"}, host.actor_id))


## A putt is a short swing.
static func length_of(club: String, power: float) -> float:
	return 0.08 + 0.2 * power if club == "putter" else 0.45 + 0.55 * power


func _go(s: Stage) -> void:
	_stage = s
	_t = 0.0


func end() -> void:
	var body := host.body as GolfBody
	body.addressing = false
	body.swing = 0.0
