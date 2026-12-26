class_name GolfObservation
extends RefCounted
## What a golfer and the World are told, as data. Golfers get the same facts the
## person sees on screen, measured from their own ball.

const RESTRAINT := {
	"high": "Hold back. Most holes should be plain golf: do nothing on about two of every three breaks. Quiet makes the rare change matter. Being idle or bored is no reason to act. But never changing anything is dull too: when you have left two or more in a row alone, one small, playful change that treats everyone alike is welcome.",
	"medium": "Be sparing. Leave about every second hole alone.",
	"low": "Be lively. Change something at most breaks, but let the odd hole be plain golf.",
}


static func golfer(rules: GolfRules, id: String, state: WaiWorldState) -> Dictionary:
	var s := state.data
	var ground := rules.course(state)
	var facts := {
		"hole": rules.current_hole(state) + 1, "of_holes": s["holes"],
		"score": _score_line(rules, id, state),
		"company": _company(rules, id, state),
	}
	if rules.bodies:
		facts["places"] = _places(rules, id, state, ground)
	if s["phase"] == "break":
		facts["now"] = "Between holes. The tee is the next hole's. Get there when you like; the hole starts without waiting."
	elif s["balls"][id]["done"]:
		facts["now"] = "You are done with this hole. You are free until the next one; keep out of the line of whoever still putts."
	else:
		facts.merge(_shot_facts(rules, id, state, ground))
		if rules.has_plan.call(id):
			facts["now"] = "Your shot is chosen and your body is on it. Starting any behaviour now would replace it; talk, gesture or keep_quiet do not."
	return {"parts": [{"type": "text", "text": _golfer_brief(rules, id)}, {"type": "facts", "facts": facts}]}


## Which way a golfer looks, on the map: where it chose to look, else to the cup
## while it has a shot to choose, else the way it faces, which is often towards
## the other golfer. Its picture is taken so.
static func view_heading(rules: GolfRules, id: String, state: WaiWorldState) -> float:
	var body: GolfBody = (rules.bodies as GolfPlaces).bodies[id]
	if _studies_shot(rules, id, state):
		var to_cup := rules.course(state).cup - body.at()
		if to_cup.length() > 1.0:
			return to_cup.angle()
	return GolfCourse.to_map(body.gaze()).angle()


static func _studies_shot(rules: GolfRules, id: String, state: WaiWorldState) -> bool:
	var body: GolfBody = (rules.bodies as GolfPlaces).bodies[id]
	return is_nan(body.look) and rules.owes_shot(state, id) and not rules.has_plan.call(id)


static func view_caption(rules: GolfRules, id: String, state: WaiWorldState) -> String:
	var body: GolfBody = (rules.bodies as GolfPlaces).bodies[id]
	var towards := "the way you chose to look" if not is_nan(body.look) else ("the cup" if _studies_shot(rules, id, state) else "the way you face")
	return "The camera floats just behind your own character, who stands a little left of the middle, towards %s. The picture is 90 degrees wide, so bearing_deg 0 is its middle and 45 its right edge. Trust the numbers for distances and the picture for what is in the way." % towards


## Everything with a name, as map points and as seen from where the golfer stands.
static func _places(rules: GolfRules, id: String, state: WaiWorldState, ground: GolfCourse) -> Dictionary:
	var where := rules.bodies as GolfPlaces
	var me := (where.bodies[id] as GolfBody).at()
	var heading := view_heading(rules, id, state)
	var spots := {"tee": ground.tee, "cup": ground.cup}
	for g: String in state.data["golfers"]:
		if g != id:
			spots[g] = (where.bodies[g] as GolfBody).at()
		if rules.owes_shot(state, g):
			spots[g + "_ball"] = GolfRules.ball_at(state, g)
	var out := {"you": _point(me)}
	for k: String in spots:
		var way: Vector2 = spots[k] - me
		out[k] = _point(spots[k]).merged({"away_m": snappedf(way.length(), 0.1), "bearing_deg": roundi(rad_to_deg(wrapf(way.angle() - heading, -PI, PI)))})
	return out


static func _point(p: Vector2) -> Dictionary:
	var v := GolfCourse.to_3d(p.x, 0, p.y)
	return {"x": snappedf(v.x, 0.1), "z": snappedf(v.z, 0.1)}


static func _shot_facts(rules: GolfRules, id: String, state: WaiWorldState, ground: GolfCourse) -> Dictionary:
	var s := state.data
	var at := GolfRules.ball_at(state, id)
	var to_cup := ground.cup - at
	var line := to_cup.angle()
	var ahead: Array = []
	for f: Dictionary in s["layout"]["features"]:
		var p := Vector2(f["along"], f["right"])
		var d := (p - at).rotated(-line)
		if d.x < -10.0 or d.x > to_cup.length() + 25.0 or absf(d.y) > (12.0 if f.get("object") == "tree" else 28.0):
			continue
		var o := {"what": f.get("surface", f.get("object", "hill")), "forward_m": snappedf(d.x, 0.1), "right_m": snappedf(d.y, 0.1)}
		o.merge(_point(p))
		for k: String in ["radius", "size", "height"]:
			if f.has(k):
				o[k + "_m"] = f[k]
		ahead.append(o)
	ahead.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["forward_m"] < b["forward_m"])
	var wind := Vector2(s["wind"][0], s["wind"][1]).rotated(-line)
	var lie := ground.surface(at.x, at.y)
	var turn := rules.turn(state)
	var facts := {
		"now": "It is your turn to play." if turn == id else "You have a shot to play, after %s." % (turn if turn != "" else "the ball in the air stops"),
		"par": ground.hole["par"], "strokes_so_far_on_this_hole": s["balls"][id]["strokes"], "if_this_shot_goes_in_you_score": _score_name(int(s["balls"][id]["strokes"]) + 1 - int(ground.hole["par"])) + _standing_after(rules, id, state), "to_cup_m": snappedf(to_cup.length(), 0.1),
		"lie": lie, "lie_allows_power": GolfCourse.SURFACE[lie]["power"],
		"wind_mps": {"helping": snappedf(wind.x, 0.1), "to_the_right": snappedf(wind.y, 0.1)},
		"full_power_distance_m": rules.chart(state),
		"on_the_way": ahead,
		"ground_to_cup": _profile(ground, at),
		"slope_percent": {"at_ball": _slope(ground, at, line), "halfway": _slope(ground, at.lerp(ground.cup, 0.5), line), "at_cup": _slope(ground, ground.cup, line)},
	}
	if s["rules"] != GolfRules.normal_rules():
		facts["rules_this_hole"] = s["rules"]
	if s["physics"] != GolfPhysics.NORMAL:
		facts["nature_this_hole"] = s["physics"]
	if not s["laws"].is_empty():
		facts["laws_this_hole"] = s["laws"].map(func(l: Dictionary) -> Dictionary: return {"name": l["name"], "effect": l["tells_players"]})
	return facts


## The shape of the land from the ball to a little past the cup: [forward_m, height_m]
## with the ball's height as 0.
static func _profile(ground: GolfCourse, at: Vector2) -> Array:
	var to_cup := ground.cup - at
	var length := to_cup.length()
	if length < 1.0:
		return []
	var base := ground.height(at.x, at.y)
	var out: Array = []
	var steps := clampi(int(length / 4.0), 2, 10)
	for i in range(1, steps + 2):  # one step past the cup
		var d := length * i / steps
		var p := at + to_cup / length * d
		out.append([snappedf(d, 0.1), snappedf(ground.height(p.x, p.y) - base, 0.1)])
	return out


static func _slope(ground: GolfCourse, p: Vector2, line: float) -> Dictionary:
	var slope := ground.slope(p.x, p.y).rotated(-line) * 100.0
	return {"uphill_to_cup": snappedf(slope.x, 0.1), "uphill_to_right": snappedf(slope.y, 0.1)}


## What a holed shot would make of the match, as far as the others have come.
static func _standing_after(rules: GolfRules, id: String, state: WaiWorldState) -> String:
	var out := ""
	for g: String in state.data["golfers"]:
		if g == id:
			continue
		var d := GolfRules.total(state, id) + 1 - GolfRules.total(state, g)
		var so_far := "" if state.data["balls"][g]["done"] else ", who still has to finish this hole"
		out += "; in the whole match you would then be %s %s%s" % ["level with" if d == 0 else ("%d ahead of" % -d if d < 0 else "%d behind" % d), g, so_far]
	return out


static func _score_name(over: int) -> String:
	if over < -2:
		return "%d under par" % -over
	return ["eagle", "birdie", "par", "bogey", "double bogey"][over + 2] if over <= 2 else "%d over par" % over


static func _company(rules: GolfRules, id: String, state: WaiWorldState) -> Dictionary:
	var out := {}
	for g: String in state.data["golfers"]:
		if g == id:
			continue
		var b: Dictionary = state.data["balls"][g]
		var d := {"strokes_this_hole": b["strokes"] if state.data["phase"] == "play" else 0, "done_with_hole": b["done"]}
		if rules.bodies:
			d["stands_m_from_you"] = snappedf(rules.bodies.distance(id, g), 0.1)
		if not b["done"]:
			d["ball_to_cup_m"] = snappedf(GolfRules.ball_at(state, g).distance_to(rules.course(state).cup), 0.1)
		out[g] = d
	return out


## The arithmetic, spelled out: models misjudge who can still tie.
static func _score_line(rules: GolfRules, id: String, state: WaiWorldState) -> String:
	var s := state.data
	var parts: Array[String] = ["You have %d strokes in all." % GolfRules.total(state, id)]
	for g: String in s["golfers"]:
		if g != id:
			parts.append("%s has %d%s." % [g, GolfRules.total(state, g), "" if s["phase"] == "break" else (" and is done with this hole" if s["balls"][g]["done"] else " and is still playing this hole")])
	for g: String in s["golfers"]:
		var d := int(s["totals"][id]) - int(s["totals"][g])
		if g != id and rules.current_hole(state) > 0:
			parts.append("Over the finished holes you are %s %s." % ["level with" if d == 0 else ("%d ahead of" % -d if d < 0 else "%d behind" % d), g])
	parts.append("%d hole(s) come after this one." % (int(s["holes"]) - rules.current_hole(state) - 1))
	return " ".join(parts)


static func _golfer_brief(rules: GolfRules, id: String) -> String:
	return """%s

You are "%s", a golfer on foot, playing %d holes on one course. The fewest strokes in total wins. Whoever is further from the cup plays first. You walk together with %s, who can hear you, see all you do and talk to you.

You are asked what to do when something happens, when what you started is finished, and after check_back_in_s if you set it. Your body is yours: walk anywhere, look around, jump, swing a club in any direction, at any time. Behaviours (go_to, look, jump, swing, play_shot, do_steps) run in your body; starting one replaces the one that runs. The rest (talk, gesture, concede, keep_quiet) happens at once and leaves the body alone.
- Only a swing at your own ball, standing by it on your turn, is a stroke. Any other swing touches nothing.
- To play, use play_shot, or do it step by step: go_to %s_ball, look at the cup, then swing with target "cup". On your turn others wait for you, so do not dawdle.
- Between shots do what you feel like, or simply keep_quiet. You need not fill the time.
- x and z are metres on the map. Entities in `places` can be named as target.

Company matters as much as score:
- When the other golfer speaks to you, gestures or fools about, answer in words or in deeds: short, in character, about what they said or did. If it is your turn, answer in `say` along with your shot.
- Otherwise speak rarely. Silence during a round of golf is natural. Never comment on every shot. 15 words at most.
- You are "%s"; everything marked so is what you did or said yourself. Never address or praise yourself by name. The other golfer is a person. Say "you" to them, not their id. The third party, "%s", is the course itself.
- You can concede a putt that cannot matter or is very short, and they can do the same for you.

How to choose a stroke:
- Aim: play_shot counts aim_deg from the line to the cup, swing from its target; positive is right. Something `forward_m` ahead and `right_m` to the side sits at angle atan(right/forward).
- full_power_distance_m gives carry (in the air) and total (with roll) on flat fairway in still air. Distance is about proportional to power: total 100 at power 1 means 50 at power 0.5. Multiply by lie_allows_power for a poor lie. Wind helps or hurts, mostly the longer clubs.
- ground_to_cup lists [forward_m, height_m] from your ball. Add about 1 m of distance for each metre the target lies higher, and take off as much when it is lower.
- A ball that stops on a slope steeper than about 40%% in rough, 20%% on fairway or 7%% on a green rolls back down. A shot whose came_back_m is above 0 did that or bounced back: do not repeat it, land past the slope or play around it.
- The putter rolls. It is for greens and fairways; from rough or sand it stops after about half the distance or less, so chip with a wedge there. On a green its total is exact on flat ground; add about 13%% of extra distance for each 1%% of uphill slope, and take off as much for downhill. For each 1%% that the ground rises to the right, aim about 3 degrees further right, and to the left likewise. From more than 5 m, aim to finish just past the cup. A ball faster than %d m/s jumps over the cup.
- Water or leaving the course costs a penalty and you play again from the same spot. %d strokes is the most a hole can cost.""" % [
		rules.personas.get(id, "You are a golfer."), id, int(rules.config["holes"]),
		" and ".join(Array(rules.golfers).filter(func(g: String) -> bool: return g != id)), id, id, rules.world_id, int(GolfPhysics.CAPTURE_SPEED), int(rules.config["max_strokes"])]


## The World thinks about the next hole in that hole's own frame.
static func world(rules: GolfRules, state: WaiWorldState) -> Dictionary:
	var s := state.data
	var facts := {"score": {}, "holes_left": int(s["holes"]) - int(s["hole"]) - 1, "holes_you_left_alone_in_a_row": s["quiet_holes"], "scorecard_so_far": s["card"]}
	for g: String in s["golfers"]:
		facts["score"][g] = GolfRules.total(state, g)
	if rules.may_change(state):
		var ground := rules.course(state)
		var length := ground.tee.distance_to(ground.green_centre())
		var near: Array = []
		for f: Dictionary in s["layout"]["features"]:
			var p := ground.to_hole(Vector2(f["along"], f["right"]))
			if p.x < -10.0 or p.x > length + 25.0 or absf(p.y) > 40.0:
				continue
			var o := {"id": f["id"], "what": f.get("surface", f.get("object", "hill")), "along": snappedf(p.x, 0.1), "right": snappedf(p.y, 0.1)}
			for k: String in ["radius", "size", "height"]:
				if f.has(k):
					o[k] = f[k]
			near.append(o)
		var wind := Vector2(s["wind"][0], s["wind"][1])
		facts["next_hole"] = {
			"number": rules.current_hole(state) + 1, "par": ground.hole["par"], "length_m": snappedf(length, 1.0), "green_radius": ground.hole["green_radius"],
			"cup": _pair(ground.to_hole(ground.cup)), "fairway": ground.hole["fairway"].map(func(p: Array) -> Array: return _pair(ground.to_hole(Vector2(p[0], p[1])))),
			"wind": {"speed": snappedf(wind.length(), 0.1), "toward_deg": roundi(rad_to_deg(wrapf(wind.angle() - ground.axis, -PI, PI)))}, "things": near,
		}
		facts["full_power_distance_m"] = rules.chart(state)
	return {"parts": [{"type": "text", "text": _world_brief(rules, state)}, {"type": "facts", "facts": facts}]}


static func _pair(p: Vector2) -> Array:
	return [snappedf(p.x, 0.1), snappedf(p.y, 0.1)]


static func _world_brief(rules: GolfRules, state: WaiWorldState) -> String:
	var text := """%s

Golfers %s walk %d holes on you; the fewest strokes in total wins. You are asked only between holes. Whatever you do applies to all golfers alike. Land you change stays; wind, physics, rules and laws last for the next hole and then go back to normal.

%s
- Act when it answers something: what the golfers just did, what they said, or a match that has gone one-sided. At most one idea, and small enough to explain in a sentence.
- A hole must stay fun and playable. Do not help or punish one golfer.
- Speak only if you changed something or were spoken to, in one plain sentence of 15 words at most. Say only what is true, and how big it is. When you leave things alone, leave `say` out.""" % [
		rules.personas.get(rules.world_id, "You are the World."), " and ".join(rules.golfers), int(rules.config["holes"]), RESTRAINT[rules.config.get("world_restraint", "high")]]
	if not rules.may_change(state):
		return text + "\n\nThe match is about to start. The first hole is always played as it is. Say one short sentence of welcome, or nothing."
	text += "\n\nPositions are metres in the next hole's own frame: `along` runs from the tee (0) towards the cup, `right` is to the right of that line."
	if rules.world_power >= WaiRole.Power.CODE:
		var triggers: Array = []
		for t: String in GolfRuleCode.TRIGGERS:
			triggers.append("  %s: %s" % [t, GolfRuleCode.TRIGGERS[t]])
		text += """

A law is a rule you write as code: a trigger, an optional `when` condition and `set`, which maps outputs to expressions. Use one rarely.
Triggers:
%s
Readable: %s. surface is one of %s.
Settable on launch, tick and bounce: %s. Settable on rest: %s (along and right move the ball; penalty adds strokes, from -1 to 2).
Functions: %s. Operators: + - * / %% < > == != and or not, and `a if condition else b`.
Example:
  {"op": "write_law", "name": "Trampoline sand", "tells_players": "Sand throws the ball back up.", "trigger": "bounce", "when": "surface == 'sand'", "set": {"v_up": "12"}}
tells_players must match the code exactly. bounce fires on every bounce (use bounces == 1 for the first), a distance condition holds on any surface unless you also test surface, and a rest law that puts the ball within cup_radius of the cup holes it. Anything refused is announced to the golfers. A law that fails while it runs is struck out.""" % ["\n".join(triggers), GolfRuleCode.INPUT_HELP, ", ".join(GolfCourse.SURFACES),
			", ".join(GolfRuleCode.FLIGHT_OUTPUTS), ", ".join(GolfRuleCode.REST_OUTPUTS), ", ".join(GolfRuleCode.FUNCTIONS)]
	return text
