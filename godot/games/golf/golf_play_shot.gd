class_name GolfPlayShot
extends WaiBehavior
## Walk to your ball, wait for your turn, take your stance, swing. The mind picks
## the club, aim and power; the body does the rest. The stroke itself goes through
## host.submit(), so the rules decide whether it counts. A trained swing would
## replace this behaviour.

enum Stage { WALK, WAIT, SETTLE, BACK, DOWN, THROUGH }

## Set by the match.
var rules: GolfRules
var state: WaiWorldState

var _stage := Stage.WALK
var _walk: WaiGoTo3D
var _t := 0.0


static func make(p_rules: GolfRules, p_state: WaiWorldState) -> GolfPlayShot:
	var b := GolfPlayShot.new()
	b.rules = p_rules
	b.state = p_state
	return b


func spec() -> Dictionary:
	return {
		"name": "play_shot",
		"description": "Walk to your ball, wait for your turn and hit it. This is how you play; it takes a while, and you can talk meanwhile. Starting it again replaces the shot you had planned.",
		"args": {"type": "object", "additionalProperties": false, "required": ["club", "aim_deg", "power"], "properties": {
			"club": {"type": "string", "enum": Array(GolfPhysics.CLUB_NAMES)},
			"aim_deg": {"type": "number", "minimum": -180, "maximum": 180, "description": "0 is straight at the cup, positive is to the right of it."},
			"power": {"type": "number", "minimum": 0.01, "maximum": 1, "description": "Distance is roughly proportional to power."},
		}}}


## Waiting for a person to take their turn may take minutes.
func default_timeout_s() -> float:
	return 3600.0


func check(a: Dictionary) -> String:
	if not GolfPhysics.CLUBS.has(a.get("club")):
		return "no such club"
	if not (GolfRules._is_num(a.get("aim_deg")) and GolfRules._is_num(a.get("power"))):
		return "aim_deg and power must be numbers"
	if float(a["power"]) <= 0.0 or float(a["power"]) > 1.0:
		return "power must be between 0 and 1"
	return "" if rules.owes_shot(state, host.actor_id) else "you have no ball to play now"


func begin() -> void:
	_start_walk()


func _body() -> GolfBody:
	return host.body as GolfBody


func _ball() -> Vector2:
	return GolfRules.ball_at(state, host.actor_id)


func _heading() -> float:
	return (rules.course(state).cup - _ball()).angle() + deg_to_rad(float(args["aim_deg"]))


## To the ball, but keep behind the back of anyone who plays first from close by.
func _start_walk() -> void:
	_stage = Stage.WALK
	var to := _ball() + (_body().at() - _ball()).limit_length(1.8) if _body().at().distance_to(_ball()) > 0.1 else _ball()
	var first := rules.turn(state)
	if first != "" and first != host.actor_id and GolfRules.ball_at(state, first).distance_to(_ball()) < 6.0:
		var line := Vector2.from_angle((rules.course(state).cup - GolfRules.ball_at(state, first)).angle())
		to = GolfRules.ball_at(state, first) + line.orthogonal() * -4.5 + line * 1.0
	elif first != "" and first != host.actor_id:
		to = aside(to, GolfRules.ball_at(state, first), rules.course(state).cup)
	_walk = WaiGoTo3D.new()
	_walk.host = host
	var p := GolfCourse.to_3d(to.x, 0, to.y)
	_walk.args = {"x": p.x, "z": p.z, "arrive_distance": 0.6}
	_walk.begin()


## Off the line between a ball and the cup, where nobody wants to see a rival.
static func aside(p: Vector2, ball: Vector2, cup: Vector2) -> Vector2:
	var near := Geometry2D.get_closest_point_to_segment(p, ball, cup)
	if p.distance_to(near) >= 3.0:
		return p
	var side := (cup - ball).orthogonal().normalized()
	return near + side * (3.0 if (p - near).dot(side) >= 0.0 else -3.0)


func tick(delta: float) -> void:
	var body := _body()
	_t += delta
	match _stage:
		Stage.WALK:
			if state.data["balls"][host.actor_id]["moving"]:
				return  # watch it land first
			_walk.tick(delta)
			if _walk.status == Status.RUNNING:
				return
			_walk.end()
			if _walk.status == Status.FAILED and body.at().distance_to(_ball()) > 9.0:
				fail(_walk.outcome["reason"], _walk.outcome)
				return
			_go(Stage.WAIT)
		Stage.WAIT:
			if not rules.owes_shot(state, host.actor_id):
				finish({"note": "the ball no longer needs playing"})
			elif rules.turn(state) == host.actor_id and body.at().distance_to(_ball()) > 3.0:
				_start_walk()
			elif rules.turn(state) == host.actor_id and _t > 0.5:
				body.club = args["club"]
				body.swing = 0.0
				body.address(_ball(), _heading())
				_go(Stage.SETTLE)
			else:
				_watch(delta)
		Stage.SETTLE:
			if _t > 1.3:
				_go(Stage.BACK)
		Stage.BACK:
			body.swing = -smoothstep(0.0, GolfBody.SWING_S["back"], _t) * _length()
			if _t >= GolfBody.SWING_S["back"]:
				_go(Stage.DOWN)
		Stage.DOWN:
			body.swing = -_length() * (1.0 - pow(minf(1.0, _t / GolfBody.SWING_S["down"]), 2.0))
			if _t >= GolfBody.SWING_S["down"]:
				if rules.turn(state) != host.actor_id:
					finish({"note": "the ball no longer needs playing"})
					return
				var reason: String = host.submit.call(WaiIntent.make("swing", args))
				if reason != "":
					fail("rejected", {"why": reason})
					return
				_go(Stage.THROUGH)
		Stage.THROUGH:
			body.swing = _length() * smoothstep(0.0, GolfBody.SWING_S["through"], _t)
			if _t > 1.6:
				finish()


## A putt is a short swing.
func _length() -> float:
	return swing_length(args["club"], float(args["power"]))


static func swing_length(club: String, power: float) -> float:
	return 0.08 + 0.2 * power if club == "putter" else 0.45 + 0.55 * power


## While waiting, look at whoever is playing, or at the other golfer.
func _watch(delta: float) -> void:
	for id: String in (host.world as GolfPlaces).bodies:
		if id != host.actor_id:
			_body().face((host.world as GolfPlaces).bodies[id].at(), delta)
			return


func _go(s: Stage) -> void:
	_stage = s
	_t = 0.0


func end() -> void:
	_walk.end()
	_body().addressing = false
	_body().swing = 0.0
