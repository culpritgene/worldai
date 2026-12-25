class_name GolfPhysics
extends RefCounted
## Flies one ball from launch to rest on a GolfCourse. Deterministic, needs no
## scene and runs in milliseconds, so rules, tests, club charts and the scripted
## golfer all use the same flight. The view plays back the track it returns.

const DT := 1.0 / 120.0
const LAW_EVERY := 4      # steps between "tick" laws
const TRACK_EVERY := 8    # steps between track points (15 a second)
const TRACK_HZ := 15.0
const MAX_S := 40.0
const G := 9.81
const DRAG := 0.0042
const LIFT := 0.0016
const CAPTURE_SPEED := 7.0

## curve is chosen so that distance grows in proportion to power, rolling included:
## speed = full speed * power ^ curve.
const CLUBS := {
	"driver": {"speed": 66.0, "loft": 14.0, "curve": 0.69},
	"iron5": {"speed": 54.0, "loft": 22.0, "curve": 0.66},
	"iron8": {"speed": 44.0, "loft": 33.0, "curve": 0.65},
	"wedge": {"speed": 32.0, "loft": 50.0, "curve": 0.61},
	"putter": {"speed": 8.5, "loft": 0.0, "curve": 0.5},
}
const CLUB_NAMES: PackedStringArray = ["driver", "iron5", "iron8", "wedge", "putter"]

## Multipliers the world can change. 1.0 is normal.
const NORMAL := {"gravity": 1.0, "bounce": 1.0, "grip": 1.0, "club_power": 1.0}


## shot: {club, aim_deg (0 = straight at the cup, + = right), power 0..1}
## env: {wind: [along, right], physics: {...}, laws: [...], cup_radius, facts: {strokes, behind}}
## Returns {end: [along, right], outcome: holed|rest|water|out, surface, penalty, track: [[along, height, right]...],
## hits: [[seconds, what, speed]...] (for sound), laws_broken, laws_fired: [law names], seconds, carry}.
static func fly(course: GolfCourse, from: Vector2, shot: Dictionary, env: Dictionary) -> Dictionary:
	var phys: Dictionary = env["physics"]
	var club: Dictionary = CLUBS[shot["club"]]
	var lie := course.surface(from.x, from.y)
	var power := clampf(shot["power"], 0.0, 1.0)
	var speed: float = club["speed"] * pow(power, club["curve"]) * GolfCourse.SURFACE[lie]["power"] * sqrt(float(phys["club_power"]))
	var loft := deg_to_rad(club["loft"])
	var heading := (course.cup - from).angle() + deg_to_rad(shot["aim_deg"])
	var dir := Vector2.from_angle(heading)
	var pos := Vector3(from.x, course.height(from.x, from.y), from.y)  # (along, height, right)
	var vel := Vector3(dir.x * cos(loft), sin(loft), dir.y * cos(loft)) * speed
	var wind := Vector3(env["wind"][0], 0.0, env["wind"][1])
	var g: float = G * float(phys["gravity"])
	var cup_r: float = env["cup_radius"]
	var airborne: bool = club["loft"] > 0.0
	var laws := _compile(env["laws"])
	var state := {"bounces": 0, "fired": {}, "broken": {}, "hits": []}
	var track: Array = []
	var carry := -1.0
	var outcome := "rest"
	var step := 0
	vel = _run_laws(laws, "launch", course, pos, vel, 0.0, env, state)
	if vel.y > 0.5:
		airborne = true
	while step * DT < MAX_S:
		if step % TRACK_EVERY == 0:
			track.append(_point(pos))
		step += 1
		if step % LAW_EVERY == 0:
			vel = _run_laws(laws, "tick", course, pos, vel, step * DT, env, state)
			if not airborne and vel.y > 1.0:
				airborne = true
		var before := pos
		if airborne:
			var rel := vel - wind
			var s := rel.length()
			var acc := Vector3(0, -g, 0) - rel * (DRAG * s)
			acc.y += LIFT * s * Vector2(rel.x, rel.z).length() * minf(1.0, float(phys["gravity"]))
			vel += acc * DT
			pos += vel * DT
			var ground := course.height(pos.x, pos.z)
			if pos.y <= ground:
				pos.y = ground
				if carry < 0.0:
					carry = Vector2(pos.x, pos.z).distance_to(from)
				var kind := course.surface(pos.x, pos.z)
				_note_hit(state, step * DT, kind, vel.length())
				if kind == "water":
					outcome = "water"
					break
				var surf: Dictionary = GolfCourse.SURFACE[kind]
				var grad := course.slope(pos.x, pos.z)
				var n := Vector3(-grad.x, 1.0, -grad.y).normalized()
				var into := vel.dot(n)
				if into < 0.0:
					var tangent := vel - n * into
					var kept := clampf(surf["bounce"] * float(phys["bounce"]), 0.0, 1.05)
					vel = tangent * float(surf["slide"]) - n * into * kept
					state["bounces"] += 1
					vel = _run_laws(laws, "bounce", course, pos, vel, step * DT, env, state)
				if vel.dot(n) < 0.9:
					airborne = false
		else:
			var kind := course.surface(pos.x, pos.z)
			if kind == "water":
				_note_hit(state, step * DT, "water", vel.length())
				outcome = "water"
				break
			var grad := course.slope(pos.x, pos.z)
			var flat := Vector2(vel.x, vel.z)
			var pull := -grad * g
			var brake: float = GolfCourse.SURFACE[kind]["grip"] * g * float(phys["grip"])
			flat += pull * DT
			var s := flat.length()
			if s <= brake * DT or (s < 0.12 and pull.length() <= brake):
				if pull.length() <= brake:
					break
			flat -= flat.normalized() * minf(s, brake * DT)
			vel = Vector3(flat.x, 0.0, flat.y)
			pos += vel * DT
			pos.y = course.height(pos.x, pos.z)
		var struck := _hit_objects(course, pos, vel)
		if struck != vel and struck.dot(vel) < 0.98 * vel.length() * struck.length():
			_note_hit(state, step * DT, "object", vel.length())
		vel = struck
		if not airborne or pos.y - course.height(pos.x, pos.z) < 0.15:
			var near := Geometry2D.get_closest_point_to_segment(course.cup, Vector2(before.x, before.z), Vector2(pos.x, pos.z))
			if near.distance_to(course.cup) <= cup_r and vel.length() <= CAPTURE_SPEED:
				pos = Vector3(course.cup.x, course.height(course.cup.x, course.cup.y), course.cup.y)
				outcome = "holed"
				break
		if not course.inside(pos.x, pos.z):
			outcome = "out"
			break
	track.append(_point(pos))
	var end := Vector2(pos.x, pos.z)
	var penalty := 0
	if outcome == "rest":
		var law_end := _rest_laws(laws, course, end, step * DT, env, state)
		if law_end["end"] != end:
			end = law_end["end"]
			track.append(_point(Vector3(end.x, course.height(end.x, end.y), end.y)))
		penalty = law_end["penalty"]
		if end.distance_to(course.cup) <= cup_r and not law_end["fired"].is_empty():
			outcome = "holed"  # a law carried it home
	return {
		"end": [snappedf(end.x, 0.01), snappedf(end.y, 0.01)], "outcome": outcome,
		"surface": course.surface(end.x, end.y), "penalty": penalty, "track": track,
		"seconds": snappedf(step * DT, 0.01), "carry": snappedf(maxf(carry, 0.0), 0.1),
		"hits": state["hits"], "laws_fired": state["fired"].keys(), "laws_broken": state["broken"].keys(),
	}


## Where each club lands and stops on flat fairway in still air, under the physics
## in force. Both golfers get this chart.
static func club_chart(phys: Dictionary) -> Dictionary:
	var flat := GolfCourse.flat(380.0)
	var env := {"wind": [0.0, 0.0], "physics": phys, "laws": [], "cup_radius": 0.0, "facts": {}}
	var chart := {}
	for club in CLUB_NAMES:
		if club == "putter":
			var speed: float = CLUBS[club]["speed"] * sqrt(float(phys["club_power"]))
			var brake: float = GolfCourse.SURFACE["green"]["grip"] * G * float(phys["gravity"]) * float(phys["grip"])
			chart[club] = {"carry": 0, "total": snappedf(speed * speed / (2.0 * brake), 0.1)}
			continue
		var r := fly(flat, Vector2.ZERO, {"club": club, "aim_deg": 0.0, "power": 1.0}, env)
		chart[club] = {"carry": roundi(r["carry"]), "total": roundi(r["end"][0])}
	return chart


static func _note_hit(state: Dictionary, t: float, what: String, speed: float) -> void:
	if state["hits"].size() < 10 and speed > 1.0:
		state["hits"].append([snappedf(t, 0.01), what, snappedf(speed, 0.1)])


static func _point(p: Vector3) -> Array:
	return [snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)]


static func _compile(laws: Array) -> Dictionary:
	var by_trigger := {}
	for law: Dictionary in laws:
		by_trigger.get_or_add(law["trigger"], []).append(GolfRuleCode.compile(law))
	return by_trigger


static func _inputs(course: GolfCourse, pos: Vector3, vel: Vector3, t: float, env: Dictionary, state: Dictionary) -> Dictionary:
	var facts: Dictionary = env["facts"]
	var at := course.to_hole(Vector2(pos.x, pos.z))  # laws speak the hole's own coordinates
	var going := Vector2(vel.x, vel.z).rotated(-course.axis)
	var cup := course.to_hole(course.cup)
	return {
		"t": t, "along": at.x, "right": at.y, "height": pos.y - course.height(pos.x, pos.z),
		"v_along": going.x, "v_right": going.y, "v_up": vel.y, "speed": vel.length(),
		"cup_along": cup.x, "cup_right": cup.y, "dist": Vector2(pos.x, pos.z).distance_to(course.cup),
		"surface": course.surface(pos.x, pos.z), "bounces": state["bounces"],
		"strokes": facts.get("strokes", 1), "behind": facts.get("behind", 0),
	}


static func _run_laws(laws: Dictionary, trigger: String, course: GolfCourse, pos: Vector3, vel: Vector3, t: float, env: Dictionary, state: Dictionary) -> Vector3:
	for code: GolfRuleCode in laws.get(trigger, []):
		var name: String = code.law["name"]
		if state["broken"].has(name):
			continue
		var out: Variant = code.run(_inputs(course, pos, vel, t, env, state))
		if out == null:
			state["broken"][name] = true
		elif not (out as Dictionary).is_empty():
			state["fired"][name] = true
			var going := Vector2(vel.x, vel.z).rotated(-course.axis)
			going = Vector2(out.get("v_along", going.x), out.get("v_right", going.y)).rotated(course.axis)
			vel = Vector3(going.x, out.get("v_up", vel.y), going.y).limit_length(GolfRuleCode.MAX_SPEED)
	return vel


static func _rest_laws(laws: Dictionary, course: GolfCourse, end: Vector2, t: float, env: Dictionary, state: Dictionary) -> Dictionary:
	var penalty := 0
	var fired: Array = []
	for code: GolfRuleCode in laws.get("rest", []):
		var h := course.height(end.x, end.y)
		var out: Variant = code.run(_inputs(course, Vector3(end.x, h, end.y), Vector3.ZERO, t, env, state))
		if out == null:
			state["broken"][code.law["name"]] = true
			continue
		if (out as Dictionary).is_empty():
			continue
		state["fired"][code.law["name"]] = true
		fired.append(code.law["name"])
		penalty += clampi(roundi(out.get("penalty", 0.0)), -1, 2)
		var here := course.to_hole(end)
		var to := course.from_hole(Vector2(out.get("along", here.x), out.get("right", here.y)))
		if to.distance_to(end) > 0.001 and course.inside(to.x, to.y) and course.surface(to.x, to.y) != "water":
			end = to
	return {"end": end, "penalty": clampi(penalty, -1, 3), "fired": fired}


## Trees, rocks, walls and bumpers. Returns the new velocity; never moves the ball.
static func _hit_objects(course: GolfCourse, pos: Vector3, vel: Vector3) -> Vector3:
	for o: Dictionary in course.objects_near(pos.x, pos.z):
		var size: float = o["size"]
		var d := Vector2(pos.x - o["along"], pos.z - o["right"])
		if absf(d.x) > size + 4.0 or absf(d.y) > size + 4.0:
			continue
		var up: float = pos.y - course.height(o["along"], o["right"])
		var n := Vector3.ZERO
		var keep := 0.5
		match o["object"]:
			"tree":  # size = height; a trunk that stops the ball and leaves that slow it
				if d.length() < 0.06 * size and up < size * 0.45:
					n = Vector3(d.x, 0, d.y).normalized()
				elif Vector3(d.x, up - size * 0.68, d.y).length() < size * 0.32:
					vel *= 1.0 - 3.0 * DT
			"rock":  # size = radius
				if Vector3(d.x, up, d.y).length() < size:
					n = Vector3(d.x, maxf(up, 0.0), d.y).normalized()
			"bumper":  # size = radius
				if d.length() < size and up < 2.5:
					n = Vector3(d.x, 0, d.y).normalized()
					keep = 1.25
			"wall":  # size = length, across the line of play turned by angle_deg; 3 m high, 0.8 m thick
				var a := deg_to_rad(o.get("angle_deg", 0.0))
				var thick := d.rotated(-a)
				if absf(thick.y) < size * 0.5 and absf(thick.x) < 0.4 and up < 3.0:
					var side := Vector2(signf(thick.x) if thick.x != 0.0 else -1.0, 0).rotated(a)
					n = Vector3(side.x, 0, side.y)
		if n != Vector3.ZERO and vel.dot(n) < 0.0:
			vel -= n * vel.dot(n) * (1.0 + keep)
	return vel
