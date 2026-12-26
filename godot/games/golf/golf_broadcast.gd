class_name GolfBroadcast
extends RefCounted
## The camera of a match nobody plays by hand. It looks for what is worth seeing:
## somebody in trouble, a ball in the air, the golfer whose turn it is, or the walk
## to the next tee. It holds a shot for a moment before it cuts to another.

const HOLD_S := 2.2
const TROUBLE_S := 4.5
const CARD_S := 5.0       # how long the score of a hole is shown before the World's news

var view: GolfView
var match_: GolfMatch
var figures: Dictionary
var _shot := ""           # what the camera shows now
var _held := 0.0
var _trouble := {}        # {"golfer", "creature", "left"}
var _landed := {}         # {"at": Vector3, "left"}
var visits: Array[Dictionary] = []  # places the World changed, each {"at": Vector2, "away", "left"}
var _visit := {}          # the one shown now
var _wait := 0.0          # before the next visit
var _swing_seen := 0.0
var _angle := 0.0
var _around := 0.0        # how far the camera went round its subject to see it


func on_event(e: WaiEvent) -> void:
	var p := e.payload
	match e.type:
		"golf.felled":
			_trouble = {"golfer": p["golfer"], "creature": p["by"], "left": TROUBLE_S}
		"golf.creature_did":
			if p["what"] == "fire" and _trouble.is_empty():
				_trouble = {"golfer": "", "creature": p["name"], "left": 2.5}
		"golf.club_hit_creature", "golf.ball_hit_creature":
			_trouble = {"golfer": e.actor if e.type == "golf.club_hit_creature" else "", "creature": p["name"], "left": 3.0}
		"golf.shot":
			_swing_seen = 0.75
			_landed = {}
		"golf.ball_at_rest":
			_landed = {"at": view.ball(e.actor), "left": 1.6}
		"golf.hole_ended":
			visits.clear()
			_wait = CARD_S
		"golf.hole_started":
			for c in match_.director.creatures:
				if not c.bodiless():
					visits.push_front({"at": c.at, "away": 6.0 + c.size * 3.0, "left": 4.0})


func step(delta: float) -> void:
	_held += delta
	_angle += delta * 0.12
	_swing_seen -= delta
	_wait -= delta
	for d: Dictionary in [_trouble, _landed, _visit]:
		if not d.is_empty():
			d["left"] -= delta
			if d["left"] <= 0.0:
				if is_same(d, _landed):
					view.clear_trails()
				d.clear()
	if _visit.is_empty() and _wait <= 0.0 and not visits.is_empty() and match_.director.flights.is_empty() and _swing_seen <= 0.0:
		_visit = visits.pop_front().duplicate()
	if not _trouble.is_empty() and _show_trouble():
		return
	var flying := _ball_to_follow()
	if flying != "" and _swing_seen <= 0.0:
		_cut_to("ball " + flying, true)
		var f: GolfFlight = match_.director.flights[flying]
		if f.from.distance_to(f.at()) > 9.0 or f.vel.length() > 14.0:
			view.chase(flying, 4.0)
		else:
			_beside(view.ball(flying), f.course.on_ground(f.course.cup), 5.0)
		return
	if not _landed.is_empty() and flying == "" and _swing_seen <= 0.0:
		return  # stay where the ball came to rest
	if not _visit.is_empty():
		var at := _course().on_ground(_visit["at"])
		var away: float = _visit["away"]
		var side := Vector2.from_angle(0.8 + _angle) * away
		_look(at + Vector3(side.x, away * 0.5, side.y), at + Vector3(0, 1.5, 0), 3.0, _cut_to("visit %s" % [_visit["at"]]))
		return
	_show_golfer(_who())


## Look at something, from another side where a tree or a hill hides it.
func _look(from: Vector3, at: Vector3, speed: float, cut: bool) -> void:
	if not _sees(at + (from - at).rotated(Vector3.UP, _around), at):
		for turn: float in [0.0, 0.5, -0.5, 1.0, -1.0, 1.6, -1.6, 2.3, -2.3, PI]:
			if _sees(at + (from - at).rotated(Vector3.UP, turn), at):
				_around = turn
				break
	view.look(at + (from - at).rotated(Vector3.UP, _around), at, speed, cut)


func _sees(from: Vector3, at: Vector3) -> bool:
	var c := _course()
	for k in match_.director.creatures:
		if k.is_there():
			var m := GolfCourse.to_3d(k.middle().x, k.middle().y, k.middle().z)
			if at.distance_to(m) > k.radius() * 1.5 and m.distance_to(Geometry3D.get_closest_point_to_segment(m, from, at)) < k.radius() * 1.2:
				return false
	for i in 8:
		var p := from.lerp(at, i / 8.0)
		var m := GolfCourse.to_map(p)
		var over := p.y - c.height(m.x, m.y)
		if over < 0.2:
			return false
		for o: Dictionary in c.objects_near(m.x, m.y):
			var size := float(o["size"])
			var wide := size * (0.32 if o["object"] == "tree" and over > size * 0.3 else 0.12) + 0.3
			if over < size * 1.1 and m.distance_to(Vector2(o["along"], o["right"])) < wide:
				return false
	return true


func _course() -> GolfCourse:
	return match_.places.course


func _body(g: String) -> GolfBody:
	return match_.places.bodies[g]


## True when the picture jumps, which it does once per shot, not sooner than HOLD_S.
func _cut_to(shot: String, now: bool = false) -> bool:
	if shot == _shot:
		return false
	if _held < HOLD_S and not now:
		return false
	_shot = shot
	_held = 0.0
	return true


func _show_trouble() -> bool:
	var middle := Vector3.ZERO
	var n := 0
	var span := 5.0
	var victim: String = _trouble["golfer"]
	if victim != "" and _body(victim).swallowed == null:
		middle += figures[victim].global_position
		n += 1
	var beast := view.creature_figure(_trouble["creature"])
	if beast and beast.visible:
		middle += beast.global_position
		n += 1
		span += beast.creature.size * 3.0
	if n == 0:
		return false
	middle = middle / n + Vector3(0, 1.0, 0)
	var side := Vector2.from_angle(_angle * 2.0) * span
	_look(middle + Vector3(side.x, span * 0.45, side.y), middle, 5.0, _cut_to("trouble %s %s" % [victim, _trouble["creature"]], true))
	return true


func _ball_to_follow() -> String:
	var best := ""
	for g: String in match_.director.flights:
		var f: GolfFlight = match_.director.flights[g]
		if f.outcome == "" and (best == "" or f.vel.length() > match_.director.flights[best].vel.length()):
			best = g
	return best


## Whose turn it is; in a break whoever walks in front.
func _who() -> String:
	var turn := match_.rules.turn(match_.runner.state)
	if turn != "":
		return turn
	var best: String = match_.rules.golfers[0]
	for g in match_.rules.golfers:
		if _body(g).at().distance_to(_course().tee) > _body(best).at().distance_to(_course().tee):
			best = g
	return best


func _show_golfer(g: String) -> void:
	var b := _body(g)
	var at: Vector3 = figures[g].global_position
	if b.addressing or _swing_seen > 0.0:
		var to_cup := _course().cup.distance_to(b.at())
		var dir := Vector2.from_angle(b.aim)
		var back := clampf(to_cup * 0.07, 3.6, 6.0)
		var from := b.at() - dir * back + dir.orthogonal() * 1.4
		var ahead := b.at() + dir * 6.0
		view.look(_course().on_ground(from) + Vector3(0, 2.2, 0), _course().on_ground(ahead) + Vector3(0, 0.6, 0), 4.0, _cut_to("swing " + g))
		return
	var other := at
	for o: String in figures:
		if o != g and _body(o).swallowed == null and figures[o].global_position.distance_to(at) < 14.0:
			other = figures[o].global_position
	var middle := at.lerp(other, 0.35) + Vector3(0, 1.3, 0)
	var way := b.facing() if b.speed_now > 0.5 else (_course().on_ground(_course().cup) - at) * Vector3(1, 0, 1)
	way = way.normalized() if way.length() > 0.5 else Vector3.FORWARD
	var away := 6.0 + at.distance_to(other) * 0.6
	middle += b.facing() * b.speed_now * 0.3  # the camera trails behind its wish
	# Walking is filmed from the front quarter, standing from behind towards the cup.
	var from := middle + (way.rotated(Vector3.UP, 0.6) * away if b.speed_now > 0.5 else -way.rotated(Vector3.UP, 0.45) * away) + Vector3(0, 1.6, 0)
	_look(from, middle, 3.0, _cut_to("walk " + g) and view.camera.global_position.distance_to(from) > 25.0)


func _beside(ball: Vector3, target: Vector3, away: float) -> void:
	var way := (target - ball) * Vector3(1, 0, 1)
	var reach := clampf(way.length(), 1.0, 12.0)
	way = way.normalized() if way.length() > 0.1 else Vector3.FORWARD
	view.look(ball - way * (away * 0.7) + way.rotated(Vector3.UP, -PI / 2.0) * away * 0.5 + Vector3(0, away * 0.5, 0), ball + way * reach * 0.5, 4.0)
