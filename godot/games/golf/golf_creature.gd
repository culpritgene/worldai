class_name GolfCreature
extends RefCounted
## Something the World wrote: a program that runs while a hole is played, usually
## with a body on the course. Its source runs in WaiSandboxCode. This class holds
## the body and offers the functions below; they are all a program can do.
##
## Limits that keep a hole playable whatever the program says: a golfer who was
## knocked down or swallowed is left alone for a while (GolfBody.SAFE_S), effects
## need the creature to be near its victim, and noisy ones have a pause between.
## A program that fails is stopped and its error goes back to the World.

const LOOKS := ["dragon", "ufo", "ghost", "robot", "duck", "parts", "none"]
const SHAPES := ["box", "ball", "cylinder", "cone"]
const SOUNDS := ["roar", "fire", "boing", "whoosh", "knock", "splash", "world", "turn"]
const MAX_PARTS := 24
const TICK_S := 0.05
const TOP_SPEED := 14.0

## name -> number of parameters
const HOOKS := {"start": 0, "tick": 1, "touched": 1, "hit_by_ball": 2, "hit_by_club": 2, "heard": 2, "ball_launched": 1, "ball_bounced": 2, "ball_stopped": 1}
const HOOK_HELP := """start(): when a hole starts. tick(dt): 20 times a second. touched(who): a golfer touches its body, at most once a second.
hit_by_ball(who, speed): whose ball hit it. hit_by_club(who, power): a golfer swung a club at it, power 0 to 1. heard(who, text): a golfer spoke; text is in lower case.
ball_launched(who), ball_bounced(who, surface), ball_stopped(who)"""

## name -> [what it takes (as in WaiSandboxCode.BUILTINS), a typical answer, help]
const OFFERS := {
	"time": ["", 1.0, "time(): seconds since the hole started"],
	"rand": ["nn", 0.5, "rand(a, b): a random number between them"],
	"golfers": ["", ["player", "birdie"], "golfers(): list of names"],
	"pos": ["s", Vector2(50, 3), "pos(what): where \"me\", \"tee\", \"cup\", a golfer or \"<golfer>_ball\" is, as Vector2(along, right)"],
	"height_of": ["s", 0.0, "height_of(what): metres above the ground, for \"me\", a golfer or a ball"],
	"ground": ["v", 0.0, "ground(p): height of the land there"],
	"surface": ["v", "fairway", "surface(p): what the ground is there"],
	"ball_moves": ["s", false, "ball_moves(who)"],
	"ball_velocity": ["s", Vector2.ZERO, "ball_velocity(who): Vector2, m/s"],
	"ball_in_play": ["s", true, "ball_in_play(who): false once holed or picked up"],
	"turn": ["", "player", "turn(): who plays next, or \"\""],
	"strokes": ["s", 2, "strokes(who): on this hole"],
	"is_down": ["s", false, "is_down(who): lying on the ground, swallowed, or still being left alone after that"],
	"nearest_golfer": ["", "player", "nearest_golfer(): to itself, among those not down; \"\" if all are"],
	"walk_to": ["v?n", true, "walk_to(p, speed): keeps moving there until told otherwise; up to 14 m/s, golfers run 6.5"],
	"fly_to": ["vn?n", true, "fly_to(p, height, speed)"],
	"stop": ["", true, "stop()"],
	"teleport": ["v?n", true, "teleport(p, height)"],
	"face": ["v", true, "face(p)"],
	"set_size": ["n", true, "set_size(n): 0.3 to 8 m, roughly its body length over 2"],
	"set_colour": ["s", true, "set_colour(\"#rrggbb\"): tints it; \"\" takes the tint away"],
	"hide": ["a", true, "hide(true or false)"],
	"say": ["s", true, "say(text): the golfers hear and read it; once in 5 s"],
	"sound": ["s", true, "sound(name): roar, fire, boing, whoosh, knock, splash, world, turn"],
	"knock_down": ["s?v", true, "knock_down(golfer, velocity): flat on the ground for 2.5 s; must be near it"],
	"push": ["sv", true, "push(golfer, velocity): shoves them, they stay on their feet; must be near it"],
	"swallow": ["s?n", true, "swallow(golfer, seconds): gone for up to 6 s, then spat out beside it; must be near it"],
	"breathe_fire": ["v", true, "breathe_fire(p): a cone of flame towards p, about 4 m plus 3 m per size; burns golfers down and blows balls away; once in 2 s"],
	"push_ball": ["sv?n", true, "push_ball(who, velocity, up): sets a ball moving, resting or not; must be near it, once in 2 s per ball"],
	"grab_ball": ["s", true, "grab_ball(who): carries that ball along, 15 s at most; must be near it"],
	"drop_ball": ["?vn", true, "drop_ball(velocity, up)"],
	"holding": ["", "", "holding(): whose ball it carries, or \"\""],
	"wind": ["v", true, "wind(velocity): new wind for this hole; once in 5 s"],
	"gravity": ["n", true, "gravity(factor): 0.25 to 2, for this hole; once in 5 s"],
	"fine": ["sn", true, "fine(golfer, strokes): -1 to 1 strokes, once per golfer and hole"],
	"vanish": ["", true, "vanish(): gone for the rest of the hole"],
}

var name := ""
var spec: Dictionary
var director: GolfDirector
var at := Vector2.ZERO        # on the map
var height := 0.0             # of its feet above the ground
var size := 1.0
var yaw := 0.0                # direction it faces, on the map
var tint := ""
var hidden := false
var gone := false
var speed_now := 0.0
var holding := ""
var error := ""
var _code: WaiSandboxCode
var _goal := Vector2.ZERO
var _goal_height := 0.0
var _speed := 0.0
var _since_tick := 0.0
var _born := 0.0
var _held_for := 0.0
var _after: Dictionary = {}   # effect -> sim_time from which it is allowed again
var _fined: Dictionary = {}
var _busy := false


static func make(p_spec: Dictionary, p_director: GolfDirector) -> GolfCreature:
	var c := GolfCreature.new()
	c.spec = p_spec
	c.name = p_spec["name"]
	c.director = p_director
	var offered := {}
	for k: String in OFFERS:
		offered[k] = [Callable(c, "_do_" + k), OFFERS[k][0]]
	c._code = WaiSandboxCode.compile(p_spec["source"], offered)
	c.appear()
	return c


## "" when it may run, else what is wrong. Runs it once with made-up answers, so
## most mistakes come back to the World before anyone meets the thing.
static func problem(c: Dictionary) -> String:
	var stubs := {}
	for k: String in OFFERS:
		var typical: Variant = OFFERS[k][1]
		stubs[k] = [func(...a: Array) -> Variant: return typical.duplicate() if typeof(typical) == TYPE_ARRAY else typical, OFFERS[k][0]]
	var code := WaiSandboxCode.compile(str(c["source"]), stubs)
	if code.error != "":
		return code.error
	var hooks := 0
	for f: String in code.func_names():
		if HOOKS.has(f):
			hooks += 1
			if code.params_of(f) != HOOKS[f]:
				return "%s takes %d argument(s)" % [f, HOOKS[f]]
	if hooks == 0:
		return "it has none of the functions that are called: %s" % ", ".join(HOOKS.keys())
	if not code.start():
		return code.error
	var tries := {"start": [], "tick": [TICK_S], "touched": ["player"], "hit_by_ball": ["player", 20.0], "hit_by_club": ["player", 0.5],
		"heard": ["player", "hello"], "ball_launched": ["player"], "ball_bounced": ["player", "fairway"], "ball_stopped": ["player"]}
	for f: String in tries:
		if code.has_func(f):
			code.run(f, tries[f])
			if code.error != "":
				return "in %s, %s" % [f, code.error]
	return _parts_problem(c)


static func _parts_problem(c: Dictionary) -> String:
	if c["look"] != "parts":
		c.erase("parts")
		return ""
	var parts: Variant = c.get("parts")
	if typeof(parts) != TYPE_ARRAY or (parts as Array).is_empty() or (parts as Array).size() > MAX_PARTS:
		return "look parts needs 1 to %d parts" % MAX_PARTS
	var tidy: Array = []
	for p: Variant in parts:
		if typeof(p) != TYPE_DICTIONARY or not p.get("shape") in SHAPES:
			return "a part needs a shape: %s" % ", ".join(SHAPES)
		var clean := {"shape": p["shape"], "colour": str(p.get("colour", "#cccccc")) if Color.html_is_valid(str(p.get("colour", ""))) else "#cccccc"}
		for k: String in ["at", "size"]:
			var v: Variant = p.get(k)
			if typeof(v) != TYPE_ARRAY or (v as Array).size() != 3 or not (v as Array).all(func(n: Variant) -> bool: return GolfRules._is_num(n)):
				return "%s of a part must be three numbers" % k
			clean[k] = (v as Array).map(func(n: Variant) -> float: return clampf(n, -6.0 if k == "at" else 0.02, 6.0))
		tidy.append(clean)
	c["parts"] = tidy
	return ""


## Its place at the start of a hole.
func appear() -> void:
	at = Vector2(spec["along"], spec["right"])
	size = spec["size"]
	height = 0.0
	_goal = at
	_goal_height = 0.0
	yaw = PI + director.places.course.axis
	hidden = false
	gone = false
	tint = ""
	_speed = 0.0
	_born = director.runner.sim_time
	_fined.clear()
	_after.clear()
	_code.start()
	call_hook("start")


func bodiless() -> bool:
	return spec["look"] == "none"


## Can it be seen, touched and hit now?
func is_there() -> bool:
	return not bodiless() and not hidden and not gone and error == ""


func radius() -> float:
	return size * 0.9


## Its middle as (along, height, right).
func middle() -> Vector3:
	return Vector3(at.x, director.places.course.height(at.x, at.y) + height + size * 0.8, at.y)


func call_hook(hook: String, args: Array = []) -> void:
	if gone or error != "" or _busy or not _code.has_func(hook):
		return
	_busy = true  # what it does may come back to it; one thing at a time
	_code.run(hook, args)
	_busy = false
	if _code.error != "":
		error = _code.error
		_do_drop_ball()
		director.runner.commit(WaiEvent.make("golf.code_broke", {"name": name, "error": "in %s, %s" % [hook, error]}, director.rules.world_id))


func pass_time(dt: float) -> void:
	if gone or error != "":
		return
	var before := at
	var way := _goal - at
	if _speed > 0.0 and way.length() > 0.05:
		at += way.limit_length(_speed * dt)
		yaw = rotate_toward(yaw, way.angle(), dt * 5.0)
	height = move_toward(height, _goal_height, maxf(_speed, 3.0) * dt)
	speed_now = at.distance_to(before) / maxf(dt, 0.0001)
	if holding != "":
		_held_for += dt
		if _held_for > 15.0:
			_do_drop_ball()
	_since_tick += dt
	if _since_tick >= TICK_S:
		call_hook("tick", [_since_tick])
		_since_tick = 0.0
	if is_there():
		for g: String in director.places.bodies:
			var b: GolfBody = director.places.bodies[g]
			if b.swallowed == null and b.at().distance_to(at) < radius() + 0.35 and b.air < height + size * 1.8 and height < b.air + 1.8 and _may("touch_" + g, 1.0):
				call_hook("touched", [g])


## True when this has not happened for `pause` seconds.
func _may(what: String, pause: float) -> bool:
	if director.runner.sim_time < float(_after.get(what, 0.0)):
		return false
	_after[what] = director.runner.sim_time + pause
	return true


func _course() -> GolfCourse:
	return director.places.course


func _map(p: Vector2) -> Vector2:
	var m := _course().from_hole(p)
	return m.clamp(_course().low + Vector2.ONE, _course().high - Vector2.ONE)


func _way(v: Vector2) -> Vector2:
	return v.rotated(_course().axis)


func _golfer(who: String) -> GolfBody:
	return director.places.bodies.get(who)


## Near enough for claws and flames. What has no body reaches everywhere.
func _near(p: Vector2) -> bool:
	return bodiless() or p.distance_to(at) <= 3.0 + size * 2.5


func _do_time() -> float:
	return director.runner.sim_time - _born


func _do_rand(a: float, b: float) -> float:
	return director.chance.randf_range(a, b)


func _do_golfers() -> Array:
	return Array(director.rules.golfers)


func _do_pos(what: String) -> Vector2:
	return _course().to_hole(_spot(what))


func _spot(what: String) -> Vector2:
	match what:
		"me": return at
		"tee": return _course().tee
		"cup": return _course().cup
	if _golfer(what):
		return _golfer(what).at()
	var g := what.trim_suffix("_ball")
	return director.ball_position(g) if _golfer(g) else at


func _do_height_of(what: String) -> float:
	if _golfer(what):
		return _golfer(what).air
	var f: GolfFlight = director.flights.get(what.trim_suffix("_ball"))
	return f.up() if f else (height if what == "me" else 0.0)


func _do_ground(p: Vector2) -> float:
	var m := _map(p)
	return _course().height(m.x, m.y)


func _do_surface(p: Vector2) -> String:
	var m := _map(p)
	return _course().surface(m.x, m.y)


func _do_ball_moves(who: String) -> bool:
	return director.flights.has(who)


func _do_ball_velocity(who: String) -> Vector2:
	var f: GolfFlight = director.flights.get(who)
	return Vector2(f.vel.x, f.vel.z).rotated(-_course().axis) if f else Vector2.ZERO


func _do_ball_in_play(who: String) -> bool:
	return _golfer(who) != null and director.rules.owes_shot(director.runner.state, who)


func _do_turn() -> String:
	return director.rules.turn(director.runner.state)


func _do_strokes(who: String) -> int:
	return int(director.runner.state.data["balls"][who]["strokes"]) if _golfer(who) else 0


func _do_is_down(who: String) -> bool:
	return _golfer(who) != null and not _golfer(who).can_be_felled()


func _do_nearest_golfer() -> String:
	var best := ""
	for g: String in director.places.bodies:
		if _golfer(g).can_be_felled() and (best == "" or _golfer(g).at().distance_to(at) < _golfer(best).at().distance_to(at)):
			best = g
	return best


func _do_walk_to(p: Vector2, speed: float = 3.0) -> bool:
	return _do_fly_to(p, 0.0, speed)


func _do_fly_to(p: Vector2, up: float, speed: float = 5.0) -> bool:
	_goal = _map(p)
	_goal_height = clampf(up, 0.0, 40.0)
	_speed = clampf(speed, 0.0, TOP_SPEED)
	return true


func _do_stop() -> bool:
	_goal = at
	_goal_height = height
	return true


func _do_teleport(p: Vector2, up: float = 0.0) -> bool:
	at = _map(p)
	height = clampf(up, 0.0, 40.0)
	_goal = at
	_goal_height = height
	return true


func _do_face(p: Vector2) -> bool:
	var way := _map(p) - at
	if way.length() > 0.1:
		yaw = way.angle()
	return true


func _do_set_size(n: float) -> bool:
	size = clampf(n, 0.3, 8.0)
	return true


func _do_set_colour(c: String) -> bool:
	tint = c if Color.html_is_valid(c) else ""
	return true


func _do_hide(on: Variant) -> bool:
	hidden = bool(on)
	return true


func _do_say(text: String) -> bool:
	if text.strip_edges() == "" or not _may("say", 5.0):
		return false
	director.runner.commit(WaiEvent.make("golf.creature_said", {"name": name, "text": text.left(120)}, director.rules.world_id))
	return true


func _do_sound(what: String) -> bool:
	if not what in SOUNDS or not _may("sound", 0.8):
		return false
	_did("sound", {"sound": what})
	return true


## Seen and heard by whoever draws the game; minds need not hear of each.
func _did(what: String, more: Dictionary = {}) -> void:
	director.runner.commit(WaiEvent.make("golf.creature_did", {"name": name, "what": what}.merged(more), director.rules.world_id, []))


func _do_knock_down(who: String, velocity: Vector2 = Vector2.ZERO) -> bool:
	var b := _golfer(who)
	return b != null and _near(b.at()) and director.fell(who, name, "knocked_down", _way(velocity))


func _do_push(who: String, velocity: Vector2) -> bool:
	var b := _golfer(who)
	if b == null or not _near(b.at()) or b.swallowed != null or not _may("push_" + who, 1.0):
		return false
	b.shove = _way(velocity).limit_length(12.0)
	return true


func _do_swallow(who: String, seconds: float = 4.0) -> bool:
	var b := _golfer(who)
	return b != null and is_there() and _near(b.at()) and director.fell(who, name, "swallowed", Vector2.ZERO, clampf(seconds, 1.0, 6.0), self)


func _do_breathe_fire(p: Vector2) -> bool:
	if not _may("fire", 2.0):
		return false
	_do_face(p)
	var way := (_map(p) - at).normalized()
	var reach := 4.0 + 3.0 * size
	_did("fire", {"toward": snappedf(way.angle(), 0.01), "reach": snappedf(reach, 0.1)})
	var burns := func(q: Vector2) -> bool:
		var d := q - at
		return d.length() < reach and (d.length() < size or absf(angle_difference(d.angle(), way.angle())) < 0.5)
	for g: String in director.places.bodies:
		if burns.call(_golfer(g).at()) and _golfer(g).air < height + size * 2.0:
			director.fell(g, name, "burnt", way * 5.0)
		if director.can_knock(g) and burns.call(director.ball_position(g)):
			director.knock_ball(g, name, Vector3(way.x * 9.0, 4.0, way.y * 9.0))
	return true


func _do_push_ball(who: String, velocity: Vector2, up: float = 0.0) -> bool:
	if not director.can_knock(who) or not _near(director.ball_position(who)) or not _may("ball_" + who, 2.0):
		return false
	var v := _way(velocity)
	return director.knock_ball(who, name, Vector3(v.x, up, v.y).limit_length(45.0))


func _do_grab_ball(who: String) -> bool:
	if holding != "" or not is_there() or not director.can_knock(who) or not _near(director.ball_position(who)) or not _may("grab_" + who, 20.0):
		return false
	if not director.knock_ball(who, name, Vector3.ZERO):
		return false
	holding = who
	_held_for = 0.0
	director.flights[who].held_by = self
	return true


func _do_drop_ball(velocity: Vector2 = Vector2.ZERO, up: float = 0.0) -> bool:
	if holding == "":
		return false
	var f: GolfFlight = director.flights.get(holding)
	if f:
		var v := _way(velocity)
		f.held_by = null
		f.dropped = true
		f.knock(Vector3(v.x, up + 0.6, v.y).limit_length(45.0), name)
		f.airborne = true
	holding = ""
	return true


func _do_holding() -> String:
	return holding


func _do_wind(v: Vector2) -> bool:
	if not _may("weather", 5.0):
		return false
	var w := _way(v).limit_length(18.0)
	director.runner.commit(WaiEvent.make("golf.changed", {"change": {"op": "wind", "speed": snappedf(w.length(), 0.1), "toward_deg": snappedf(rad_to_deg(w.angle()), 0.1)}, "by": name}, director.rules.world_id))
	return true


func _do_gravity(x: float) -> bool:
	if not _may("weather", 5.0):
		return false
	director.runner.commit(WaiEvent.make("golf.changed", {"change": {"op": "physics", "what": "gravity", "value": snappedf(clampf(x, 0.25, 2.0), 0.01)}, "by": name}, director.rules.world_id))
	return true


func _do_fine(who: String, n: float) -> bool:
	var strokes := clampi(roundi(n), -1, 1)
	if _golfer(who) == null or strokes == 0 or _fined.has(who) or not director.rules.owes_shot(director.runner.state, who):
		return false
	_fined[who] = true
	director.runner.commit(WaiEvent.make("golf.fined", {"golfer": who, "strokes": strokes, "by": name}, director.rules.world_id))
	return true


func _do_vanish() -> bool:
	_do_drop_ball()
	gone = true
	_did("vanish")
	return true
