class_name GolfObservation
extends RefCounted
## What a golfer and the world are told, as data. Golfers get the same facts the
## person sees on screen: distances from their own ball, not course coordinates.


static func golfer(rules: GolfRules, id: String, state: WaiWorldState) -> Dictionary:
	var s := state.data
	var ground := rules.course(state)
	var at := Vector2(s["balls"][id]["at"][0], s["balls"][id]["at"][1])
	var to_cup := ground.cup - at
	var line := to_cup.angle()
	var ahead: Array = []
	for f: Dictionary in s["layout"]["features"]:
		if f["op"] == "raise":
			ahead.append(_seen_from(f, at, line, "hill" if f["height"] > 0 else "hollow", {"height_m": f["height"], "radius_m": f["radius"]}))
		elif f["op"] == "paint":
			ahead.append(_seen_from(f, at, line, f["surface"], {"radius_m": f["radius"]}))
		else:
			ahead.append(_seen_from(f, at, line, f["object"], {"size_m": f["size"]}))
	ahead = ahead.filter(func(o: Dictionary) -> bool: return o["forward_m"] > -10.0 and o["forward_m"] < to_cup.length() + 40.0 and absf(o["right_m"]) < 35.0)
	var wind := Vector2(s["wind"][0], s["wind"][1]).rotated(-line)
	var lie := ground.surface(at.x, at.y)
	var facts := {
		"hole": int(s["hole"]) + 1, "of_holes": s["holes"], "par": s["layout"]["par"], "round": s["round"],
		"to_cup_m": snappedf(to_cup.length(), 0.1),
		"cup_is_higher_by_m": snappedf(ground.height(ground.cup.x, ground.cup.y) - ground.height(at.x, at.y), 0.1),
		"lie": lie, "lie_allows_power": GolfCourse.SURFACE[lie]["power"],
		"wind_mps": {"helping": snappedf(wind.x, 0.1), "to_the_right": snappedf(wind.y, 0.1)},
		"full_power_distance_m": rules.chart(state),
		"on_the_way": ahead,
		"score": _score_line(rules, id, state),
		"your_strokes_this_hole": s["balls"][id]["strokes"],
		"you_trail_by": rules.behind(state, id),
		"others": _others(s, id, ground),
		"rules": s["rules"], "laws": s["laws"].map(func(l: Dictionary) -> Dictionary: return {"name": l["name"], "effect": l["tells_players"]}),
	}
	if s["physics"] != GolfPhysics.NORMAL:
		facts["nature_is_changed"] = s["physics"]
	if lie == "green" or to_cup.length() < 25.0:
		var slope := ground.slope(at.lerp(ground.cup, 0.5).x, at.lerp(ground.cup, 0.5).y).rotated(-line)
		facts["slope_halfway"] = {"uphill_to_cup_percent": snappedf(slope.x * 100.0, 0.1), "uphill_to_right_percent": snappedf(slope.y * 100.0, 0.1)}
	return {"parts": [{"type": "text", "text": _golfer_brief(rules, id)}, {"type": "facts", "facts": facts}]}


## The arithmetic, spelled out: models misjudge who can still tie.
static func _score_line(rules: GolfRules, id: String, state: WaiWorldState) -> String:
	var s := state.data
	var parts: Array[String] = ["If your next swing goes in, your total is %d." % (int(s["totals"][id]) + int(s["balls"][id]["strokes"]) + 1)]
	for g: String in s["golfers"]:
		if g != id:
			var b: Dictionary = s["balls"][g]
			parts.append("%s has %d%s." % [g, int(s["totals"][g]) + int(b["strokes"]), " and has finished this hole" if b["done"] else " and is still playing this hole"])
	parts.append("%d more hole(s) after this one." % (int(s["holes"]) - int(s["hole"]) - 1))
	return " ".join(parts)


static func _golfer_brief(rules: GolfRules, id: String) -> String:
	return """%s

You play golf over %d holes as "%s"; the fewest strokes in total wins. Everyone swings at the same time each round. Between rounds the World may change the land, the weather and even the rules, so read them every time.

How to choose a swing:
- aim_deg 0 is straight at the cup; positive is right. An object `forward_m` ahead and `right_m` to the side sits at angle atan(right/forward).
- full_power_distance_m gives carry (in the air) and total (with roll) on flat fairway in still air. Distance is about proportional to power: total 100 at power 1 means 50 at power 0.5. Multiply by lie_allows_power for a poor lie. Wind helps or hurts, mostly the longer clubs.
- The putter rolls. On a green its total is exact on flat ground; add about 13%% of extra distance for each 1%% of uphill slope, and take off as much for downhill. From more than 5 m, aim to finish just past the cup. A ball faster than %d m/s jumps over the cup.
- Going into water or off the course costs a penalty and you play again from the same spot. %d strokes is the most a hole can cost.""" % [
		rules.personas.get(id, "You are a golfer."), int(rules.config["holes"]), id, int(GolfPhysics.CAPTURE_SPEED), int(rules.config["max_strokes"])]


static func _seen_from(f: Dictionary, at: Vector2, line: float, what: String, more: Dictionary) -> Dictionary:
	var d := (Vector2(f["along"], f["right"]) - at).rotated(-line)
	var out := {"what": what, "forward_m": snappedf(d.x, 0.1), "right_m": snappedf(d.y, 0.1)}
	out.merge(more)
	return out


static func _others(s: Dictionary, id: String, ground: GolfCourse) -> Dictionary:
	var out := {}
	for g: String in s["golfers"]:
		if g != id:
			out[g] = _standing(s, g, ground)
	return out


static func _standing(s: Dictionary, g: String, ground: GolfCourse) -> Dictionary:
	var b: Dictionary = s["balls"][g]
	var d := {"strokes_this_hole": b["strokes"], "total_before_this_hole": s["totals"][g], "total_so_far": int(s["totals"][g]) + int(b["strokes"]), "in_the_cup": b["holed"], "finished_hole": b["done"]}
	if not b["done"]:
		d["to_cup_m"] = snappedf(Vector2(b["at"][0], b["at"][1]).distance_to(ground.cup), 0.1)
		d["lie"] = ground.surface(b["at"][0], b["at"][1])
	return d


static func world(rules: GolfRules, state: WaiWorldState) -> Dictionary:
	var s := state.data
	var ground := rules.course(state)
	var golfers := {}
	for g: String in s["golfers"]:
		golfers[g] = _standing(s, g, ground)
		if not s["balls"][g]["done"]:
			golfers[g]["along"] = s["balls"][g]["at"][0]
			golfers[g]["right"] = s["balls"][g]["at"][1]
	var layout: Dictionary = s["layout"]
	var facts := {
		"hole": int(s["hole"]) + 1, "of_holes": s["holes"], "par": layout["par"], "round": s["round"],
		"tee": [0, 0], "cup": layout["cup"], "green": {"centre": layout["green"], "radius": layout["green_radius"]},
		"fairway_centre_line": layout["fairway"], "fairway_half_width": layout["fairway_half_width"],
		"course_along": [-GolfCourse.BACK, ground.length + GolfCourse.BEYOND], "course_right": [-GolfCourse.HALF_WIDTH, GolfCourse.HALF_WIDTH],
		"features": layout["features"], "wind_along_right_mps": s["wind"], "physics": s["physics"],
		"rules": s["rules"], "laws": s["laws"], "more_laws_allowed": int(rules.config["max_laws"]) - s["laws"].size(), "golfers": golfers, "full_power_distance_m": rules.chart(state),
	}
	return {"parts": [{"type": "text", "text": _world_brief(rules)}, {"type": "facts", "facts": facts}]}


static func _world_brief(rules: GolfRules) -> String:
	var text := """%s

Golfers %s play %d holes on you; the fewest strokes in total wins. You act once at the start of each round, before they all swing at the same moment. Whatever you do hits them all alike.

How to be a good World:
- Play with them. React to what just happened and to what they say to you. Surprise them, set up drama, reward bravery, and give whoever is losing a way back.
- Leave the hole playable: there must be a sensible route to the cup. Change something in most rounds, starting with the first: the golfers came to play against a living course, not a still one. One bold idea beats three small ones, and vary your powers over the match.
- With `say`, tell the golfers in one or two short sentences what you changed or what you hint at. Do not lie about rules.

Positions are metres: `along` runs from the tee (0) towards the cup, `right` is to the right of that line.""" % [
		rules.personas.get(rules.world_id, "You are the World."), " and ".join(rules.golfers), int(rules.config["holes"])]
	if rules.world_power >= WaiRole.Power.CODE:
		var triggers: Array = []
		for t: String in GolfRuleCode.TRIGGERS:
			triggers.append("  %s: %s" % [t, GolfRuleCode.TRIGGERS[t]])
		text += """

Laws are your deepest power: rules you write as code. A law has a trigger, an optional `when` condition and `set`, which maps outputs to expressions.
Triggers:
%s
Readable: %s. surface is one of %s.
Settable on launch, tick and bounce: %s. Settable on rest: %s (along and right move the ball; penalty adds strokes, from -1 to 2).
Functions: %s. Operators: + - * / %% < > == != and or not, and `a if condition else b`.
Examples:
  {"op": "write_law", "name": "Trampoline sand", "tells_players": "Sand throws the ball back up.", "trigger": "bounce", "when": "surface == 'sand'", "set": {"v_up": "12"}}
  {"op": "write_law", "name": "Hungry cup", "tells_players": "Within 8 m, the cup pulls rolling balls in.", "trigger": "tick", "when": "dist < 8 and height < 0.2 and speed > 0.3", "set": {"v_along": "v_along + (cup_along - along) / dist * 0.08", "v_right": "v_right + (cup_right - right) / dist * 0.08"}}
tells_players must match the code exactly. bounce fires on every bounce (use bounces == 1 for the first), a distance condition holds on any surface unless you also test surface, and a rest law that puts the ball within cup_radius of the cup holes it.
When more_laws_allowed is 0, repeal a law first, in the same turn. Anything refused is announced to the golfers. A law that fails while it runs is struck out.""" % ["\n".join(triggers), GolfRuleCode.INPUT_HELP, ", ".join(GolfCourse.SURFACES),
			", ".join(GolfRuleCode.FLIGHT_OUTPUTS), ", ".join(GolfRuleCode.REST_OUTPUTS), ", ".join(GolfRuleCode.FUNCTIONS)]
	return text
