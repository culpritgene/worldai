class_name GolfRules
extends WaiRuleset
## Competitive golf on one course with many holes, where a third actor is the
## world. Real time: golfers walk to their balls and take turns, the one furthest
## from the cup first. Fewest strokes over all holes wins.
##
## Phases: "break" (the World may change something, everyone walks to the next
## tee) and "play" (a hole). The World acts only in a break, so nothing changes
## while a hole is played, and what it changes besides the land lasts one hole.
##
## The World's operations are land, weather, physics, rules as data and "laws",
## which are rules written as code (GolfRuleCode). Which of these it may use
## follows its role's power. A bad operation is refused on its own with a
## reason; the rest still happen. Refusals are public, because the World may
## already have promised what was refused.

const GOLFER := "golfer"
const WORLD := "world"
const MAX_FEATURES := 260
const CLEARANCE := 6.0       # no pond this close to a tee or cup
const CUP_SHIFT := 15.0
const BALL_REACH := 2.5      # a golfer must stand this close to the ball to hit it
const GIMME := 3.0           # a putt this short may be conceded
const HEARING_M := 25.0      # gestures are noticed this near
const GESTURES: PackedStringArray = ["wave", "cheer", "laugh", "shrug", "bow", "high_five", "dance"]

const LAND := {
	"low": [-45.0, -30.0], "high": [425.0, 315.0], "relief": 9.0,
	"holes": [
		{"par": 3, "tee": [25.0, 35.0], "green": [140.0, 42.0], "bend": 0.0, "green_radius": 11.0},
		{"par": 4, "tee": [165.0, 55.0], "green": [345.0, 45.0], "bend": 16.0, "green_radius": 11.0},
		{"par": 3, "tee": [370.0, 70.0], "green": [360.0, 185.0], "bend": 0.0, "green_radius": 10.0},
		{"par": 4, "tee": [340.0, 212.0], "green": [175.0, 200.0], "bend": -14.0, "green_radius": 11.0},
		{"par": 3, "tee": [152.0, 222.0], "green": [55.0, 270.0], "bend": 0.0, "green_radius": 10.0},
		{"par": 4, "tee": [30.0, 248.0], "green": [45.0, 100.0], "bend": -12.0, "green_radius": 10.0},
		{"par": 3, "tee": [72.0, 105.0], "green": [180.0, 108.0], "bend": 0.0, "green_radius": 10.0},
		{"par": 3, "tee": [205.0, 100.0], "green": [312.0, 112.0], "bend": 0.0, "green_radius": 9.0},
		{"par": 4, "tee": [300.0, 145.0], "green": [105.0, 152.0], "bend": 10.0, "green_radius": 11.0},
	],
	"features": [
		["sand", 126.0, 55.0, 5.0], ["water", 85.0, 20.0, 10.0],
		["sand", 262.0, 62.0, 6.5], ["sand", 331.0, 58.0, 5.0],
		["water", 385.0, 130.0, 12.0], ["sand", 347.0, 176.0, 4.5],
		["water", 250.0, 232.0, 13.0], ["sand", 190.0, 214.0, 5.0],
		["sand", 68.0, 255.0, 4.5], ["water", 100.0, 268.0, 9.0],
		["water", 26.0, 170.0, 10.0], ["sand", 57.0, 112.0, 4.5],
		["sand", 166.0, 96.0, 4.5], ["water", 262.0, 92.0, 8.0], ["sand", 120.0, 164.0, 5.0],
	],
}

## Rules the World may set as data: [lowest, highest, default].
const TUNABLES := {
	"cup_radius": [0.2, 2.0, 0.4],
	"water_penalty": [0, 3, 1],
	"out_penalty": [0, 3, 1],
}
const PHYSICS_RANGE := {"gravity": [0.25, 2.0], "bounce": [0.2, 2.5], "grip": [0.2, 3.0], "club_power": [0.5, 1.6]}

var config: Dictionary
## Where bodies are. Set by the match; replay does not need it.
var bodies: WaiWorldQuery
## Is this golfer already on its way to a stroke it chose? Set by the match.
var has_plan := func(_golfer: String) -> bool: return false
## May this golfer go on doing things nobody prompted? Set by the match.
var may_act_alone := func(_golfer: String) -> bool: return true
var world_power := WaiRole.Power.CODE
var golfers: PackedStringArray = []
## Golfers whose swings get simulated hand error.
var ai_golfers: PackedStringArray = []
var world_id := ""
var personas: Dictionary = {}
var _course: GolfCourse
var _course_key := ""
var _charts: Dictionary = {}


func game_id() -> String:
	return "golf"


func is_realtime() -> bool:
	return true


## The World opens the match; golfers wait for something to happen.
func first_wake_s(actor_id: String) -> float:
	return 0.0 if actor_id == world_id else INF


func default_wake_s() -> float:
	return INF


func may_go_on(actor_id: String) -> bool:
	return may_act_alone.call(actor_id)


func setup(_state: WaiWorldState, _actor_ids: PackedStringArray, rng: RandomNumberGenerator) -> Array[WaiEvent]:
	return [WaiEvent.make("golf.match_set_up", {
		"golfers": Array(golfers), "world": world_id, "holes": mini(int(config["holes"]), LAND["holes"].size()), "layout": _lay_out(rng), "wind": _breeze(rng),
	})]


static func normal_rules() -> Dictionary:
	var rules := {}
	for k: String in TUNABLES:
		rules[k] = TUNABLES[k][2]
	return rules


func apply(state: WaiWorldState, event: WaiEvent) -> void:
	var s := state.data
	var p := event.payload
	match event.type:
		"golf.match_set_up":
			var totals := {}
			var balls := {}
			for g: String in p["golfers"]:
				totals[g] = 0
				balls[g] = {"at": [0.0, 0.0], "strokes": 0, "done": true, "holed": false, "moving": false}
			s.merge({
				"golfers": p["golfers"], "world": p["world"], "holes": p["holes"], "layout": (p["layout"] as Dictionary).duplicate(true),
				"totals": totals, "balls": balls, "card": [], "hole": -1, "phase": "break", "next_id": 1, "over": false,
				"laws": [], "rules": normal_rules(), "physics": GolfPhysics.NORMAL.duplicate(), "wind": p["wind"], "quiet_holes": 0,
			}, true)
		"golf.changed":
			_apply_change(s, p["change"])
		"golf.world_acted":
			s["quiet_holes"] = 0 if int(p["changes"]) > 0 else int(s["quiet_holes"]) + 1
		"golf.hole_started":
			s["hole"] = p["hole"]
			s["phase"] = "play"
			for g: String in p["balls"]:
				s["balls"][g] = {"at": p["balls"][g], "strokes": 0, "done": false, "holed": false, "moving": false}
		"golf.shot":
			var b: Dictionary = s["balls"][event.actor]
			b["at"] = p["ends_at"]
			b["strokes"] = p["strokes"]
			b["done"] = p["done"]
			b["holed"] = p["outcome"] == "holed"
			b["moving"] = true
		"golf.ball_at_rest":
			s["balls"][event.actor]["moving"] = false
		"golf.conceded":
			var b: Dictionary = s["balls"][p["to"]]
			b["strokes"] = p["strokes"]
			b["done"] = true
			b["holed"] = true
		"golf.law_broke":
			s["laws"] = s["laws"].filter(func(l: Dictionary) -> bool: return l["name"] != p["name"])
		"golf.hole_ended":
			s["card"].append(p["strokes"])
			for g: String in p["strokes"]:
				s["totals"][g] = int(s["totals"][g]) + int(p["strokes"][g])
			s["over"] = int(s["hole"]) + 1 >= int(s["holes"])
			s["phase"] = "break"
			s["laws"] = []
			s["rules"] = normal_rules()
			s["physics"] = GolfPhysics.NORMAL.duplicate()
			s["wind"] = p["next_wind"]


func is_over(state: WaiWorldState) -> bool:
	return state.data.get("over", false)


## The hole being played, or in a break the one that comes next.
func current_hole(state: WaiWorldState) -> int:
	var s := state.data
	return int(s["hole"]) + (1 if s["phase"] == "break" and not s["over"] else 0)


func course(state: WaiWorldState) -> GolfCourse:
	var key := JSON.stringify(state.data["layout"]["features"]) + JSON.stringify(state.data["layout"]["holes"].map(func(h: Dictionary) -> Array: return h["cup"]))
	if key != _course_key:
		_course_key = key
		_course = GolfCourse.build(state.data["layout"])
	_course.set_hole(maxi(0, current_hole(state)))
	return _course


func chart(state: WaiWorldState) -> Dictionary:
	var key := JSON.stringify(state.data["physics"])
	if not _charts.has(key):
		_charts[key] = GolfPhysics.club_chart(state.data["physics"])
	return _charts[key]


static func ball_at(state: WaiWorldState, golfer: String) -> Vector2:
	var at: Array = state.data["balls"][golfer]["at"]
	return Vector2(at[0], at[1])


## Whose turn it is, or "" while a ball moves or nobody has to play. From the
## tee the last hole's winner starts; after that whoever is furthest away.
func turn(state: WaiWorldState) -> String:
	var s := state.data
	if s["phase"] != "play":
		return ""
	var best := ""
	var best_rank := -INF
	var cup := course(state).cup
	var last: Dictionary = s["card"][-1] if not s["card"].is_empty() else {}
	for g: String in s["golfers"]:
		var b: Dictionary = s["balls"][g]
		if b["moving"]:
			return ""
		if b["done"]:
			continue
		var rank := ball_at(state, g).distance_to(cup)
		if int(b["strokes"]) == 0:
			rank = 10000.0 - float(last.get(g, 0))
		if rank > best_rank:
			best_rank = rank
			best = g
	return best


## Does this golfer have a ball to play on this hole?
func owes_shot(state: WaiWorldState, golfer: String) -> bool:
	return state.data["phase"] == "play" and not state.data["balls"][golfer]["done"]


func available_actions(actor_id: String, state: WaiWorldState) -> Array[Dictionary]:
	if actor_id == world_id:
		var watch := {"name": "watch", "description": "Change nothing. The next hole is played as it is.", "args": _object({})}
		var out: Array[Dictionary] = [watch]
		if may_change(state):
			out.append({
				"name": "shape_world",
				"description": "Change something for the next hole. At most %d change(s), applied in order." % int(config["changes_per_break"]),
				"args": _object({"changes": {"type": "array", "items": {"anyOf": _change_schemas()}}}),
			})
		return out
	var acts: Array[Dictionary] = [
		{"name": "talk", "description": "Only speak: put the words in `say`.", "args": _object({})},
		{"name": "gesture", "description": "Turn to the other golfer and make a gesture they can see. high_five needs you to stand together.",
			"args": _object({"gesture": {"type": "string", "enum": Array(GESTURES)}})},
		{"name": "keep_quiet", "description": "Carry on without a word. Often the best answer.", "args": _object({})},
	]
	var to := can_concede_to(state, actor_id)
	if to != "":
		acts.append({"name": "concede", "description": "Give %s the short putt that is left: it counts as holed with one more stroke. A sporting gesture." % to, "args": _object({})})
	return acts


## The World acts between holes, never before the first one.
func may_change(state: WaiWorldState) -> bool:
	return state.data["phase"] == "break" and int(state.data["hole"]) >= 0 and not state.data["over"]


## The other golfer, if their next putt is short enough to give away.
func can_concede_to(state: WaiWorldState, golfer: String) -> String:
	if state.data["phase"] != "play":
		return ""
	for g: String in state.data["golfers"]:
		var b: Dictionary = state.data["balls"][g]
		if g != golfer and not b["done"] and not b["moving"] and int(b["strokes"]) > 0 and ball_at(state, g).distance_to(course(state).cup) <= GIMME:
			return g
	return ""


## What makes an AI golfer or the World think again. After a refused intent
## GolfDirector asks again, a few times at most, so bad answers cannot loop.
func wakes(actor_id: String, event: WaiEvent) -> bool:
	if actor_id == world_id:
		return event.type == "golf.hole_ended" and int(event.payload["next_hole"]) >= 0
	if not actor_id in ai_golfers:
		return false
	if event.actor == actor_id:
		match event.type:
			"golf.ball_at_rest":
				return true
			"behavior.finished", "behavior.failed":  # what it did by itself is done: what next?
				var stroke: bool = event.payload["behavior"] == "play_shot" or event.payload.get("result", {}).get("hit") == "your ball"
				return may_act_alone.call(actor_id) and (event.type == "behavior.failed" or not stroke)
		return false
	match event.type:
		"golf.hole_started":
			return true
		"golf.hole_ended":
			return int(event.payload["next_hole"]) >= 0
		"actor.said":
			return not event.actor in ai_golfers and event.actor != world_id
		"golf.gestured", "golf.swung", "body.jumped":
			return not event.actor in ai_golfers and bodies != null and bodies.distance(actor_id, event.actor) <= HEARING_M
		"golf.ball_at_rest":  # only what is worth a word, or a conceded putt
			return not event.actor in ai_golfers and (event.payload["outcome"] != "rest" or float(event.payload["to_cup"]) < 1.2)
	return false


static func _object(props: Dictionary) -> Dictionary:
	return {"type": "object", "additionalProperties": false, "required": props.keys(), "properties": props}


func _change_schemas() -> Array:
	var place := {"along": {"type": "number"}, "right": {"type": "number"}}
	var out: Array = [
		_op("raise", "A smooth hill (positive height) or hollow (negative), in metres.", place.merged({
			"radius": _num(4, 40), "height": _num(-10, 14)})),
		_op("paint", "Lay a round patch of ground. Water costs a penalty, sand kills distance, ice barely slows a ball, rubber bounces it.", place.merged({
			"surface": {"type": "string", "enum": ["rough", "fairway", "green", "sand", "water", "ice", "rubber"]}, "radius": _num(2, 25)})),
		_op("place", "Put an object down. size: tree height 3-25, rock radius 1-6, bumper radius 1-4 (throws the ball back), wall length 3-30 (3 m high, crosses the line of play; angle_deg turns it).", place.merged({
			"object": {"type": "string", "enum": Array(GolfCourse.OBJECTS)}, "size": _num(1, 30), "angle_deg": _num(-90, 90)}), ["angle_deg"]),
		_op("remove", "Take away something you or the course put there, by id.", {"id": {"type": "integer"}}),
		_op("move_cup", "Move the cup, up to %d m." % int(CUP_SHIFT), place),
		_op("wind", "Wind for the next hole, in m/s. toward_deg: 0 blows from tee to cup, 90 blows to the right, 180 blows back at the tee.", {
			"speed": _num(0, 18), "toward_deg": _num(-180, 180)}),
	]
	if world_power >= WaiRole.Power.RULES:
		out.append(_op("physics", "Multiply a law of nature for the next hole. 1 is normal.", {
			"what": {"type": "string", "enum": PHYSICS_RANGE.keys()}, "value": _num(0.2, 3)}))
		out.append(_op("rule", "Set a rule for the next hole. cup_radius in metres (normal 0.4; 0.8 is generous, 1.5 is huge); penalties in strokes (normal 1).", {
			"rule": {"type": "string", "enum": TUNABLES.keys()}, "value": _num(0, 3)}))
	if world_power >= WaiRole.Power.CODE:
		out.append(_op("write_law", "Write a new law as code. It applies to every golfer, for the next hole only.", {
			"name": {"type": "string", "description": "Short title the golfers will see."},
			"tells_players": {"type": "string", "description": "What it does, in plain words, for the golfers. Be truthful."},
			"trigger": {"type": "string", "enum": GolfRuleCode.TRIGGERS.keys()},
			"when": {"type": "string", "description": "Condition expression; empty means always."},
			"set": {"type": "object", "additionalProperties": {"type": "string"}, "description": "Output name to expression."}}, ["when"]))
	return out


static func _op(name: String, description: String, props: Dictionary, optional: Array = []) -> Dictionary:
	var all := {"op": {"const": name}}
	all.merge(props)
	return {"type": "object", "description": description, "additionalProperties": false,
		"required": all.keys().filter(func(k: String) -> bool: return not k in optional), "properties": all}


static func _num(lo: float, hi: float) -> Dictionary:
	return {"type": "number", "minimum": lo, "maximum": hi}


func validate(actor_id: String, intent: WaiIntent, state: WaiWorldState) -> String:
	var a := intent.args
	var s := state.data
	match intent.action:
		"swing":
			if turn(state) != actor_id:
				return "not your turn"
			if not GolfPhysics.CLUBS.has(a.get("club")):
				return "no such club"
			if not (_is_num(a.get("aim_deg")) and _is_num(a.get("power"))):
				return "aim_deg and power must be numbers"
			if float(a["power"]) <= 0.0 or float(a["power"]) > 1.0:
				return "power must be between 0 and 1"
			if bodies and GolfCourse.to_map(bodies.position_of(actor_id)).distance_to(ball_at(state, actor_id)) > BALL_REACH:
				return "you must stand at your ball"
		"concede":
			if can_concede_to(state, actor_id) == "":
				return "there is no short putt to concede"
		"gesture":
			if not a.get("gesture") in GESTURES:
				return "no such gesture"
			if a["gesture"] == "high_five" and bodies and _nearest_other(actor_id, s) > 3.5:
				return "nobody is near enough for a high five"
		"talk":
			if intent.speech == "":
				return "say something, or keep_quiet"
		"shape_world":
			if not may_change(state):
				return "the World changes things between holes only"
			if typeof(a.get("changes")) != TYPE_ARRAY:
				return "changes must be a list"
		"watch":
			if s["phase"] != "break":
				return "a hole is being played"
	return ""


func _nearest_other(golfer: String, s: Dictionary) -> float:
	var best := INF
	for g: String in s["golfers"]:
		if g != golfer:
			best = minf(best, bodies.distance(golfer, g))
	return best


## Swinging needs the body, so a mind cannot do it behind its behaviour's back.
func holds_body(action: String) -> bool:
	return action == "swing"


func resolve(intents: Dictionary, state: WaiWorldState, rng: RandomNumberGenerator) -> Array[WaiEvent]:
	var id: String = intents.keys()[0]
	var intent: WaiIntent = intents[id]
	match intent.action:
		"swing":
			return _resolve_swing(id, intent.args, state, rng)
		"concede":
			var to := can_concede_to(state, id)
			return [WaiEvent.make("golf.conceded", {"to": to, "strokes": int(state.data["balls"][to]["strokes"]) + 1}, id)]
		"gesture":
			return [WaiEvent.make("golf.gestured", {"gesture": intent.args["gesture"]}, id)]
		"shape_world", "watch":
			return _resolve_world(intent, state)
	return []


## Changes are tried one after another on a copy, so a later change can build on
## an earlier one and each is judged against the world it would really meet.
func _resolve_world(intent: WaiIntent, state: WaiWorldState) -> Array[WaiEvent]:
	var events: Array[WaiEvent] = []
	var made := 0
	var next := current_hole(state)
	if intent.action == "shape_world":
		var draft := WaiWorldState.new()
		draft.restore(state.data)
		for raw: Variant in intent.args["changes"]:
			var why := ""
			var change := {}
			if made >= int(config["changes_per_break"]):
				why = "only %d change(s) between holes" % int(config["changes_per_break"])
			elif typeof(raw) != TYPE_DICTIONARY:
				why = "a change must be an object"
			else:
				change = (raw as Dictionary).duplicate(true)
				why = _judge(change, draft.data, course(draft))
			if why != "":
				events.append(WaiEvent.make("golf.change_refused", {"change": raw, "reason": why}, world_id))
				continue
			if change["op"] in ["raise", "paint", "place"]:
				change["id"] = int(draft.data["next_id"])
			elif change["op"] == "move_cup":
				change["hole"] = next
			_apply_change(draft.data, change)
			events.append(WaiEvent.make("golf.changed", {"change": change}, world_id))
			made += 1
	events.append(WaiEvent.make("golf.world_acted", {"changes": made}, world_id))
	var tee: Array = state.data["layout"]["holes"][next]["tee"]
	var balls := {}
	var i := 0
	for g: String in state.data["golfers"]:
		balls[g] = [tee[0], tee[1] - 0.8 + 1.6 * i]
		i += 1
	events.append(WaiEvent.make("golf.hole_started", {"hole": next, "par": state.data["layout"]["holes"][next]["par"], "balls": balls}))
	return events


## "" when the change may happen, else why not. Fills in and tidies its values.
func _judge(c: Dictionary, s: Dictionary, ground: GolfCourse) -> String:
	var op := str(c.get("op", ""))
	var props: Dictionary = {}
	var needed: Array = []
	for schema: Dictionary in _change_schemas():
		if schema["properties"]["op"]["const"] == op:
			props = schema["properties"]
			needed = schema["required"]
	if props.is_empty():
		return "you cannot do '%s'" % op
	for k: String in needed:
		if not c.has(k):
			return "%s needs %s" % [op, k]
	for k: String in c.keys():
		if not props.has(k):
			c.erase(k)
			continue
		var spec: Dictionary = props[k]
		if spec.get("type") in ["number", "integer"]:
			if not _is_num(c[k]):
				return "%s must be a number" % k
			c[k] = clampf(c[k], spec.get("minimum", -1000.0), spec.get("maximum", 1000.0))
		elif spec.has("enum") and not c[k] in spec["enum"]:
			return "%s cannot be %s" % [k, c[k]]
		elif spec.get("type") == "string":
			c[k] = str(c[k])
	var layout: Dictionary = s["layout"]
	var cup := ground.cup
	if c.has("along"):  # given in the next hole's own frame, kept in map coordinates
		var length := ground.tee.distance_to(ground.cup)
		var at_map := ground.from_hole(Vector2(clampf(c["along"], -15.0, length + 25.0), clampf(c["right"], -45.0, 45.0)))
		c["along"] = snappedf(clampf(at_map.x, ground.low.x, ground.high.x), 0.1)
		c["right"] = snappedf(clampf(at_map.y, ground.low.y, ground.high.y), 0.1)
	if c.has("toward_deg"):
		c["toward_deg"] = snappedf(c["toward_deg"] + rad_to_deg(ground.axis), 0.1)
	if c.get("object") == "wall":
		c["angle_deg"] = snappedf(float(c.get("angle_deg", 0.0)) + rad_to_deg(ground.axis), 0.1)
	var at := Vector2(c.get("along", 0.0), c.get("right", 0.0))
	if op in ["raise", "paint", "place"] and layout["features"].size() >= MAX_FEATURES:
		return "the course is full; remove something first"
	match op:
		"paint":
			if c["surface"] == "water":
				var gap := _nearest_spot(at, layout) - float(c["radius"])
				if gap < CLEARANCE:
					return "water must stay %d m from every tee and cup; this is %.1f m short" % [int(CLEARANCE), CLEARANCE - gap]
		"place":
			var size_max: float = {"tree": 25.0, "rock": 6.0, "bumper": 4.0, "wall": 30.0}[c["object"]]
			c["size"] = clampf(c["size"], 3.0 if c["object"] in ["tree", "wall"] else 1.0, size_max)
			var reach: float = c["size"] if c["object"] in ["rock", "bumper"] else 1.0
			var gap := _nearest_spot(at, layout) - reach
			if c["object"] == "wall":
				gap = INF
				var half := Vector2.from_angle(deg_to_rad(c.get("angle_deg", 0.0)) + PI / 2.0) * float(c["size"]) * 0.5
				for p in _key_spots(layout):
					gap = minf(gap, p.distance_to(Geometry2D.get_closest_point_to_segment(p, at - half, at + half)))
			if gap < 2.5:
				return "too close to a tee or a cup"
		"remove":
			c["id"] = int(c["id"])
			if not layout["features"].any(func(f: Dictionary) -> bool: return int(f.get("id", -1)) == c["id"]):
				return "nothing has id %d" % c["id"]
		"move_cup":
			if at.distance_to(cup) > CUP_SHIFT:
				return "the cup can move %d m at most; this is %.0f m" % [int(CUP_SHIFT), at.distance_to(cup)]
			if not at.distance_to(ground.green_centre()) <= float(ground.hole["green_radius"]) + 6.0:
				return "the cup must stay on or beside its green"
			for i in 8:
				var edge := at + Vector2.from_angle(i * TAU / 8.0) * 2.0
				if ground.surface(edge.x, edge.y) == "water":
					return "the cup cannot be in water"
			if not ground.walkable(at):
				return "something is in the way there"
		"physics":
			var r: Array = PHYSICS_RANGE[c["what"]]
			c["value"] = clampf(c["value"], r[0], r[1])
		"rule":
			var r: Array = TUNABLES[c["rule"]]
			c["value"] = clampf(c["value"], r[0], r[1])
			if typeof(r[2]) == TYPE_INT:
				c["value"] = roundi(c["value"])
		"write_law":
			c["name"] = str(c["name"]).strip_edges().left(40)
			c["tells_players"] = str(c["tells_players"]).left(160)
			if c["name"] == "" or c["tells_players"] == "":
				return "a law needs a name and an explanation for the golfers"
			var known: bool = s["laws"].any(func(l: Dictionary) -> bool: return l["name"] == c["name"])
			if not known and s["laws"].size() >= int(config["max_laws"]):
				return "only %d law(s) per hole" % int(config["max_laws"])
			return GolfRuleCode.problem(c)
	return ""


## Tees and cups of every hole: what the World builds must not block any of them.
static func _key_spots(layout: Dictionary) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for h: Dictionary in layout["holes"]:
		out.append(Vector2(h["tee"][0], h["tee"][1]))
		out.append(Vector2(h["cup"][0], h["cup"][1]))
	return out


static func _nearest_spot(at: Vector2, layout: Dictionary) -> float:
	var best := INF
	for p in _key_spots(layout):
		best = minf(best, at.distance_to(p))
	return best


static func _is_num(v: Variant) -> bool:
	return typeof(v) in [TYPE_FLOAT, TYPE_INT] and is_finite(float(v))


static func _apply_change(s: Dictionary, c: Dictionary) -> void:
	var features: Array = s["layout"]["features"]
	match c["op"]:
		"raise", "paint", "place":
			features.append(c.duplicate(true))
			s["next_id"] = int(c["id"]) + 1
		"remove":
			s["layout"]["features"] = features.filter(func(f: Dictionary) -> bool: return int(f.get("id", -1)) != int(c["id"]))
		"move_cup":
			s["layout"]["holes"][int(c["hole"])]["cup"] = [c["along"], c["right"]]
		"wind":
			var w := Vector2.from_angle(deg_to_rad(c["toward_deg"])) * float(c["speed"])
			s["wind"] = [snappedf(w.x, 0.1), snappedf(w.y, 0.1)]
		"physics":
			s["physics"][c["what"]] = c["value"]
		"rule":
			s["rules"][c["rule"]] = c["value"]
		"write_law":
			s["laws"] = s["laws"].filter(func(l: Dictionary) -> bool: return l["name"] != c["name"])
			s["laws"].append(c.duplicate(true))


func _resolve_swing(g: String, a: Dictionary, state: WaiWorldState, rng: RandomNumberGenerator) -> Array[WaiEvent]:
	var s := state.data
	var ball: Dictionary = s["balls"][g]
	var ground := course(state)
	var shot := {"club": a["club"], "aim_deg": float(a["aim_deg"]) + float(a.get("slip_deg", 0.0)), "power": float(a["power"])}
	if g in ai_golfers:  # a person's hands add their own error; a model's need some
		shot["aim_deg"] += rng.randfn(0.0, float(config["aim_error_deg"]))
		shot["power"] = clampf(shot["power"] * (1.0 + rng.randfn(0.0, float(config["power_error"]))), 0.005, 1.0)
	var from := ball_at(state, g)
	var r := GolfPhysics.fly(ground, from, shot, env(state, g))
	var strokes: int = int(ball["strokes"]) + 1 + int(r["penalty"])
	var ends: Array = r["end"]
	if r["outcome"] in ["water", "out"]:
		strokes += int(s["rules"]["%s_penalty" % r["outcome"]])
		ends = ball["at"]  # play again from the same spot
	strokes = maxi(strokes, 1)
	var picked_up: bool = r["outcome"] != "holed" and strokes >= int(config["max_strokes"])
	if picked_up:
		strokes = int(config["max_strokes"])
	var end := Vector2(ends[0], ends[1])
	var events: Array[WaiEvent] = [WaiEvent.make("golf.shot", {
		"club": shot["club"], "aim_deg": snappedf(shot["aim_deg"], 0.1), "power": snappedf(shot["power"], 0.001),
		"from": ball["at"], "ends_at": ends, "outcome": r["outcome"], "surface": ground.surface(end.x, end.y),
		"distance": snappedf(from.distance_to(Vector2(r["end"][0], r["end"][1])), 0.1),
		"to_cup": 0.0 if r["outcome"] == "holed" else snappedf(end.distance_to(ground.cup), 0.1), "strokes": strokes, "law_penalty": r["penalty"],
		"laws_fired": r["laws_fired"], "came_back_m": _came_back(from, r["track"]), "done": r["outcome"] == "holed" or picked_up, "picked_up": picked_up,
		"seconds": r["seconds"], "hits": r["hits"], "track": r["track"],
	}, g)]
	for name: String in r["laws_broken"]:
		events.append(WaiEvent.make("golf.law_broke", {"name": name, "reason": "its code failed while a ball was moving"}, world_id))
	return events


## How far a ball rolled or bounced back towards where it was hit from. 0 when little.
static func _came_back(from: Vector2, track: Array) -> float:
	var furthest := 0.0
	for p: Array in track:
		furthest = maxf(furthest, from.distance_to(Vector2(p[0], p[2])))
	var back := furthest - from.distance_to(Vector2(track[-1][0], track[-1][2]))
	return snappedf(back, 0.1) if back > 2.0 else 0.0


## Called when a ball stops or a putt is given: is the hole over?
func after_rest(state: WaiWorldState, rng: RandomNumberGenerator) -> Array[WaiEvent]:
	var s := state.data
	if s["phase"] != "play":
		return []
	var strokes := {}
	for g: String in s["golfers"]:
		var b: Dictionary = s["balls"][g]
		if b["moving"] or not b["done"]:
			return []
		strokes[g] = int(b["strokes"])
	var next := int(s["hole"]) + 1
	return [WaiEvent.make("golf.hole_ended", {"hole": s["hole"], "strokes": strokes, "next_hole": next if next < int(s["holes"]) else -1, "next_wind": _breeze(rng)})]


## Everything besides the ground that a flight depends on.
func env(state: WaiWorldState, golfer: String) -> Dictionary:
	var s := state.data
	return {
		"wind": s["wind"], "physics": s["physics"], "laws": s["laws"], "cup_radius": float(s["rules"]["cup_radius"]),
		"facts": {"strokes": int(s["balls"][golfer]["strokes"]) + 1, "behind": behind(state, golfer)},
	}


static func total(state: WaiWorldState, golfer: String) -> int:
	var here: int = int(state.data["balls"][golfer]["strokes"]) if state.data["phase"] == "play" else 0
	return int(state.data["totals"][golfer]) + here


## Strokes this golfer trails the best other golfer by, counting the current hole.
func behind(state: WaiWorldState, golfer: String) -> int:
	var best := 1 << 30
	for g: String in state.data["golfers"]:
		if g != golfer:
			best = mini(best, total(state, g))
	return total(state, golfer) - best if best < 1 << 30 else 0


static func _breeze(rng: RandomNumberGenerator) -> Array:
	var wind := Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.5, 4.0)
	return [snappedf(wind.x, 0.1), snappedf(wind.y, 0.1)]


## The course as data: holes with bent fairways, ponds, bunkers and woods between them.
func _lay_out(rng: RandomNumberGenerator) -> Dictionary:
	var holes: Array = []
	for h: Dictionary in LAND["holes"]:
		var tee := Vector2(h["tee"][0], h["tee"][1])
		var green := Vector2(h["green"][0], h["green"][1])
		var side := (green - tee).orthogonal().normalized() * float(h["bend"])
		var line: Array = []
		for step: Array in [[0.22, 0.45], [0.5, 1.0], [0.8, 0.45], [1.0, 0.0]]:
			var p: Vector2 = tee.lerp(green, step[0]) + side * step[1]
			line.append([snappedf(p.x, 0.1), snappedf(p.y, 0.1)])
		holes.append({"par": h["par"], "tee": h["tee"], "cup": h["green"], "green": h["green"], "green_radius": h["green_radius"],
			"green_tilt": snappedf(rng.randf_range(-0.018, 0.018), 0.001), "fairway": line, "fairway_half_width": 10.0})
	var features: Array = []
	for f: Array in LAND["features"]:
		features.append({"op": "paint", "surface": f[0], "along": f[1], "right": f[2], "radius": f[3]})
	var trees := 0
	var low := Vector2(LAND["low"][0], LAND["low"][1])
	var high := Vector2(LAND["high"][0], LAND["high"][1])
	for attempt in 900:
		if trees >= 170:
			break
		var p := Vector2(rng.randf_range(low.x + 4, high.x - 4), rng.randf_range(low.y + 4, high.y - 4))
		if _room_for_tree(p, holes, features):
			features.append({"op": "place", "object": "tree", "along": snappedf(p.x, 0.1), "right": snappedf(p.y, 0.1), "size": snappedf(rng.randf_range(7.0, 14.0), 0.1)})
			trees += 1
	for i in features.size():
		features[i]["id"] = -1 - i  # the course's own features have negative ids
	return {"low": LAND["low"], "high": LAND["high"], "relief": LAND["relief"], "land_seed": rng.randi_range(1, 99999), "holes": holes, "features": features}


static func _room_for_tree(p: Vector2, holes: Array, features: Array) -> bool:
	for h: Dictionary in holes:
		var line := PackedVector2Array([Vector2(h["tee"][0], h["tee"][1])])
		for q: Array in h["fairway"]:
			line.append(Vector2(q[0], q[1]))
		if GolfCourse.line_distance(line, p) < 17.0:
			return false
	for f: Dictionary in features:
		if p.distance_to(Vector2(f["along"], f["right"])) < float(f.get("radius", 3.0)) + 4.0:
			return false
	return true


func result(state: WaiWorldState) -> Dictionary:
	var t: Dictionary = state.data["totals"]
	var best := 1 << 30
	for g: String in t:
		best = mini(best, int(t[g]))
	return {"totals": t.duplicate(), "card": state.data["card"].duplicate(true),
		"winners": t.keys().filter(func(g: String) -> bool: return int(t[g]) == best)}


func observe(actor_id: String, state: WaiWorldState, _seen: Array[WaiEvent]) -> Dictionary:
	return GolfObservation.world(self, state) if actor_id == world_id else GolfObservation.golfer(self, actor_id, state)
