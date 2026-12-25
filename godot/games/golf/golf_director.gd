class_name GolfDirector
extends Node
## Turns time into what the rules cannot see by themselves: a ball that has
## finished its flight is at rest, and a hole whose balls are all down is over.
## It walks AI golfers to the next tee, notes in the log where golfers walk, and
## makes sure the match never waits for a mind that forgot it has something to do.

const TRACK_EVERY_S := 1.0
const NUDGE_S := 4.0    # an actor that owes a move and does nothing is asked again
const NUDGES := 3       # and after so many times its stand-in moves for it

var runner: WaiMatchRunner
var rules: GolfRules
var places: GolfPlaces
var _landing: Dictionary = {}  # golfer -> {"at": sim_time when the ball stops, "report": payload}
var _next_track := 0.0
var _last: Dictionary = {}     # golfer -> last logged position
var _idle: Dictionary = {}     # actor -> seconds it has owed a move without making one
var _nudges: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _check_hole := false


func start() -> void:
	_rng.seed = runner.seed_value + 1
	runner.event_committed.connect(_on_event)


func _on_event(e: WaiEvent) -> void:
	match e.type:
		"golf.shot":
			_landing[e.actor] = {"at": runner.sim_time + float(e.payload["seconds"]) + 0.6, "report": {
				"outcome": e.payload["outcome"], "surface": e.payload["surface"], "to_cup": e.payload["to_cup"]}}
			_nudges.erase(e.actor)
		"golf.ball_at_rest", "golf.conceded":
			_check_hole = true
		"golf.gestured":
			(places.bodies[e.actor] as GolfBody).do_gesture(e.payload["gesture"])
		"golf.world_acted":
			_nudges.erase(rules.world_id)
	if e.type in ["golf.match_set_up", "golf.hole_started", "golf.changed", "golf.hole_ended"]:
		places.set_course(rules.course(runner.state))
	if e.type == "golf.match_set_up":  # everyone meets by the first tee
		var i := 0
		for id: String in places.bodies:
			(places.bodies[id] as GolfBody).stand_at(places.course.tee + Vector2(-5.0, -2.0 + 4.0 * i))
			i += 1


func _physics_process(delta: float) -> void:
	if runner.state.data.is_empty() or runner.state.data["over"]:
		return
	for g: String in _landing.keys():
		if runner.sim_time >= _landing[g]["at"]:
			var report: Dictionary = _landing[g]["report"]
			_landing.erase(g)
			runner.commit(WaiEvent.make("golf.ball_at_rest", report, g))
			_make_room(g)
	if _check_hole:
		_check_hole = false
		for e in rules.after_rest(runner.state, _rng):
			runner.commit(e)
			if e.type == "golf.hole_ended" and int(e.payload["next_hole"]) >= 0:
				for g in rules.ai_golfers:
					runner.submit(WaiIntent.start("go_to", {"target": "tee", "arrive_distance": 4.0}), g, "director")
	if runner.sim_time >= _next_track:
		_next_track = runner.sim_time + TRACK_EVERY_S
		for id: String in places.bodies:
			var p := (places.bodies[id] as GolfBody).at()
			if not _last.has(id) or p.distance_to(_last[id]) > 1.0:
				_last[id] = p
				runner.commit(WaiEvent.make("golf.walked", {"to": [snappedf(p.x, 0.1), snappedf(p.y, 0.1)]}, id, []))
	_nudge(rules.world_id, runner.state.data["phase"] == "break", delta)
	for g in rules.ai_golfers:
		_nudge(g, rules.owes_shot(runner.state, g) and (runner.actors[g] as WaiActor).behaviors.running() != "play_shot", delta)


## An AI golfer who is done leaves the line of whoever still has to putt.
func _make_room(g: String) -> void:
	var first := rules.turn(runner.state)
	if not g in rules.ai_golfers or first in ["", g] or rules.owes_shot(runner.state, g):
		return
	var at := places.course.cup + (GolfRules.ball_at(runner.state, first) - places.course.cup).orthogonal().normalized() * 4.5
	if places.course.walkable(at):
		var p := places.course.on_ground(at)
		runner.submit(WaiIntent.start("go_to", {"x": p.x, "z": p.z}), g, "director")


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
		runner.submit(WaiIntent.start("play_shot", GolfScriptPolicy.choose_swing(rules, id, runner.state)), id, "director")
