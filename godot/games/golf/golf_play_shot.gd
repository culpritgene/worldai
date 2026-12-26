class_name GolfPlayShot
extends WaiBehavior
## Walk to your ball, wait for your turn, take your stance, swing. The mind picks
## the club, aim and power; the body does the rest. A shortcut: go_to and swing
## do the same in two steps.

enum Stage { WALK, WAIT, SWING }

## Set by the match.
var rules: GolfRules
var state: WaiWorldState

var _stage := Stage.WALK
var _walk: WaiGoTo3D
var _swing: GolfSwing
var _t := 0.0


static func make(p_rules: GolfRules, p_state: WaiWorldState) -> GolfPlayShot:
	var b := GolfPlayShot.new()
	b.rules = p_rules
	b.state = p_state
	return b


func spec() -> Dictionary:
	return {
		"name": "play_shot",
		"description": "Shortcut for a normal shot: walk to your ball, wait for your turn and hit it. It takes a while, and you can talk meanwhile. Starting it again replaces the shot you had planned.",
		"args": {"type": "object", "additionalProperties": false, "required": ["club", "aim_deg", "power"], "properties": {
			"club": {"type": "string", "enum": Array(GolfPhysics.CLUB_NAMES)},
			"aim_deg": {"type": "number", "minimum": -180, "maximum": 180, "description": "0 is straight at the cup, positive is to the right of it."},
			"power": {"type": "number", "minimum": 0.01, "maximum": 1, "description": "Distance is roughly proportional to power."},
			"spin": {"type": "number", "minimum": -1, "maximum": 1, "description": "1 is full backspin (higher, stops short or draws back), -1 full topspin (lower, runs on). Default 0."},
			"curve": {"type": "number", "minimum": -1, "maximum": 1, "description": "Bends the flight: 1 to the right, -1 to the left. Default 0."},
		}}}


## Waiting for a person to take their turn may take minutes.
func default_timeout_s() -> float:
	return 3600.0


func check(a: Dictionary) -> String:
	if not GolfPhysics.CLUBS.has(a.get("club")):
		return "no such club"
	if not (is_num(a.get("aim_deg")) and is_num(a.get("power"))):
		return "aim_deg and power must be numbers"
	if float(a["power"]) <= 0.0 or float(a["power"]) > 1.0:
		return "power must be between 0 and 1"
	var why := GolfSwing.shape_problem(a)
	if why != "":
		return why
	return "" if rules.owes_shot(state, host.actor_id) else "you have no ball to play now"


func begin() -> void:
	_start_walk()


func _body() -> GolfBody:
	return host.body as GolfBody


func _ball() -> Vector2:
	return GolfRules.ball_at(state, host.actor_id)


## To the ball, but keep behind the back of anyone who plays first from close by.
func _start_walk() -> void:
	_stage = Stage.WALK
	var to := _ball() + (_body().at() - _ball()).limit_length(1.2) if _body().at().distance_to(_ball()) > 0.1 else _ball()
	var first := rules.turn(state)
	if first != "" and first != host.actor_id and GolfRules.ball_at(state, first).distance_to(_ball()) < 6.0:
		var line := Vector2.from_angle((rules.course(state).cup - GolfRules.ball_at(state, first)).angle())
		to = GolfRules.ball_at(state, first) + line.orthogonal() * -4.5 + line * 1.0
	elif first != "" and first != host.actor_id:
		to = aside(to, GolfRules.ball_at(state, first), rules.course(state).cup)
	_walk = GolfWalk.new()
	_walk.host = host
	var p := GolfCourse.to_3d(to.x, 0, to.y)
	_walk.args = {"x": p.x, "z": p.z, "arrive_distance": 0.6}
	_walk.begin()


## Off the line between a ball and the cup, where nobody wants to see a rival.
static func aside(p: Vector2, ball: Vector2, cup: Vector2, gap: float = 3.0) -> Vector2:
	var near := Geometry2D.get_closest_point_to_segment(p, ball, cup)
	if p.distance_to(near) >= gap:
		return p
	var side := (cup - ball).orthogonal().normalized()
	return near + side * (gap if (p - near).dot(side) >= 0.0 else -gap)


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
			elif rules.turn(state) == host.actor_id and body.at().distance_to(_ball()) > GolfRules.BALL_REACH - 0.2:
				_start_walk()
			elif rules.turn(state) == host.actor_id and _t > 0.5:
				_swing = GolfSwing.make(rules, state)
				_swing.host = host
				_swing.args = {"club": args["club"], "power": args["power"], "aim_deg": args["aim_deg"], "target": "cup", "spin": args.get("spin", 0.0), "curve": args.get("curve", 0.0)}
				_swing.begin()
				_go(Stage.SWING)
			else:
				_watch(delta)
		Stage.SWING:
			_swing.tick(delta)
			if _swing.status == Status.FINISHED:
				finish(_swing.outcome)
			elif _swing.status == Status.FAILED:
				fail(_swing.outcome["reason"], _swing.outcome)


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
	if _swing:
		_swing.end()
