class_name GolfFlight
extends RefCounted
## One ball in motion, moved step by step. A rehearsal runs it to the end at once
## on an empty course (GolfPhysics.fly). In a match GolfDirector steps it as time
## passes and lets it run into whoever and whatever is there at that moment.

const DT := 1.0 / 120.0
const LAW_EVERY := 4      # steps between "tick" laws
const TRACK_EVERY := 8    # steps between track points (15 a second)
const MAX_S := 40.0
const G := 9.81
const DRAG := 0.0042
const LIFT := 0.0016
const BEND := 0.036       # sideways pull of a full curve, per m/s
const BOOST_MPS2 := 11.0
const FAN_MPS2 := 13.0

var course: GolfCourse
var env: Dictionary
var pos: Vector3          # (along, height, right)
var vel: Vector3
var t := 0.0
## "" while it moves, then holed, rest, water, lava or out.
var outcome := ""
var penalty := 0
var from: Vector2
var track: Array = []     # [[along, height, right]...], 15 a second
var hits: Array = []      # [[seconds, what, speed]...], for sound
var bounces := 0
var fired: Dictionary = {}
var broken: Dictionary = {}
var carry := -1.0
var airborne := false
var spin := 0.0           # what is left of it: 1 full backspin, -1 full topspin
var curve := 0.0          # 1 bends as far right as this club can, -1 left
## What set it off: stroke, kick, ball or a creature's name.
var how := "stroke"
## A creature that carries the ball; while it does, nothing else moves it.
var held_by: GolfCreature
## Set down by a creature: only a stroke can hole a ball, so this one stops at the lip.
var dropped := false
var before: Vector3       # where it was one physics tick ago, for smooth drawing
var _step := 0
var _laws: Dictionary = {}
var _pause := 0.0         # until then no ramp or portal takes the ball again


## shot: {club, aim_deg (0 = straight at the cup, + = right), power 0..1, spin and curve -1..1}
static func stroke(p_course: GolfCourse, p_from: Vector2, shot: Dictionary, p_env: Dictionary) -> GolfFlight:
	var club: Dictionary = GolfPhysics.CLUBS[shot["club"]]
	var phys: Dictionary = p_env["physics"]
	var lie := p_course.surface(p_from.x, p_from.y)
	var speed: float = club["speed"] * pow(clampf(shot["power"], 0.0, 1.0), club["response"]) * GolfPhysics.lie_power(shot["club"], lie) * sqrt(float(phys["club_power"]) * (1.0 if shot["club"] == "putter" else float(p_course.play["reach"])))
	var loft := deg_to_rad(club["loft"])
	var dir := Vector2.from_angle((p_course.cup - p_from).angle() + deg_to_rad(shot["aim_deg"]))
	var f := launch(p_course, p_from, Vector3(dir.x * cos(loft), sin(loft), dir.y * cos(loft)) * speed, p_env)
	f.spin = clampf(shot.get("spin", 0.0), -1.0, 1.0) * float(club["spin"])
	f.curve = clampf(shot.get("curve", 0.0), -1.0, 1.0) * float(club["bend"])
	f.airborne = club["loft"] > 0.0
	f.vel = f._run_laws("launch", f.vel)
	f.airborne = f.airborne or f.vel.y > 0.5
	return f


## A ball set moving by anything but a club. velocity: (along, up, right).
static func launch(p_course: GolfCourse, p_from: Vector2, velocity: Vector3, p_env: Dictionary) -> GolfFlight:
	var f := GolfFlight.new()
	f.course = p_course
	f.env = p_env
	f.from = p_from
	f.pos = Vector3(p_from.x, p_course.height(p_from.x, p_from.y), p_from.y)
	f.vel = velocity
	f.airborne = velocity.y > 0.5
	f._pause = 1.5 if p_course.portal_at(p_from) else 0.0  # leave the portal it lies in
	for law: Dictionary in p_env["laws"]:
		f._laws.get_or_add(law["trigger"], []).append(GolfRuleCode.compile(law))
	return f


func at() -> Vector2:
	return Vector2(pos.x, pos.z)


func up() -> float:
	return pos.y - course.height(pos.x, pos.z)


## Give it a new velocity from outside, for instance off a golfer's shoulder.
func knock(velocity: Vector3, what: String) -> void:
	note_hit(what, vel.length())
	vel = velocity.limit_length(GolfRuleCode.MAX_SPEED)
	if vel.y > 0.5:
		airborne = true


## One time step. Does nothing once the ball has an outcome.
func advance() -> void:
	if outcome != "":
		return
	if _step % TRACK_EVERY == 0:
		track.append(_point())
	_step += 1
	t = _step * DT
	if _step % LAW_EVERY == 0:
		vel = _run_laws("tick", vel)
		if not airborne and vel.y > 1.0:
			airborne = true
	var before := pos
	if airborne:
		_fly()
	else:
		_roll()
	if outcome == "":
		var struck := _hit_objects()
		if struck != vel and struck.dot(vel) < 0.98 * vel.length() * struck.length():
			note_hit("object", vel.length())
		vel = struck
		var cup := course.cup
		if not airborne or up() < 0.15:
			var near := Geometry2D.get_closest_point_to_segment(cup, Vector2(before.x, before.z), at())
			if near.distance_to(cup) <= float(env["cup_radius"]) and vel.length() <= _capture(near.distance_to(cup)) and at().distance_to(Vector2(before.x, before.z)) < 3.0:
				if dropped:
					cup += Vector2(before.x - cup.x, before.z - cup.y).normalized() * (float(env["cup_radius"]) + 0.3)
				pos = Vector3(cup.x, course.height(cup.x, cup.y), cup.y)
				outcome = "rest" if dropped else "holed"
		if outcome == "" and not course.inside(pos.x, pos.z):
			outcome = "out"
	if outcome == "" and t >= MAX_S:
		outcome = "rest"
	if outcome != "":
		_finish()


## The fastest ball the cup takes when it passes this far from its middle.
func _capture(off: float) -> float:
	var most: float = course.play["capture"]
	return most * (1.0 - 0.75 * pow(off / float(env["cup_radius"]), 2.0)) if course.play["lip"] else most


func _fly() -> void:
	var g: float = G * float(env["physics"]["gravity"])
	var climb := clampf(0.5 + up() / 24.0, 0.5, 1.6) if course.play["wind_climbs"] else 1.0
	var rel := vel - Vector3(env["wind"][0], 0.0, env["wind"][1]) * climb
	var s := rel.length()
	var acc := Vector3(0, -g, 0) - rel * (DRAG * s)
	acc.y += LIFT * (1.0 + 0.8 * spin) * s * Vector2(rel.x, rel.z).length() * minf(1.0, float(env["physics"]["gravity"]))
	if curve != 0.0:
		var side := Vector2(rel.x, rel.z).rotated(PI / 2.0) * BEND * curve
		acc += Vector3(side.x, 0.0, side.y)
	vel += acc * DT
	pos += vel * DT
	var ground := course.height(pos.x, pos.z)
	if pos.y > ground:
		return
	pos.y = ground
	if carry < 0.0:
		carry = at().distance_to(from)
	var kind := course.surface(pos.x, pos.z)
	note_hit(kind, vel.length())
	if GolfCourse.swallows_ball(kind):
		outcome = kind
		return
	var surf: Dictionary = GolfCourse.SURFACE[kind]
	var grad := course.slope(pos.x, pos.z)
	var n := Vector3(-grad.x, 1.0, -grad.y).normalized()
	var into := vel.dot(n)
	if into < 0.0:
		var tangent := vel - n * into
		var kept := clampf(surf["bounce"] * float(env["physics"]["bounce"]), 0.0, 1.05)
		var bite := 1.0 - 1.15 * spin if spin > 0.0 else 1.0 - 0.5 * spin  # backspin checks or draws back, topspin runs on
		vel = tangent * float(surf["slide"]) * bite - n * into * kept
		if kind == "gravel":  # stones send it anywhere; the same spot always does the same
			var turn := deg_to_rad(28.0) * sin(pos.x * 127.1 + pos.z * 311.7)
			vel = vel.rotated(Vector3.UP, turn)
		spin *= 0.4
		curve = 0.0
		bounces += 1
		vel = _run_laws("bounce", vel)
	if vel.dot(n) < 0.9:
		airborne = false


func _roll() -> void:
	var ground := course.patch(pos.x, pos.z)
	var kind: String = ground["surface"]
	if GolfCourse.swallows_ball(kind):
		note_hit(kind, vel.length())
		outcome = kind
		return
	var g: float = G * float(env["physics"]["gravity"])
	var flat := Vector2(vel.x, vel.z)
	var pull := -course.slope(pos.x, pos.z) * g + course.fan_wind(pos, up()) * FAN_MPS2 * 0.25
	var brake: float = course.grip(kind) * g * float(env["physics"]["grip"])
	if kind == "boost" and flat.length() < 32.0:
		pull += Vector2.from_angle(deg_to_rad(ground.get("toward_deg", 0.0))) * BOOST_MPS2
	flat += pull * DT
	var s := flat.length()
	if s <= brake * DT or (s < 0.12 and pull.length() <= brake):
		if pull.length() <= brake:
			outcome = "rest"
			return
	flat -= flat.normalized() * minf(s, brake * DT)
	vel = Vector3(flat.x, 0.0, flat.y)
	pos += vel * DT
	pos.y = course.height(pos.x, pos.z)


## Everything that stands on the course. Returns the new velocity. Only a portal
## moves the ball.
func _hit_objects() -> Vector3:
	var v := vel
	for o: Dictionary in course.objects_near(pos.x, pos.z):
		var size: float = o["size"]
		var d := Vector2(pos.x - o["along"], pos.z - o["right"])
		if (absf(d.x) > size + 4.0 or absf(d.y) > size + 4.0) and o["object"] != "portal":
			continue
		var height: float = pos.y - course.height(o["along"], o["right"])
		var n := Vector3.ZERO
		var keep := 0.5
		match o["object"]:
			"tree":  # size = height; a trunk that stops the ball and leaves that slow it
				if d.length() < 0.06 * size and height < size * 0.45:
					n = Vector3(d.x, 0, d.y).normalized()
				elif Vector3(d.x, height - size * 0.68, d.y).length() < size * 0.32:
					v *= 1.0 - 3.0 * DT
			"rock":  # size = radius
				if Vector3(d.x, height, d.y).length() < size:
					n = Vector3(d.x, maxf(height, 0.0), d.y).normalized()
			"bumper":  # size = radius
				if d.length() < size and height < 2.5:
					n = Vector3(d.x, 0, d.y).normalized()
					keep = 1.25
			"wall":  # size = length, across the line of play turned by angle_deg; 3 m high, 0.8 m thick
				var a := deg_to_rad(o.get("angle_deg", 0.0))
				var there := d.rotated(-a)
				if absf(there.y) < size * 0.5 and absf(there.x) < 0.4 and height < 3.0:
					var side := Vector2(signf(there.x) if there.x != 0.0 else -1.0, 0).rotated(a)
					n = Vector3(side.x, 0, side.y)
			"log":  # size = length, lying like a wall; 0.9 m high and round
				var a := deg_to_rad(o.get("angle_deg", 0.0))
				var there := d.rotated(-a)
				var off := Vector2(there.x, height - 0.45)
				if absf(there.y) < size * 0.5 and height < 0.45 and absf(there.x) < 0.45:
					var side := Vector2(signf(there.x) if there.x != 0.0 else -1.0, 0).rotated(a)
					n = Vector3(side.x, 0, side.y)
				elif absf(there.y) < size * 0.5 and off.length() < 0.47:
					var side := Vector2(off.normalized().x, 0).rotated(a)
					n = Vector3(side.x, off.normalized().y, side.y).normalized()
			"ramp":  # size = length; throws up what comes from behind, stops what comes from its high end
				var a := deg_to_rad(o.get("toward_deg", 0.0))
				var there := d.rotated(-a)
				var way := Vector2(v.x, v.z).rotated(-a)
				var rise := GolfCourse.RAMP_RISE * (there.x + size * 0.5)
				if absf(there.x) < size * 0.5 and absf(there.y) < size * 0.4 and height < rise + 0.25:
					if way.x > 1.0 and t > _pause:
						_pause = t + 0.5
						v = Vector3(v.x, Vector2(v.x, v.z).length() * GolfCourse.RAMP_RISE + maxf(v.y, 0.0), v.z) * 0.95
						airborne = true
						note_hit("ramp", v.length())
					elif way.x < 0.0 and there.x > size * 0.3:
						var side := Vector2.from_angle(a)
						n = Vector3(side.x, 0, side.y)
			"fan":  # size = radius of the column of wind
				if airborne and d.length() < size and height < GolfCourse.FAN_TOP:
					var push := Vector2.from_angle(deg_to_rad(o.get("toward_deg", 0.0))) * FAN_MPS2 * DT
					v += Vector3(push.x, 0.0, push.y)
			"windmill":  # size = height; a tower and four blades that turn in front of it
				var a := deg_to_rad(o.get("toward_deg", 0.0))
				var there := d.rotated(-a)
				if d.length() < size * 0.09 + 0.1 and height < size:
					n = Vector3(d.x, 0, d.y).normalized()
				elif absf(there.x + size * 0.16) < 0.3:  # the blades face the tee side
					var arm := Vector2(there.y, height - size * GolfCourse.HUB)
					var turn := GolfCourse.blade_angle(float(env.get("clock", 0.0)) + t)
					if arm.length() < size * GolfCourse.BLADE and absf(sin(2.0 * (arm.angle() - turn))) * arm.length() < size * 0.09 * 2.0:
						var side := Vector2(signf(there.x + size * 0.16) if there.x + size * 0.16 != 0.0 else -1.0, 0).rotated(a)
						n = Vector3(side.x, 0, side.y)
						keep = 0.7
			"portal":  # size = radius; comes out at its other end with the same speed
				for end: Array in [[o["along"], o["right"], o["exit_along"], o["exit_right"]], [o["exit_along"], o["exit_right"], o["along"], o["right"]]]:
					var gap := Vector3(pos.x - end[0], pos.y - course.height(end[0], end[1]), pos.z - end[1])
					if gap.length() < size and t > _pause:
						_pause = t + 1.5
						pos = Vector3(end[2], course.height(end[2], end[3]) + maxf(0.05, pos.y - course.height(end[0], end[1])), end[3])
						note_hit("portal", v.length())
						return v
		if n != Vector3.ZERO and v.dot(n) < 0.0:
			v -= n * v.dot(n) * (1.0 + keep)
	return v


func _finish() -> void:
	track.append(_point())
	if outcome != "rest" or how != "stroke":
		return
	var end := at()
	var law_end := _rest_laws(end)
	if law_end != end:
		pos = Vector3(law_end.x, course.height(law_end.x, law_end.y), law_end.y)
		track.append(_point())
	if law_end.distance_to(course.cup) <= float(env["cup_radius"]) and not fired.is_empty() and law_end != end:
		outcome = "holed"  # a law carried it home


func note_hit(what: String, speed: float) -> void:
	if hits.size() < 40 and speed > 1.0:
		hits.append([snappedf(t, 0.01), what, snappedf(speed, 0.1)])


func _point() -> Array:
	return [snappedf(pos.x, 0.01), snappedf(pos.y, 0.01), snappedf(pos.z, 0.01)]


## What the rules and rehearsals read once it is over.
func report() -> Dictionary:
	var end := at()
	return {
		"end": [snappedf(end.x, 0.01), snappedf(end.y, 0.01)], "outcome": outcome,
		"surface": course.surface(end.x, end.y), "penalty": penalty, "track": track,
		"seconds": snappedf(t, 0.01), "carry": snappedf(maxf(carry, 0.0), 0.1),
		"hits": hits, "laws_fired": fired.keys(), "laws_broken": broken.keys(),
	}


func _inputs(v: Vector3) -> Dictionary:
	var facts: Dictionary = env["facts"]
	var here := course.to_hole(at())  # laws speak the hole's own coordinates
	var going := Vector2(v.x, v.z).rotated(-course.axis)
	var cup := course.to_hole(course.cup)
	return {
		"t": t, "along": here.x, "right": here.y, "height": up(),
		"v_along": going.x, "v_right": going.y, "v_up": v.y, "speed": v.length(),
		"cup_along": cup.x, "cup_right": cup.y, "dist": at().distance_to(course.cup),
		"surface": course.surface(pos.x, pos.z), "bounces": bounces,
		"strokes": facts.get("strokes", 1), "behind": facts.get("behind", 0),
	}


func _run_laws(trigger: String, v: Vector3) -> Vector3:
	for code: GolfRuleCode in _laws.get(trigger, []):
		var name: String = code.law["name"]
		if broken.has(name):
			continue
		var out: Variant = code.run(_inputs(v))
		if out == null:
			broken[name] = true
		elif not (out as Dictionary).is_empty():
			fired[name] = true
			var going := Vector2(v.x, v.z).rotated(-course.axis)
			going = Vector2(out.get("v_along", going.x), out.get("v_right", going.y)).rotated(course.axis)
			v = Vector3(going.x, out.get("v_up", v.y), going.y).limit_length(GolfRuleCode.MAX_SPEED)
	return v


func _rest_laws(end: Vector2) -> Vector2:
	var sum := 0
	for code: GolfRuleCode in _laws.get("rest", []):
		pos = Vector3(end.x, course.height(end.x, end.y), end.y)
		var out: Variant = code.run(_inputs(Vector3.ZERO))
		if out == null:
			broken[code.law["name"]] = true
			continue
		if (out as Dictionary).is_empty():
			continue
		fired[code.law["name"]] = true
		sum += clampi(roundi(out.get("penalty", 0.0)), -1, 2)
		var here := course.to_hole(end)
		var to := course.from_hole(Vector2(out.get("along", here.x), out.get("right", here.y)))
		if to.distance_to(end) > 0.001 and course.inside(to.x, to.y) and not GolfCourse.swallows_ball(course.surface(to.x, to.y)):
			end = to
	penalty = clampi(sum, -1, 3)
	return end
