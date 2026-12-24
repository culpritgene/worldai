class_name GolfScriptPolicy
extends RefCounted
## Golf without a model: a competent golfer and a mild-mannered world. They play
## in tests, and stand in when a mind cannot be reached.


static func golfer(rules: GolfRules, runner: WaiMatchRunner) -> WaiScriptController:
	return WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		return choose_swing(rules, r.actor_id, runner.state))


static func world(runner: WaiMatchRunner) -> WaiScriptController:
	return WaiScriptController.make(func(_r: WaiDecisionRequest) -> WaiIntent:
		return choose_change(runner.state))


## Rehearse a handful of swings and take the one that ends best.
static func choose_swing(rules: GolfRules, id: String, state: WaiWorldState) -> WaiIntent:
	var ground := rules.course(state)
	var chart := rules.chart(state)
	var env := rules.env(state, id)
	var ball: Dictionary = state.data["balls"][id]
	var at := Vector2(ball["at"][0], ball["at"][1])
	var d := at.distance_to(ground.cup)
	var lie := ground.surface(at.x, at.y)
	var give: float = GolfCourse.SURFACE[lie]["power"]
	var tries: Array[Dictionary] = []
	if lie == "green" or (d < 14.0 and lie != "sand"):
		var full: float = chart["putter"]["total"] * give
		for reach: float in [0.9, 1.02, 1.12, 1.25, 1.45]:
			for aim: float in [0.0, -4.0, 4.0]:
				tries.append({"club": "putter", "aim_deg": aim, "power": clampf(d * reach / full, 0.01, 1.0)})
	else:
		var club := "driver"
		for c in GolfPhysics.CLUB_NAMES:  # longest to shortest
			if c != "putter" and chart[c]["total"] * give >= d:
				club = c
		for reach: float in [0.85, 0.95, 1.03]:
			for aim: float in [0.0, -7.0, 7.0, 14.0, -14.0]:
				tries.append({"club": club, "aim_deg": aim, "power": clampf(d * reach / (chart[club]["total"] * give), 0.03, 1.0)})
	var best := tries[0]
	var best_cost := INF
	for t in tries:
		var r := GolfPhysics.fly(ground, at, t, env)
		var cost: float = Vector2(r["end"][0], r["end"][1]).distance_to(ground.cup) + absf(t["aim_deg"]) * 0.02
		cost += {"holed": -50.0, "rest": 0.0, "water": 400.0, "out": 400.0}[r["outcome"]]
		cost += 15.0 if r["surface"] == "sand" else 0.0
		if cost < best_cost:
			best_cost = cost
			best = t
	return WaiIntent.make("swing", best)


## Small, varied, harmless changes that depend only on the hole and round.
static func choose_change(state: WaiWorldState) -> WaiIntent:
	var s := state.data
	var turn: int = int(s["hole"]) * 3 + int(s["round"])
	var cup := Vector2(s["layout"]["cup"][0], s["layout"]["cup"][1])
	var changes: Array = []
	var line := ""
	match turn % 5:
		1:
			changes = [{"op": "wind", "speed": 3 + turn % 4, "toward_deg": (turn * 67) % 360 - 180}]
			line = "The wind turns."
		2:
			changes = [{"op": "place", "object": "bumper", "along": cup.x + 9.0, "right": cup.y + 5.0, "size": 2.0}]
			line = "Something round and springy grows behind the cup."
		3:
			changes = [{"op": "raise", "along": cup.x * 0.55, "right": -12.0, "radius": 22.0, "height": 5.0}]
			line = "A hill rises by the fairway."
		4:
			changes = [{"op": "paint", "surface": "ice", "along": cup.x - 24.0, "right": cup.y + 8.0, "radius": 7.0}]
			line = "A cold patch spreads short of the green."
	return WaiIntent.make("shape_world", {"changes": changes}, line) if not changes.is_empty() else WaiIntent.make("watch")
