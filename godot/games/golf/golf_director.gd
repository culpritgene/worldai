class_name GolfDirector
extends Node
## Turns time into what the rules cannot see by themselves: a ball that has
## finished its flight is at rest, and a hole whose balls are all down is over.
## It notes in the log where golfers walk, tells an AI golfer that its turn has
## come, and makes sure the match never waits for a mind that forgot it has
## something to do. What golfers do with their bodies is up to them.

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
var _waited: Dictionary = {}   # golfer -> seconds everyone has waited for its stroke
var _alone: Dictionary = {}    # golfer -> decisions since something happened that concerns it
var _was_turn := ""
var _rng := RandomNumberGenerator.new()
var _check_hole := false


func start() -> void:
	_rng.seed = runner.seed_value + 1
	runner.event_committed.connect(_on_event)


## How many more times this golfer may act with nothing new happening, so that a
## game left running does not think for ever.
func initiative(golfer: String) -> int:
	return int(rules.config.get("own_initiative", 8)) - int(_alone.get(golfer, 0))


func _on_event(e: WaiEvent) -> void:
	match e.type:
		"golf.shot":
			_landing[e.actor] = {"at": runner.sim_time + float(e.payload["seconds"]) + 0.6, "report": {
				"outcome": e.payload["outcome"], "surface": e.payload["surface"], "to_cup": e.payload["to_cup"]}}
			_nudges.erase(e.actor)
			_waited.erase(e.actor)
		"golf.ball_at_rest", "golf.conceded":
			_check_hole = true
		"golf.gestured":
			(places.bodies[e.actor] as GolfBody).do_gesture(e.payload["gesture"])
		"golf.world_acted":
			_nudges.erase(rules.world_id)
		"decision.requested":
			_alone[e.actor] = int(_alone.get(e.actor, 0)) + 1
	if e.type in ["golf.hole_started", "golf.hole_ended", "golf.ball_at_rest"] \
			or (e.actor in rules.golfers and not e.actor in rules.ai_golfers and e.type in ["actor.said", "golf.gestured", "golf.conceded", "golf.swung", "body.jumped"]):
		_alone.clear()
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


## An AI golfer whose turn it is hears so once, is reminded while it stands idle,
## and is played for when it keeps everybody waiting too long.
func _call_on_turn(delta: float) -> void:
	var now := rules.turn(runner.state)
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
