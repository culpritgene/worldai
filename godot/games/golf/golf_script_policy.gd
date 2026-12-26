class_name GolfScriptPolicy
extends RefCounted
## Golf without a model: a competent golfer and a world that mostly lets people
## play. They play in tests, and stand in when a mind cannot be reached.


static func golfer(rules: GolfRules, runner: WaiMatchRunner) -> WaiScriptController:
	return WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		if r.running_behavior == "" and rules.owes_shot(runner.state, r.actor_id):
			return WaiIntent.start("play_shot", choose_swing(rules, r.actor_id, runner.state))
		var walk := stroll(rules, r.actor_id, runner.state) if r.running_behavior == "" else {}
		return answer(runner, r.actor_id) if walk.is_empty() else WaiIntent.start("go_to", walk))


static func world(runner: WaiMatchRunner) -> WaiScriptController:
	return WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		return choose_change(runner.state) if "shape_world" in r.action_names() else WaiIntent.make("watch"))


## Where to be when there is no ball to play: at the next tee, or out of the
## line of whoever still putts. {} to stay.
static func stroll(rules: GolfRules, id: String, state: WaiWorldState) -> Dictionary:
	var ground := rules.course(state)
	var at := GolfCourse.to_map(rules.bodies.position_of(id))
	if state.data["phase"] == "break":
		return {"target": "tee", "arrive_distance": 4.0} if at.distance_to(ground.tee) > 6.0 else {}
	var first := rules.turn(state)
	if first in ["", id]:
		return {}
	var ball := GolfRules.ball_at(state, first)
	if at.distance_to(Geometry2D.get_closest_point_to_segment(at, ball, ground.cup)) > 3.0:
		return {}
	var p := ground.on_ground(GolfPlayShot.aside(at, ball, ground.cup, 4.5))
	return {"x": p.x, "z": p.z} if ground.walkable(GolfCourse.to_map(p)) else {}


## Return a gesture with a gesture, and words with a wave, once.
static func answer(runner: WaiMatchRunner, id: String) -> WaiIntent:
	for i in range(runner.event_log.events.size() - 1, maxi(-1, runner.event_log.events.size() - 12), -1):
		var e := runner.event_log.events[i]
		if e.actor == id and e.type == "golf.gestured":
			break
		if e.type == "golf.gestured":
			return WaiIntent.make("gesture", {"gesture": e.payload["gesture"]})
		if e.type == "actor.said":
			return WaiIntent.make("gesture", {"gesture": "wave"})
	return WaiIntent.make("keep_quiet")


## Rehearse a handful of swings and take the one that ends best.
static func choose_swing(rules: GolfRules, id: String, state: WaiWorldState) -> Dictionary:
	var ground := rules.course(state)
	var chart := rules.chart(state)
	var env := rules.env(state, id)
	var at := GolfRules.ball_at(state, id)
	var d := at.distance_to(ground.cup)
	var lie := ground.surface(at.x, at.y)
	var give := func(club: String) -> float: return GolfPhysics.lie_power(club, lie)
	var tries: Array[Dictionary] = []
	if lie == "green" or (d < 14.0 and lie in ["fairway", "ice", "rubber", "boost", "tee", "rough"]):
		var full: float = chart["putter"]["total"] * give.call("putter")
		for reach: float in [0.9, 1.02, 1.12, 1.25, 1.45]:
			for aim: float in [0.0, -4.0, 4.0, -9.0, 9.0] if rules.hard() else [0.0, -4.0, 4.0]:
				tries.append({"club": "putter", "aim_deg": aim, "power": clampf(d * reach / full, 0.01, 1.0)})
	else:
		var club := "driver"
		for c in GolfPhysics.CLUB_NAMES:  # longest to shortest
			if c != "putter" and chart[c]["total"] * give.call(c) >= d:
				club = c
		for reach: float in [0.85, 0.95, 1.03]:
			for aim: float in [0.0, -7.0, 7.0, 14.0, -14.0]:
				tries.append({"club": club, "aim_deg": aim, "power": clampf(d * reach / (chart[club]["total"] * give.call(club)), 0.03, 1.0)})
	var best := tries[0]
	var best_cost := INF
	for t in tries:
		var r := GolfPhysics.fly(ground, at, t, env)
		var cost: float = Vector2(r["end"][0], r["end"][1]).distance_to(ground.cup) + absf(t["aim_deg"]) * 0.02
		cost += {"holed": -50.0, "rest": 0.0, "water": 400.0, "lava": 400.0, "out": 400.0}[r["outcome"]]
		cost += 15.0 if r["surface"] == "sand" else 0.0
		if cost < best_cost:
			best_cost = cost
			best = t
	return best


## One change every third hole, chosen by the hole only.
static func choose_change(state: WaiWorldState) -> WaiIntent:
	var next: int = int(state.data["hole"]) + 1
	match next % 9:
		2: return WaiIntent.make("shape_world", {"changes": [{"op": "wind", "speed": 7, "toward_deg": 90}]}, "The wind has other plans for this one.")
		5: return WaiIntent.make("shape_world", {"changes": [{"op": "raise", "along": 70, "right": 0, "radius": 20, "height": 5}]}, "A hill. Go over it or around it.")
		8: return WaiIntent.make("shape_world", {"changes": [{"op": "physics", "what": "gravity", "value": 0.5}]}, "You will feel lighter here.")
	return WaiIntent.make("watch")
