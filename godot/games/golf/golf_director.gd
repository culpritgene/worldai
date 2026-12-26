class_name GolfDirector
extends Node
## Turns time into what the rules cannot see by themselves. It flies every ball
## step by step and lets it meet golfers, other balls and creatures; it runs what
## the World wrote; it closes a hole whose balls are all down. It notes in the log
## where golfers walk, tells an AI golfer that its turn has come, and makes sure
## the match never waits for a mind that forgot it has something to do. What
## golfers do with their bodies is up to them.
##
## Everything here runs on match time, which stands still while minds think in
## lockstep.

const TRACK_EVERY_S := 1.0
const NUDGE_S := 4.0    # an actor that owes a move and does nothing is asked again
const NUDGES := 3       # and after so many times its stand-in moves for it
const REST_S := 0.5     # a ball is looked at for a moment before the next golfer plays
const BODY_R := 0.32    # a golfer, as a ball meets them
const BODY_TOP := 1.8
const BALL_R := 0.14    # generous, so that balls do meet
const FELLED_MPS := 14.0

var runner: WaiMatchRunner
var rules: GolfRules
var places: GolfPlaces
var flights: Dictionary = {}   # golfer -> GolfFlight of its moving ball
var creatures: Array[GolfCreature] = []
var chance := RandomNumberGenerator.new()  # for creatures
var _born: Dictionary = {}     # golfer -> sim_time at which the flight's own clock was 0
var _rested: Dictionary = {}   # golfer -> sim_time at which its ball stopped
var _now := 0.0
var _hole_from := 0.0
var _next_track := 0.0
var _last: Dictionary = {}     # golfer -> last logged position
var _was_at: Dictionary = {}   # golfer -> position one tick ago
var _idle: Dictionary = {}     # actor -> seconds it has owed a move without making one
var _nudges: Dictionary = {}
var _waited: Dictionary = {}   # golfer -> seconds everyone has waited for its stroke
var _alone: Dictionary = {}    # golfer -> decisions since something happened that concerns it
var _seen_near: Dictionary = {}  # creature and golfer -> sim_time of the last warning
var _portal_until: Dictionary = {}
var banter := 0               # lines AI golfers said since something happened
var _was_turn := ""
var _rng := RandomNumberGenerator.new()
var _check_hole := false


func start() -> void:
	_rng.seed = runner.seed_value + 1
	chance.seed = runner.seed_value + 2
	runner.event_committed.connect(_on_event)
	for b: GolfBody in places.bodies.values():
		b.balls = resting_balls


## How many more times this golfer may act with nothing new happening, so that a
## game left running does not think for ever.
func initiative(golfer: String) -> int:
	return int(rules.config.get("own_initiative", 8)) - int(_alone.get(golfer, 0))


## Where a golfer's ball is right now, moving or not.
func ball_position(golfer: String) -> Vector2:
	return flights[golfer].at() if flights.has(golfer) else GolfRules.ball_at(runner.state, golfer)


func resting_balls() -> Array:
	var out: Array = []
	for g in rules.golfers:
		if rules.owes_shot(runner.state, g) and not flights.has(g):
			out.append(GolfRules.ball_at(runner.state, g))
	return out


func _on_event(e: WaiEvent) -> void:
	var p := e.payload
	match e.type:
		"golf.shot":
			var ground := rules.course(runner.state)
			_take_off(e.actor, GolfFlight.stroke(ground, GolfRules.ball_at(runner.state, e.actor), p, _env(e.actor)))
			_nudges.erase(e.actor)
			_waited.erase(e.actor)
			_tell_creatures("ball_launched", [e.actor])
		"golf.ball_knocked":
			var f := GolfFlight.launch(rules.course(runner.state), GolfRules.ball_at(runner.state, p["ball"]), Vector3(p["velocity"][0], p["velocity"][1], p["velocity"][2]), _env(p["ball"]))
			f.how = p["how"]
			_take_off(p["ball"], f)
		"golf.ball_at_rest", "golf.conceded":
			_check_hole = true
		"golf.gestured":
			(places.bodies[e.actor] as GolfBody).do_gesture(p["gesture"])
		"golf.swung":
			_club_meets_creature(e.actor, p)
		"actor.said":
			if e.actor != rules.world_id:
				_tell_creatures("heard", [e.actor, (p["text"] as String).left(WaiSandboxCode.MAX_TEXT).to_lower()])
		"golf.world_acted":
			_nudges.erase(rules.world_id)
		"golf.hole_started":
			_hole_from = runner.sim_time
		"golf.hole_ended":
			for c in creatures:
				c.holding = ""
			flights.clear()
		"golf.time_up":
			flights.clear()
			_check_hole = true
		"decision.requested":
			_alone[e.actor] = int(_alone.get(e.actor, 0)) + 1
	if e.type in ["golf.hole_started", "golf.hole_ended", "golf.ball_at_rest", "golf.back_up"] \
			or (e.actor in rules.golfers and not e.actor in rules.ai_golfers and e.type in ["actor.said", "golf.gestured", "golf.conceded", "golf.swung", "body.jumped"]):
		_alone.clear()
		banter = 0
	elif e.type == "actor.said" and e.actor in rules.ai_golfers:
		banter += 1
	if e.type in ["golf.match_set_up", "golf.hole_started", "golf.changed", "golf.hole_ended"]:
		places.set_course(rules.course(runner.state))
		for g: String in flights:
			(flights[g] as GolfFlight).env = _env(g)
	if e.type in ["golf.hole_started", "golf.hole_ended"]:
		_gather_creatures(e.type == "golf.hole_started")
	if e.type == "golf.match_set_up":  # everyone meets by the first tee
		var i := 0
		for id: String in places.bodies:
			(places.bodies[id] as GolfBody).stand_at(places.course.tee + Vector2(-5.0, -2.0 + 4.0 * i))
			i += 1


func _env(golfer: String) -> Dictionary:
	return rules.env(runner.state, golfer).merged({"clock": runner.sim_time})


func _physics_process(delta: float) -> void:
	if runner.state.data.is_empty() or runner.state.data["over"]:
		return
	var dt := runner.sim_time - _now
	_now = runner.sim_time
	if dt > 0.0:
		_bodies_live(dt)
		if runner.state.data["phase"] == "play":
			for c in creatures.duplicate():
				c.pass_time(dt)
			_fly_balls()
			_feet_meet_balls(dt)
			_warn_of_creatures()
			_mind_the_clock()
	if _check_hole:
		_check_hole = false
		for e in rules.after_rest(runner.state, _rng):
			runner.commit(e)
	if runner.sim_time >= _next_track:
		_next_track = runner.sim_time + TRACK_EVERY_S
		for id: String in places.bodies:
			var p := (places.bodies[id] as GolfBody).at()
			if not _last.has(id) or p.distance_to(_last[id]) > 1.0:
				_last[id] = p
				runner.commit(WaiEvent.make("golf.walked", {"to": [snappedf(p.x, 0.1), snappedf(p.y, 0.1)]}, id, []))
	_nudge(rules.world_id, runner.state.data["phase"] == "break", delta)
	_call_on_turn(delta)


# --- balls ---------------------------------------------------------------------------

func _take_off(golfer: String, flight: GolfFlight) -> void:
	flight.before = flight.pos
	flights[golfer] = flight
	_born[golfer] = runner.sim_time
	_rested.erase(golfer)


func _fly_balls() -> void:
	for g: String in flights.keys():
		var f: GolfFlight = flights.get(g)
		if f == null:
			continue
		f.before = f.pos
		if f.held_by:
			var c := f.held_by
			var mouth := c.at + Vector2.from_angle(c.yaw) * c.size * 0.9
			f.pos = Vector3(mouth.x, places.course.height(mouth.x, mouth.y) + c.height + c.size * 0.7, mouth.y)
			f.vel = Vector3.ZERO
			_born[g] = runner.sim_time - f.t
			continue
		while f.outcome == "" and float(_born[g]) + f.t < runner.sim_time:
			var bounced := f.bounces
			f.advance()
			if f.outcome == "":
				_ball_meets_others(g, f)
			if f.bounces > bounced:
				_tell_creatures("ball_bounced", [g, f.course.surface(f.pos.x, f.pos.z)])
		if f.outcome != "":
			if not _rested.has(g):
				_rested[g] = runner.sim_time
			elif runner.sim_time - float(_rested[g]) >= REST_S:
				flights.erase(g)
				_rested.erase(g)
				for e in rules.rest_events(g, f, runner.state):
					runner.commit(e)
				_tell_creatures("ball_stopped", [g])


func _ball_meets_others(owner: String, f: GolfFlight) -> void:
	for id: String in places.bodies:
		var b: GolfBody = places.bodies[id]
		if b.swallowed or (id == owner and f.how == "stroke" and f.t < 0.5):
			continue
		var d := f.at() - b.at()
		var up := f.up() - b.air
		if d.length() > BODY_R + 0.1 or up > (0.5 if b.is_down() else BODY_TOP) or up < -0.1:
			continue
		var n := d.normalized() if d.length() > 0.01 else -Vector2(f.vel.x, f.vel.z).normalized()
		var out := Vector3(n.x, 0.0, n.y)
		if f.vel.dot(out) >= 0.0:
			continue
		var speed := f.vel.length()
		var went := Vector2(f.vel.x, f.vel.z)
		f.knock((f.vel - out * f.vel.dot(out) * 1.35) * 0.6, "golfer")
		if speed > 2.5:
			var falls := speed > FELLED_MPS and b.can_be_felled()
			b.shove = went.limit_length(4.0)
			runner.commit(WaiEvent.make("golf.ball_struck", {"golfer": id, "speed": snappedf(speed, 0.1), "fell": falls}, owner))
			if falls:
				fell(id, "%s_ball" % owner, "hit", went * 0.3)
	for other in rules.golfers:
		if other == owner or not can_knock(other):
			continue
		var there := ball_position(other)
		var d := there - f.at()
		if d.length() > BALL_R * 2.0 or absf(f.up() - (flights[other].up() if flights.has(other) else 0.0)) > 0.25:
			continue
		var n := d.normalized() if d.length() > 0.001 else Vector2.RIGHT
		var theirs: Vector3 = flights[other].vel if flights.has(other) else Vector3.ZERO
		var push := Vector2(f.vel.x - theirs.x, f.vel.z - theirs.z).dot(n)
		if push > 0.3:
			f.knock(f.vel - Vector3(n.x, 0, n.y) * push * 0.9, "ball")
			knock_ball(other, "%s_ball" % owner, theirs + Vector3(n.x, 0.0, n.y) * push * 0.85, owner)
	for c in creatures:
		if not c.is_there():
			continue
		var d := f.pos - c.middle()
		if d.length() < c.radius() and f.vel.dot(d) < 0.0:
			var speed := f.vel.length()
			var n := d.normalized()
			f.knock((f.vel - n * f.vel.dot(n) * 1.6), "creature")
			if speed > 2.0:
				runner.commit(WaiEvent.make("golf.ball_hit_creature", {"name": c.name, "speed": snappedf(speed, 0.1)}, owner))
				c.call_hook("hit_by_ball", [owner, speed])


## Is there a ball of theirs on the course that something could move?
func can_knock(golfer: String) -> bool:
	return rules.golfers.has(golfer) and rules.owes_shot(runner.state, golfer) and int(runner.state.data["balls"][golfer]["strokes"]) + int(flights.has(golfer)) > 0 \
		and (not flights.has(golfer) or (flights[golfer].outcome == "" and flights[golfer].held_by == null))


## Somebody or something other than a club moves a ball. velocity: (along, up, right) on the map.
func knock_ball(golfer: String, by: String, velocity: Vector3, whose: String = "") -> bool:
	if not can_knock(golfer):
		return false
	if flights.has(golfer):
		flights[golfer].knock(velocity, by)
		return true
	runner.commit(WaiEvent.make("golf.ball_knocked", {"ball": golfer, "how": by, "costs": 0,
		"velocity": [snappedf(velocity.x, 0.01), snappedf(velocity.y, 0.01), snappedf(velocity.z, 0.01)]}, whose if whose != "" else rules.world_id))
	return true


## Whoever walks into a resting ball kicks it, and that costs a stroke.
func _feet_meet_balls(dt: float) -> void:
	for id: String in places.bodies:
		var b: GolfBody = places.bodies[id]
		var was: Vector2 = _was_at.get(id, b.at())
		_was_at[id] = b.at()
		var pace := (b.at() - was) / dt
		if b.air > 0.25 or b.addressing or b.swallowed or b.is_down() or pace.length() < 1.5 or pace.length() > 20.0:
			continue
		for g in rules.golfers:
			if not can_knock(g) or flights.has(g):
				continue
			var ball := GolfRules.ball_at(runner.state, g)
			if Geometry2D.get_closest_point_to_segment(ball, was, b.at()).distance_to(ball) < 0.3 and (ball - was).dot(pace) > 0.0:
				var way := pace.limit_length(GolfRules.KICK_MPS) * 0.9
				runner.commit(WaiEvent.make("golf.ball_knocked", {"ball": g, "how": "kick", "accident": true, "velocity": [snappedf(way.x, 0.01), 0.4, snappedf(way.y, 0.01)], "costs": GolfRules.KICK_COST}, id))


# --- golfers and creatures --------------------------------------------------------------

## Knock a golfer over, or put them inside a creature. False while they are being left alone.
func fell(golfer: String, by: String, how: String, velocity: Vector2, seconds: float = GolfBody.FALL_S, inside: GolfCreature = null) -> bool:
	var b: GolfBody = places.bodies[golfer]
	if not b.can_be_felled():
		return false
	b.fall(seconds, velocity, inside)
	runner.commit(WaiEvent.make("golf.felled", {"golfer": golfer, "by": by, "how": how, "seconds": snappedf(seconds, 0.1)}, golfer if inside == null and by.ends_with("_ball") else rules.world_id))
	(runner.actors[golfer] as WaiActor).behaviors.interrupt(by)
	return true


func _bodies_live(dt: float) -> void:
	for id: String in places.bodies:
		var b: GolfBody = places.bodies[id]
		if b.pass_time(dt):
			runner.commit(WaiEvent.make("golf.back_up", {"left_alone_s": GolfBody.SAFE_S}, id))
		if runner.sim_time > float(_portal_until.get(id, 0.0)) and not b.addressing and b.swallowed == null:
			var out := places.course.exit_from(b.at(), 0.6)
			if out != Vector2.INF:
				_portal_until[id] = runner.sim_time + 4.0
				b.stand_at(out)
				_was_at[id] = out
				runner.commit(WaiEvent.make("golf.went_through_portal", {"to": [snappedf(out.x, 0.1), snappedf(out.y, 0.1)]}, id))


func _gather_creatures(play: bool) -> void:
	var things: Array = runner.state.data["things"]
	if not play:
		creatures.clear()
		return
	creatures.clear()
	for spec: Dictionary in things:
		creatures.append(GolfCreature.make(spec, self))


func _tell_creatures(hook: String, args: Array) -> void:
	for c in creatures.duplicate():
		c.call_hook(hook, args)


func _club_meets_creature(golfer: String, p: Dictionary) -> void:
	var b: GolfBody = places.bodies[golfer]
	var front := b.at() + Vector2.from_angle(b.aim) * 0.8
	for c in creatures:
		if c.is_there() and c.at.distance_to(front) < c.radius() + 1.6 and c.height < 2.5:
			runner.commit(WaiEvent.make("golf.club_hit_creature", {"name": c.name, "club": p["club"], "power": p["power"]}, golfer))
			c.call_hook("hit_by_club", [golfer, float(p["power"])])


## A mind cannot watch every moment: say when something comes close, now and then.
func _warn_of_creatures() -> void:
	for c in creatures:
		if not c.is_there():
			continue
		for g: String in places.bodies:
			var key := c.name + "/" + g
			var b: GolfBody = places.bodies[g]
			if b.can_be_felled() and b.at().distance_to(c.at) < 12.0 + c.size and runner.sim_time > float(_seen_near.get(key, 0.0)):
				_seen_near[key] = runner.sim_time + 25.0
				runner.commit(WaiEvent.make("golf.creature_near", {"name": c.name, "golfer": g, "away_m": snappedf(b.at().distance_to(c.at), 0.1)}, rules.world_id, [g]))


## A hole that takes too long is called off, where the config sets a limit.
func _mind_the_clock() -> void:
	var limit := float(rules.config.get("hole_limit_s", 0))
	if limit <= 0.0 or runner.sim_time - _hole_from < limit:
		return
	var strokes := {}
	for g in rules.golfers:
		if rules.owes_shot(runner.state, g):
			strokes[g] = int(rules.config["max_strokes"])
	if not strokes.is_empty():
		runner.commit(WaiEvent.make("golf.time_up", {"strokes": strokes}))


# --- nobody waits for ever --------------------------------------------------------------

## An AI golfer whose turn it is hears so once, is reminded while it stands idle,
## and is played for when it keeps everybody waiting too long.
func _call_on_turn(delta: float) -> void:
	var now := rules.turn(runner.state)
	if now in rules.ai_golfers and (places.bodies[now] as GolfBody).is_down():
		return  # it is asked when it is back on its feet
	var plans: bool = now in rules.ai_golfers and rules.has_plan.call(now)
	if now != _was_turn:
		_was_turn = now
		_waited.clear()
		if now in rules.ai_golfers and not plans:
			runner.wake(now)
	for g in rules.ai_golfers:
		_nudge(g, g == now and (runner.actors[g] as WaiActor).behaviors.running() == "", delta)
	if now in rules.ai_golfers and not plans and not runner.is_deciding(now):
		_waited[now] = float(_waited.get(now, 0.0)) + delta
		if _waited[now] > float(rules.config.get("patience_s", 120)):
			_waited.erase(now)
			_play_for(now)


func _nudge(id: String, owes: bool, delta: float) -> void:
	if not owes or runner.is_deciding(id):
		_idle[id] = 0.0
		return
	_idle[id] = float(_idle.get(id, 0.0)) + delta
	if _idle[id] < NUDGE_S:
		return
	_idle[id] = 0.0
	_nudges[id] = int(_nudges.get(id, 0)) + 1
	if _nudges[id] <= NUDGES:
		runner.wake(id)
	elif id == rules.world_id:
		runner.submit(WaiIntent.make("watch"), id, "director")
	else:
		_play_for(id)


func _play_for(golfer: String) -> void:
	runner.submit(WaiIntent.start("play_shot", GolfScriptPolicy.choose_swing(rules, golfer, runner.state)), golfer, "director")
