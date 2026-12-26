class_name GolfObservation
extends RefCounted
## What a golfer and the World are told, as data. Golfers get the same facts the
## person sees on screen, measured from their own ball.

const HARD_ADVICE := """- This is a hard course. The straight way to the cup is often the wrong one: compare a bold line with a safe one that leaves an easy next stroke, and count what a miss would cost.
- typical_miss is how far a stroke with each club usually strays from this lie, to either side, long or short. Above 80% power it grows quickly; full spin or curve adds half again. A longer club swung easily is often better than a short one at full power.
- Wind is stronger the higher a ball flies: about half of wind_mps near the ground, all of it at 12 m, more above.
"""

const RESTRAINT := {
	"wild": "Be a menace, and be original. Act at every break. Plain hazards bore everybody: think of things no golf course has ever done, in the land, in the sky, in the rules and above all in code. Something that hunts the golfers, steals balls, changes its mind, holds a grudge, can be talked to, bribed, beaten or outwitted. Build on what happened: come back to earlier jokes, answer what they said, punish swagger, spoil a lead. Nothing is off limits except boredom, and never do the same trick twice.",
	"high": "Hold back. Most holes should be plain golf: do nothing on about two of every three breaks. Quiet makes the rare change matter. Being idle or bored is no reason to act. But never changing anything is dull too: when you have left two or more in a row alone, one small, playful change that treats everyone alike is welcome.",
	"medium": "Be sparing. Leave about every second hole alone.",
	"low": "Be lively. Change something at most breaks, but let the odd hole be plain golf.",
}


const OBJECT_NOTES := {
	"log": "0.9 m high, stops a rolling ball", "ramp": "launches a rolling ball", "fan": "wind that pushes a ball in the air, up to 28 m high", "windmill": "turning blades that swat balls near the ground and up to its top",
	"portal": "balls and people that enter come out at its other end", "bumper": "throws the ball back faster", "wall": "3 m high",
}
const EXAMPLE := """
var angry = 0
var victim = ""

func start():
	say("Who woke me?")

func tick(dt):
	angry = max(0, angry - dt * 0.1)
	if holding() != "":
		fly_to(pos("tee"), 6, 7)
		if distance(pos("me"), pos("tee")) < 15: drop_ball(Vector2(8, 0), 3)
		return
	victim = nearest_golfer()
	if victim == "" or time() < 12:
		fly_to(pos("cup") + rotated(Vector2(20, 0), time() * 0.4), 9, 6)
		return
	var gap = distance(pos("me"), pos(victim))
	walk_to(pos(victim), 4 + angry)
	if gap < 8 and angry > 2: breathe_fire(pos(victim))

func touched(who):
	if swallow(who, 3): say("Crunchy.")

func hit_by_club(who, power):
	angry += 1
	push(who, (pos(who) - pos("me")) * 2)
	if angry > 4:
		say("Enough! I am going home.")
		vanish()

func heard(who, text):
	if "sorry" in text: angry = 0
"""


static func golfer(rules: GolfRules, id: String, state: WaiWorldState) -> Dictionary:
	var s := state.data
	var ground := rules.course(state)
	var facts := {
		"hole": rules.current_hole(state) + 1, "of_holes": s["holes"],
		"score": _score_line(rules, id, state),
		"company": _company(rules, id, state),
	}
	var things := _creatures(rules, id, state)
	if not things.is_empty():
		facts["written_by_the_world"] = things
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
			spots[g + "_ball"] = where.ball_of.call(g) if where.ball_of else GolfRules.ball_at(state, g)
	for t: Dictionary in state.data["things"]:
		var c: GolfCreature = where.creature_of.call(t["name"])
		if c:
			spots[t["name"]] = c.at
	var out := {"you": _point(me)}
	for k: String in spots:
		var way: Vector2 = spots[k] - me
		out[k] = _point(spots[k]).merged({"away_m": snappedf(way.length(), 0.1), "bearing_deg": roundi(rad_to_deg(wrapf(way.angle() - heading, -PI, PI)))})
	return out


## What the World wrote for this hole, as far as golfers are told or can see.
static func _creatures(rules: GolfRules, id: String, state: WaiWorldState) -> Array:
	var out: Array = []
	for t: Dictionary in state.data["things"]:
		if t.has("broken"):
			continue
		var o := {"name": t["name"], "looks_like": {"parts": "something odd", "none": "nothing you can see"}.get(t["look"], t["look"]), "said_about_it": t["tells_players"]}
		var c: GolfCreature = (rules.bodies as GolfPlaces).creature_of.call(t["name"]) if rules.bodies else null
		if c:
			o.merge({"size_m": snappedf(c.size * 2.0, 0.1), "above_ground_m": snappedf(c.height, 0.1), "moves_at_mps": snappedf(c.speed_now, 0.1), "away_m": snappedf(c.at.distance_to((rules.bodies as GolfPlaces).bodies[id].at()), 0.1)})
			if c.holding != "":
				o["carries_the_ball_of"] = c.holding
		out.append(o)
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
		if GolfCourse.SURFACE_NOTES.has(o["what"]):
			o["effect"] = GolfCourse.SURFACE_NOTES[o["what"]]
		if OBJECT_NOTES.has(o["what"]):
			o["effect"] = OBJECT_NOTES[o["what"]]
		if f.has("toward_deg") and o["what"] != "windmill":
			o["pushes_toward_deg"] = roundi(wrapf(float(f["toward_deg"]) - rad_to_deg(line), -180.0, 180.0))
		if f.has("exit_along"):
			var e := (Vector2(f["exit_along"], f["exit_right"]) - at).rotated(-line)
			o.merge({"other_end_forward_m": snappedf(e.x, 0.1), "other_end_right_m": snappedf(e.y, 0.1)})
		for k: String in ["radius", "size", "height"]:
			if f.has(k):
				o[k + "_m"] = f[k]
		ahead.append(o)
	ahead.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["forward_m"] < b["forward_m"])
	var wind := Vector2(s["wind"][0], s["wind"][1]).rotated(-line)
	var lie := ground.surface(at.x, at.y)
	var lies := {}
	for c in GolfPhysics.CLUB_NAMES:
		lies[c] = GolfPhysics.lie_power(c, lie)
	var turn := rules.turn(state)
	var facts := {
		"now": "It is your turn to play." if turn == id else "You have a shot to play, after %s." % (turn if turn != "" else "the ball in the air stops"),
		"par": ground.hole["par"], "strokes_so_far_on_this_hole": s["balls"][id]["strokes"], "if_this_shot_goes_in_you_score": _score_name(int(s["balls"][id]["strokes"]) + 1 - int(ground.hole["par"])) + _standing_after(rules, id, state), "to_cup_m": snappedf(to_cup.length(), 0.1),
		"lie": lie, "share_of_full_shot_from_this_lie": lies,
		"wind_mps": {"helping": snappedf(wind.x, 0.1), "to_the_right": snappedf(wind.y, 0.1)},
		"full_power_distance_m": rules.chart(state), "full_power_shaped_m": rules.shaping(state),
		"on_the_way": ahead,
		"ground_to_cup": _profile(ground, at),
		"slope_percent": {"at_ball": _slope(ground, at, line), "halfway": _slope(ground, at.lerp(ground.cup, 0.5), line), "at_cup": _slope(ground, ground.cup, line)},
	}
	if rules.hard():
		facts["typical_miss"] = _typical_miss(rules, lie)
		for k: String in facts["slope_percent"]:
			facts["slope_percent"][k] = _read_slope(facts["slope_percent"][k])
		facts["slope"] = facts["slope_percent"]
		facts.erase("slope_percent")
		facts["ground_to_cup"] = facts["ground_to_cup"].map(func(p: Array) -> Array: return [roundi(p[0]), roundi(p[1])])
	if s["rules"] != GolfRules.normal_rules(s["layout"]):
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


## Hard: how a slope looks to the eye, not its number. It has to be judged.
static func _read_slope(slope: Dictionary) -> String:
	var words: Array[String] = []
	for k: Array in [["uphill_to_cup", "uphill to the cup", "downhill to the cup"], ["uphill_to_right", "falls to the left", "falls to the right"]]:
		var size := absf(slope[k[0]])
		if size >= 0.7:
			words.append("%s %s" % ["slightly" if size < 2.0 else ("clearly" if size < 4.0 else ("strongly" if size < 8.0 else "steeply")), k[1] if slope[k[0]] > 0 else k[2]])
	return ", ".join(words) if not words.is_empty() else "about level"


static func _typical_miss(rules: GolfRules, lie: String) -> Dictionary:
	var out := {}
	for c in GolfPhysics.CLUB_NAMES:
		var pair: Array = []
		for power: float in [0.8, 1.0]:
			var risk := GolfPhysics.risk({"club": c, "power": power}, lie)
			pair.append("%.1f deg, %.0f%% of distance" % [float(rules.config["aim_error_deg"]) * risk, 100.0 * float(rules.config["power_error"]) * risk])
		out[c] = {"up_to_80_percent_power": pair[0], "full_power": pair[1]}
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

You are asked what to do when something happens, when what you started is finished, and after check_back_in_s if you set it. Your body is yours: walk anywhere, look around, jump, swing a club in any direction, at any time. Behaviours (go_to, look, jump, swing, play_shot, kick, do_steps) run in your body; starting one replaces the one that runs. The rest (talk, gesture, concede, keep_quiet) happens at once and leaves the body alone.
- Only a swing at your own ball, standing by it on your turn, is a stroke. Any other swing moves no ball, but it hurts a creature that stands within reach.
- Balls are solid. A flying ball that meets a golfer glances off, and a fast one knocks them flat. A rolling ball that meets another ball moves it. So mind who stands in your line, and do not stand in theirs, unless you mean to.
- Feet move balls: kick, or running into a resting ball by jumping about, sends it off, and it is played from there. Each kick costs the kicker %d stroke. It can be worth it, for your own ball or for theirs.
- The World may send creatures and machines (written_by_the_world). They can knock you over, swallow you, carry balls off, or worse. When you are down you cannot act, and what you had started is lost. Then you are left alone for %d s. You can run, jump, talk to them, hit them with a club (swing with target set to their name) or with a ball, or play on quickly. They are in `places` by name.
- To play, use play_shot, or do it step by step: go_to %s_ball, look at the cup, then swing with target "cup". On your turn others wait for you, so do not dawdle.
- Between shots do what you feel like, or simply keep_quiet. You need not fill the time.
- x and z are metres on the map. Entities in `places` can be named as target.

Company matters as much as score:
- Be somebody, not a commentator. You have a life outside this course, moods, opinions and things on your mind; let them show. Talk may wander off golf, ask something real, tell half a story, or come back to something from earlier.
- When the other golfer speaks to you, gestures or fools about, answer the way a person would: with words, with a deed, or by letting it pass. A direct question gets an answer. If it is your turn, answer in `say` along with your shot.
- Silence is the normal state. Most shots need no comment, and boasting about the next one gets old at once. A few words are often best; 15 at most.
- You are "%s"; everything marked so is what you did or said yourself. Never address or praise yourself by name. The other golfer is %s. Say "you" to them, never their name. The third party, "%s", is the course itself.
- You can concede a putt shorter than %s m, and they can do the same for you.%s

How to choose a stroke:
- Aim: play_shot counts aim_deg from the line to the cup, swing from its target; positive is right. Something `forward_m` ahead and `right_m` to the side sits at angle atan(right/forward).
- full_power_distance_m gives carry (in the air) and total (with roll) on flat fairway in still air. Distance is about proportional to power: total 100 at power 1 means 50 at power 0.5. Multiply by share_of_full_shot_from_this_lie for a poor lie; it differs by club. Wind helps or hurts, mostly the longer clubs.
- Clubs: %s.
- spin and curve shape a stroke; both default to 0. full_power_shaped_m gives [carry, total] with full backspin (spin 1) and full topspin (spin -1), and curve_m, how far to the right a full shot with curve 1 ends; less curve bends less, and a short shot bends much less. Backspin stops a chip on the green; topspin runs under wind and fans; curve goes round trees, windmills and whoever stands in the way: aim off to one side and bend it back.
- on_the_way lists what lies between you and the cup, with its effect. pushes_toward_deg counts from the line to the cup, positive to the right. Use them: a ramp, a boost belt or a portal can save a stroke.
- ground_to_cup lists [forward_m, height_m] from your ball. Add about 1 m of distance for each metre the target lies higher, and take off as much when it is lower.
- A ball that stops on a slope steeper than about 40%% in rough, 20%% on fairway or 7%% on a green rolls back down. A shot whose came_back_m is above 0 did that or bounced back: do not repeat it, land past the slope or play around it.
%s- The putter rolls. It is for greens and fairways; from rough or sand it stops after about half the distance or less, so chip with a wedge there. On a green its total is exact on flat ground; %s From more than 5 m, aim to finish just past the cup. %s
- Water, lava or leaving the course costs a penalty and you play again from the same spot. %d strokes is the most a hole can cost.""" % [
		rules.personas.get(id, "You are a golfer."), id, int(rules.config["holes"]),
		" and ".join(Array(rules.golfers).filter(func(g: String) -> bool: return g != id)), GolfRules.KICK_COST, int(GolfBody.SAFE_S), id, id,
		"another AI player" if Array(rules.golfers).all(func(g: String) -> bool: return g in rules.ai_golfers) else "a person", rules.world_id,
		rules.gimme(), " Anything longer has to be holed. You are both here to win: be friendly in words, not with strokes." if rules.hard() else "",
		"; ".join(Array(GolfPhysics.CLUB_NAMES).map(func(c: String) -> String: return "%s: %s" % [c, GolfPhysics.CLUB_NOTES[c]])), HARD_ADVICE if rules.hard() else "",
		"play more for an uphill putt, less for a downhill one, and aim to the high side of a slope across the line. How much, you have to judge: slope describes it in words only, the picture shows it, and past_cup_m and right_of_cup_m of your earlier strokes tell you how you misread it" if rules.hard() else "add about 13% of extra distance for each 1% of uphill slope, and take off as much for downhill. For each 1% that the ground rises to the right, aim about 3 degrees further right, and to the left likewise",
		"The cup is small and takes a ball up to 3 m/s in its middle, much less at its edge, so a putt hit hard lips out." if rules.hard() else "A ball faster than 7 m/s jumps over the cup.", int(rules.config["max_strokes"])]


## The World thinks about the next hole in that hole's own frame.
static func world(rules: GolfRules, state: WaiWorldState) -> Dictionary:
	var s := state.data
	var facts := {"score": {}, "holes_left": int(s["holes"]) - int(s["hole"]) - 1, "holes_you_left_alone_in_a_row": s["quiet_holes"], "scorecard_so_far": s["card"]}
	for g: String in s["golfers"]:
		facts["score"][g] = GolfRules.total(state, g)
	if not s["things"].is_empty():
		facts["your_programs"] = s["things"].map(func(t: Dictionary) -> Dictionary:
			var o := {"name": t["name"], "holes_left": t["holes_left"], "source": t["source"]}
			if t.has("broken"):
				o["stopped_by_this_error"] = t["broken"]
			return o)
	if rules.may_change(state):
		facts["changes_left_now"] = int(rules.config["changes_per_break"]) - int(s["break_changes"])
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
			if f.has("toward_deg"):
				o["toward_deg"] = roundi(wrapf(float(f["toward_deg"]) - rad_to_deg(ground.axis), -180.0, 180.0))
			near.append(o)
		var wind := Vector2(s["wind"][0], s["wind"][1])
		facts["next_hole"] = {
			"number": rules.current_hole(state) + 1, "par": ground.hole["par"], "length_m": snappedf(length, 1.0), "green_radius": ground.hole["green_radius"],
			"cup": _pair(ground.to_hole(ground.cup)), "fairway": ground.hole["fairway"].map(func(p: Array) -> Array: return _pair(ground.to_hole(Vector2(p[0], p[1])))),
			"wind": {"speed": snappedf(wind.length(), 0.1), "toward_deg": roundi(rad_to_deg(wrapf(wind.angle() - ground.axis, -PI, PI)))}, "things": near,
		}
		facts["full_power_distance_m"] = rules.chart(state)
	if not rules.may_change(state):
		facts["now"] = "The match is about to start. The first hole is always played as it is. Say one short sentence of welcome, or nothing."
	return {"parts": [{"type": "text", "text": _world_brief(rules)}, {"type": "facts", "facts": facts}]}


static func _pair(p: Vector2) -> Array:
	return [snappedf(p.x, 0.1), snappedf(p.y, 0.1)]


## The same all match long, so that the World can stay in one conversation.
static func _world_brief(rules: GolfRules) -> String:
	var mood: String = rules.config.get("world_restraint", "high")
	var text := """%s

Golfers %s walk %d holes on you; the fewest strokes in total wins. You are asked only between holes. Land you change stays; wind, physics, rules and laws last for the next hole and then go back to normal. Programs last as many holes as you say.

%s
%s
- Speak only if you changed something or were spoken to, in one plain sentence of 15 words at most. Say only what is true, and how big it is. When you leave things alone, leave `say` out.""" % [
		rules.personas.get(rules.world_id, "You are the World."), " and ".join(rules.golfers), int(rules.config["holes"]), RESTRAINT[mood], """- Go for one strong idea carried through land, code and words together rather than three small ones. It should change what the golfers do, not only how it looks.
- A hole must stay possible to finish. Give your creations a weakness and hint at it.""" if mood == "wild" else """- Act when it answers something: what the golfers just did, what they said, or a match that has gone one-sided. At most one idea, and small enough to explain in a sentence.
- A hole must stay fun and playable. Do not help or punish one golfer."""]
	text += "\n\nPositions are metres in the next hole's own frame: `along` runs from the tee (0) towards the cup, `right` is to the right of that line."
	if rules.world_power >= WaiRole.Power.CODE:
		var triggers: Array = []
		for t: String in GolfRuleCode.TRIGGERS:
			triggers.append("  %s: %s" % [t, GolfRuleCode.TRIGGERS[t]])
		text += """

write_law: a rule of flight, for every ball alike: a trigger, an optional `when` condition and `set`, which maps outputs to expressions.
Triggers:
%s
Readable: %s. surface is one of %s.
Settable on launch, tick and bounce: %s. Settable on rest: %s (along and right move the ball; penalty adds strokes, from -1 to 2).
Functions: the maths listed under write_code. Operators: + - * / %% < > == != and or not, and `a if condition else b`.
Example:
  {"op": "write_law", "name": "Trampoline sand", "tells_players": "Sand throws the ball back up.", "trigger": "bounce", "when": "surface == 'sand'", "set": {"v_up": "12"}}
tells_players must match the code exactly. bounce fires on every bounce (use bounces == 1 for the first), a distance condition holds on any surface unless you also test surface, and a rest law that puts the ball within cup_radius of the cup holes it. A law that fails while it runs is struck out.

write_code: a program that runs while the hole is played. It looks like GDScript: top-level var, func, if/elif/else, for, while, break, continue, return, lists, Vector2(along, right) with .x and .y, # comments. No classes, no dictionaries, no methods with a dot, no %% formatting: join text with str(a) + "b". Each call may take %d steps, a list %d items. Top-level variables are its memory during the hole. Functions of yours that are called:
%s
Functions you can call:
%s
Also: %s.
"Near" means within 3 m plus 2.5 times its size; a thing with look none is near everything. Whoever is knocked down or swallowed is then left alone for %d s, so go for the other one, for a ball, or wait. Golfers can hit it with a club or a ball: let that matter.
If a thing listens to what golfers say, test for several everyday words, in lower case (text is what they said). Never make them say a name, a password or a set phrase: they would have to repeat it all day.
Looks: dragon, ufo, ghost, robot, duck are ready made; with parts you build your own from box, ball, cylinder and cone (forward is where it faces). size is about half its length in metres: 1 is a large dog, 3 a proper dragon. along and right are where it starts.
Example, a program that works:
%s
If code is refused you get the reason and may send that one change again, mended. What you got through already stays.""" % ["\n".join(triggers), GolfRuleCode.INPUT_HELP, ", ".join(GolfCourse.SURFACES),
			", ".join(GolfRuleCode.FLIGHT_OUTPUTS), ", ".join(GolfRuleCode.REST_OUTPUTS),
			WaiSandboxCode.MAX_STEPS, WaiSandboxCode.MAX_LIST, GolfCreature.HOOK_HELP, "\n".join(GolfCreature.OFFERS.values().map(func(o: Array) -> String: return "  " + o[2])),
			", ".join(WaiSandboxCode.BUILTINS.keys()), int(GolfBody.SAFE_S), EXAMPLE.strip_edges()]
	return text
