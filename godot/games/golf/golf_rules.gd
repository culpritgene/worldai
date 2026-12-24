class_name GolfRules
extends WaiRuleset
## Competitive golf where a third actor is the world.
##
## A round has two steps. First the world acts (or just watches). Then every
## golfer still in the hole swings at the same time, against the same world, so
## no change can fall between one golfer's shot and the other's. Fewest strokes
## over all holes wins.
##
## The world changes the course through validated operations: land, weather,
## physics, rules as data and "laws", which are rules written as code
## (GolfRuleCode). Which of these it may use follows its role's power. A bad
## operation is refused on its own with a reason; the rest still happen. Refusals
## are public, because the World may already have promised what was refused.

const GOLFER := "golfer"
const WORLD := "world"
const MAX_FEATURES := 40
## No pond, wall or steep change this close to a resting ball or the cup.
const CLEARANCE := 6.0
const CUP_SHIFT := 18.0

const HOLES: Array[Dictionary] = [
	{"par": 3, "length": 150.0, "green_radius": 13.0, "bend": 0.0, "relief": 5.0,
		"features": [
			{"op": "paint", "surface": "sand", "along": 134.0, "right": 15.0, "radius": 5.5},
			{"op": "paint", "surface": "water", "along": 85.0, "right": -20.0, "radius": 13.0}]},
	{"par": 4, "length": 300.0, "green_radius": 14.0, "bend": 22.0, "relief": 8.0,
		"features": [
			{"op": "paint", "surface": "sand", "along": 200.0, "right": 4.0, "radius": 7.0},
			{"op": "paint", "surface": "sand", "along": 284.0, "right": -16.0, "radius": 6.0},
			{"op": "paint", "surface": "water", "along": 245.0, "right": 42.0, "radius": 14.0}]},
	{"par": 4, "length": 260.0, "green_radius": 12.0, "bend": -20.0, "relief": 10.0,
		"features": [
			{"op": "paint", "surface": "water", "along": 212.0, "right": 0.0, "radius": 13.0},
			{"op": "paint", "surface": "sand", "along": 276.0, "right": 8.0, "radius": 5.0}]},
]

## Rules the world may set as data: [lowest, highest, default].
const TUNABLES := {
	"cup_radius": [0.2, 2.0, 0.4],
	"water_penalty": [0, 3, 1],
	"out_penalty": [0, 3, 1],
}
const PHYSICS_RANGE := {"gravity": [0.25, 2.0], "bounce": [0.2, 2.5], "grip": [0.2, 3.0], "club_power": [0.5, 1.6]}

var config: Dictionary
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


func setup(state: WaiWorldState, _actor_ids: PackedStringArray, rng: RandomNumberGenerator) -> Array[WaiEvent]:
	var rules := {}
	for k: String in TUNABLES:
		rules[k] = TUNABLES[k][2]
	var totals := {}
	for g in golfers:
		totals[g] = 0
	var events: Array[WaiEvent] = [
		WaiEvent.make("golf.match_set_up", {
			"golfers": Array(golfers), "world": world_id, "holes": int(config["holes"]), "rules": rules, "totals": totals,
		})]
	events.append(_hole_event(0, rng))
	return events


func apply(state: WaiWorldState, event: WaiEvent) -> void:
	var s := state.data
	var p := event.payload
	match event.type:
		"golf.match_set_up":
			s.merge({
				"golfers": p["golfers"], "world": p["world"], "holes": p["holes"], "rules": (p["rules"] as Dictionary).duplicate(),
				"totals": (p["totals"] as Dictionary).duplicate(), "card": [], "laws": [], "hole": -1, "round": 0,
				"phase": "world", "physics": GolfPhysics.NORMAL.duplicate(), "wind": [0.0, 0.0], "next_id": 1, "over": false, "quiet_rounds": 0,
			}, true)
		"golf.hole_started":
			s["hole"] = p["hole"]
			s["round"] = 1
			s["phase"] = "world"
			s["layout"] = (p["layout"] as Dictionary).duplicate(true)
			s["wind"] = p["wind"]
			s["physics"] = GolfPhysics.NORMAL.duplicate()
			var balls := {}
			var i := 0
			for g: String in s["golfers"]:
				balls[g] = {"at": [0.0, -1.0 + 2.0 * i], "strokes": 0, "done": false, "holed": false}
				i += 1
			s["balls"] = balls
		"golf.world_acted":
			s["phase"] = "swing"
			s["quiet_rounds"] = 0 if int(p["changes"]) > 0 else int(s["quiet_rounds"]) + 1
		"golf.changed":
			_apply_change(s, p["change"])
		"golf.law_broke":
			s["laws"] = s["laws"].filter(func(l: Dictionary) -> bool: return l["name"] != p["name"])
		"golf.shot":
			var b: Dictionary = s["balls"][event.actor]
			b["at"] = p["ends_at"]
			b["strokes"] = p["strokes"]
			b["done"] = p["done"]
			b["holed"] = p["outcome"] == "holed"
		"golf.round_ended":
			s["round"] = int(p["round"]) + 1
			s["phase"] = "world"
		"golf.hole_ended":
			s["card"].append(p["strokes"])
			for g: String in p["strokes"]:
				s["totals"][g] = int(s["totals"][g]) + int(p["strokes"][g])
			s["over"] = int(s["hole"]) + 1 >= int(s["holes"])


func is_over(state: WaiWorldState) -> bool:
	return state.data.get("over", false)


func next_step(state: WaiWorldState) -> WaiStep:
	if state.data["phase"] == "world":
		return WaiStep.make([world_id])
	return WaiStep.make(playing(state))


func playing(state: WaiWorldState) -> PackedStringArray:
	var ids := PackedStringArray()
	for g: String in state.data["golfers"]:
		if not state.data["balls"][g]["done"]:
			ids.append(g)
	return ids


func course(state: WaiWorldState) -> GolfCourse:
	var key := str(state.data["hole"]) + JSON.stringify(state.data["layout"])
	if key != _course_key:
		_course_key = key
		_course = GolfCourse.build(state.data["layout"])
	return _course


func chart(state: WaiWorldState) -> Dictionary:
	var key := JSON.stringify(state.data["physics"])
	if not _charts.has(key):
		_charts[key] = GolfPhysics.club_chart(state.data["physics"])
	return _charts[key]


func available_actions(actor_id: String, state: WaiWorldState) -> Array[Dictionary]:
	if actor_id != world_id:
		return [{
			"name": "swing", "description": "Hit your ball.",
			"args": {
				"type": "object", "additionalProperties": false, "required": ["club", "aim_deg", "power"],
				"properties": {
					"club": {"type": "string", "enum": Array(GolfPhysics.CLUB_NAMES)},
					"aim_deg": {"type": "number", "minimum": -180, "maximum": 180, "description": "0 is straight at the cup, positive is to the right of it."},
					"power": {"type": "number", "minimum": 0.01, "maximum": 1, "description": "Distance is roughly proportional to power."},
				}}}]
	var watch := {"name": "watch", "description": "Change nothing this round.", "args": {"type": "object", "additionalProperties": false, "properties": {}}}
	var shape := {
		"name": "shape_world",
		"description": "Change the world before the next swings. Up to %d changes, applied in order." % int(config["changes_per_turn"]),
		"args": {
			"type": "object", "additionalProperties": false, "required": ["changes"],
			"properties": {"changes": {"type": "array", "items": {"anyOf": _change_schemas()}}},
		}}
	# A world that only ever watches is no fun: after its quiet rounds it must act.
	var may_rest: bool = int(state.data["round"]) > 1 and int(state.data["quiet_rounds"]) < int(config.get("quiet_rounds_allowed", 1))
	var offers: Array[Dictionary] = [shape]
	if may_rest:
		offers.append(watch)
	return offers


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
		_op("wind", "Wind speed in m/s. toward_deg: 0 blows from tee to cup, 90 blows to the right, 180 blows back at the tee.", {
			"speed": _num(0, 18), "toward_deg": _num(-180, 180)}),
	]
	if world_power >= WaiRole.Power.RULES:
		out.append(_op("physics", "Multiply a law of nature until the hole ends. 1 is normal.", {
			"what": {"type": "string", "enum": PHYSICS_RANGE.keys()}, "value": _num(0.2, 3)}))
		out.append(_op("rule", "Set a rule of the match. Stays until changed. cup_radius in metres; penalties in strokes.", {
			"rule": {"type": "string", "enum": TUNABLES.keys()}, "value": _num(0, 3)}))
	if world_power >= WaiRole.Power.CODE:
		out.append(_op("write_law", "Write a new law as code. It applies to every golfer and stays until repealed.", {
			"name": {"type": "string", "description": "Short title the golfers will see."},
			"tells_players": {"type": "string", "description": "What it does, in plain words, for the golfers. Be truthful."},
			"trigger": {"type": "string", "enum": GolfRuleCode.TRIGGERS.keys()},
			"when": {"type": "string", "description": "Condition expression; empty means always."},
			"set": {"type": "object", "additionalProperties": {"type": "string"}, "description": "Output name to expression."}}, ["when"]))
		out.append(_op("repeal_law", "End one of your laws.", {"name": {"type": "string"}}))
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
	if intent.action == "swing":
		if state.data["phase"] != "swing" or not actor_id in playing(state):
			return "not your turn"
		if not GolfPhysics.CLUBS.has(a.get("club")):
			return "no such club"
		if not (_is_num(a.get("aim_deg")) and _is_num(a.get("power"))):
			return "aim_deg and power must be numbers"
		if float(a["power"]) <= 0.0 or float(a["power"]) > 1.0:
			return "power must be between 0 and 1"
	elif actor_id != world_id or state.data["phase"] != "world":
		return "not your turn"
	elif intent.action == "shape_world" and typeof(a.get("changes")) != TYPE_ARRAY:
		return "changes must be a list"
	return ""


func fallback(actor_id: String, state: WaiWorldState) -> WaiIntent:
	return WaiIntent.make("watch") if actor_id == world_id else GolfScriptPolicy.choose_swing(self, actor_id, state)


func resolve(intents: Dictionary, state: WaiWorldState, rng: RandomNumberGenerator) -> Array[WaiEvent]:
	if state.data["phase"] == "world":
		return _resolve_world(intents[world_id], state)
	return _resolve_swings(intents, state, rng)


## Changes are tried one after another on a copy, so a later change can build on
## an earlier one and each is judged against the world it would really meet.
func _resolve_world(intent: WaiIntent, state: WaiWorldState) -> Array[WaiEvent]:
	var events: Array[WaiEvent] = []
	var draft := state.snapshot()
	var made := 0
	if intent.action == "shape_world":
		for raw: Variant in intent.args["changes"]:
			var why := ""
			var change := {}
			if made >= int(config["changes_per_turn"]):
				why = "only %d changes a turn" % int(config["changes_per_turn"])
			elif typeof(raw) != TYPE_DICTIONARY:
				why = "a change must be an object"
			else:
				change = (raw as Dictionary).duplicate(true)
				why = _judge(change, draft)
			if why != "":
				events.append(WaiEvent.make("golf.change_refused", {"change": raw, "reason": why}, world_id))
				continue
			if change["op"] in ["raise", "paint", "place"]:
				change["id"] = int(draft["next_id"])
			_apply_change(draft, change)
			events.append(WaiEvent.make("golf.changed", {"change": change}, world_id))
			made += 1
	events.append(WaiEvent.make("golf.world_acted", {"round": state.data["round"], "changes": made}, world_id))
	return events


## "" when the change may happen, else why not. Fills in and tidies its values.
func _judge(c: Dictionary, s: Dictionary) -> String:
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
	var cup := Vector2(layout["cup"][0], layout["cup"][1])
	if c.has("along"):
		c["along"] = snappedf(clampf(c["along"], -GolfCourse.BACK, float(layout["length"]) + GolfCourse.BEYOND), 0.1)
		c["right"] = snappedf(clampf(c["right"], -GolfCourse.HALF_WIDTH, GolfCourse.HALF_WIDTH), 0.1)
	var at := Vector2(c.get("along", 0.0), c.get("right", 0.0))
	if op in ["raise", "paint", "place"] and layout["features"].size() >= MAX_FEATURES:
		return "the course is full; remove something first"
	match op:
		"paint":
			if c["surface"] == "water":
				var gap := _nearest(at, s, cup) - float(c["radius"])
				if gap < CLEARANCE:
					return "water must stay %d m from the cup and every resting ball; this is %.1f m short" % [int(CLEARANCE), CLEARANCE - gap]
		"place":
			var size_max: float = {"tree": 25.0, "rock": 6.0, "bumper": 4.0, "wall": 30.0}[c["object"]]
			c["size"] = clampf(c["size"], 3.0 if c["object"] in ["tree", "wall"] else 1.0, size_max)
			var reach: float = c["size"] if c["object"] in ["rock", "bumper"] else 1.0
			var gap := _nearest(at, s, cup) - reach
			if c["object"] == "wall":
				gap = INF
				var half := Vector2.from_angle(deg_to_rad(c.get("angle_deg", 0.0)) + PI / 2.0) * float(c["size"]) * 0.5
				for p in _protected(s, cup):
					gap = minf(gap, p.distance_to(Geometry2D.get_closest_point_to_segment(p, at - half, at + half)))
			if gap < 2.5:
				return "too close to the cup or a resting ball"
		"remove":
			c["id"] = int(c["id"])
			if not layout["features"].any(func(f: Dictionary) -> bool: return int(f.get("id", -1)) == c["id"]):
				return "nothing has id %d" % c["id"]
		"move_cup":
			if at.distance_to(cup) > CUP_SHIFT:
				return "the cup can move %d m at most; this is %.0f m" % [int(CUP_SHIFT), at.distance_to(cup)]
			var trial := GolfCourse.build(layout)
			if not trial.inside(at.x, at.y) or absf(at.y) > GolfCourse.HALF_WIDTH - 5.0:
				return "that is off the course"
			for i in 8:
				var edge := at + Vector2.from_angle(i * TAU / 8.0) * 2.0
				if trial.surface(edge.x, edge.y) == "water":
					return "the cup cannot be in water"
			for o in trial.objects:
				if at.distance_to(Vector2(o["along"], o["right"])) < float(o["size"]) * (1.0 if o["object"] != "tree" else 0.1) + 2.0:
					return "a %s is in the way" % o["object"]
			for b: Dictionary in s["balls"].values():
				if not b["done"] and at.distance_to(Vector2(b["at"][0], b["at"][1])) < 3.0:
					return "too close to a resting ball"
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
				return "only %d laws at once; repeal one first" % int(config["max_laws"])
			return GolfRuleCode.problem(c)
		"repeal_law":
			if not s["laws"].any(func(l: Dictionary) -> bool: return l["name"] == c["name"]):
				return "there is no law called %s" % c["name"]
	return ""


static func _is_num(v: Variant) -> bool:
	return typeof(v) in [TYPE_FLOAT, TYPE_INT] and is_finite(float(v))


static func _protected(s: Dictionary, cup: Vector2) -> Array[Vector2]:
	var out: Array[Vector2] = [cup]
	for b: Dictionary in s["balls"].values():
		if not b["done"]:
			out.append(Vector2(b["at"][0], b["at"][1]))
	return out


static func _nearest(at: Vector2, s: Dictionary, cup: Vector2) -> float:
	var best := INF
	for p in _protected(s, cup):
		best = minf(best, at.distance_to(p))
	return best


static func _apply_change(s: Dictionary, c: Dictionary) -> void:
	var features: Array = s["layout"]["features"]
	match c["op"]:
		"raise", "paint", "place":
			features.append(c.duplicate(true))
			s["next_id"] = int(c["id"]) + 1
		"remove":
			s["layout"]["features"] = features.filter(func(f: Dictionary) -> bool: return int(f.get("id", -1)) != int(c["id"]))
		"move_cup":
			s["layout"]["cup"] = [c["along"], c["right"]]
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
		"repeal_law":
			s["laws"] = s["laws"].filter(func(l: Dictionary) -> bool: return l["name"] != c["name"])


func _resolve_swings(intents: Dictionary, state: WaiWorldState, rng: RandomNumberGenerator) -> Array[WaiEvent]:
	var events: Array[WaiEvent] = []
	var s := state.data
	var ground := course(state)
	var broken := {}
	var strokes_now := {}
	var all_done := true
	for g: String in s["golfers"]:
		var ball: Dictionary = s["balls"][g]
		strokes_now[g] = int(ball["strokes"])
		if ball["done"]:
			continue
		if not intents.has(g):
			all_done = false
			continue
		var a: Dictionary = (intents[g] as WaiIntent).args
		var shot := {"club": a["club"], "aim_deg": float(a["aim_deg"]) + float(a.get("slip_deg", 0.0)), "power": float(a["power"])}
		if g in ai_golfers:  # a person's hands add their own error; a model's need some
			shot["aim_deg"] += rng.randfn(0.0, float(config["aim_error_deg"]))
			shot["power"] = clampf(shot["power"] * (1.0 + rng.randfn(0.0, float(config["power_error"]))), 0.005, 1.0)
		var from := Vector2(ball["at"][0], ball["at"][1])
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
		var done: bool = r["outcome"] == "holed" or picked_up
		all_done = all_done and done
		strokes_now[g] = strokes
		var end := Vector2(ends[0], ends[1])
		events.append(WaiEvent.make("golf.shot", {
			"club": shot["club"], "aim_deg": snappedf(shot["aim_deg"], 0.1), "power": snappedf(shot["power"], 0.001),
			"from": ball["at"], "ends_at": ends, "ball_went_to": r["end"], "outcome": r["outcome"], "surface": ground.surface(end.x, end.y),
			"distance": snappedf(from.distance_to(Vector2(r["end"][0], r["end"][1])), 0.1),
			"to_cup": snappedf(end.distance_to(ground.cup), 0.1), "strokes": strokes, "law_penalty": r["penalty"],
			"laws_fired": r["laws_fired"], "done": done, "picked_up": picked_up, "track": r["track"],
		}, g))
		for name: String in r["laws_broken"]:
			broken[name] = true
	for name: String in broken:
		events.append(WaiEvent.make("golf.law_broke", {"name": name, "reason": "its code failed while a ball was moving"}, world_id))
	events.append(WaiEvent.make("golf.round_ended", {"round": s["round"]}))
	if all_done:
		events.append(WaiEvent.make("golf.hole_ended", {"hole": s["hole"], "strokes": strokes_now}))
		if int(s["hole"]) + 1 < int(s["holes"]):
			events.append(_hole_event(int(s["hole"]) + 1, rng))
	return events



## Everything besides the ground that a flight depends on.
func env(state: WaiWorldState, golfer: String) -> Dictionary:
	var s := state.data
	return {
		"wind": s["wind"], "physics": s["physics"], "laws": s["laws"], "cup_radius": float(s["rules"]["cup_radius"]),
		"facts": {"round": s["round"], "strokes": int(s["balls"][golfer]["strokes"]) + 1, "behind": behind(state, golfer)},
	}


## Strokes this golfer trails the best other golfer by, counting the current hole.
func behind(state: WaiWorldState, golfer: String) -> int:
	var s := state.data
	var mine: int = int(s["totals"][golfer]) + int(s["balls"][golfer]["strokes"])
	var best := 1 << 30
	for g: String in s["golfers"]:
		if g != golfer:
			best = mini(best, int(s["totals"][g]) + int(s["balls"][g]["strokes"]))
	return mine - best if best < 1 << 30 else 0


func _hole_event(index: int, rng: RandomNumberGenerator) -> WaiEvent:
	var plan: Dictionary = HOLES[index % HOLES.size()]
	var length: float = plan["length"]
	var bend: float = plan["bend"]
	var features: Array = plan["features"].duplicate(true)
	for i in 14:  # trees off the fairway
		var along := rng.randf_range(15.0, length + 20.0)
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		features.append({"op": "place", "object": "tree", "along": snappedf(along, 0.1),
			"right": snappedf(bend * sin(PI * clampf(along / length, 0, 1)) + side * rng.randf_range(24.0, 38.0), 0.1),
			"size": snappedf(rng.randf_range(8.0, 15.0), 0.1)})
	for i in features.size():
		features[i]["id"] = -1 - i  # the course's own features have negative ids
	var wind := Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.5, 4.0)
	return WaiEvent.make("golf.hole_started", {
		"hole": index, "wind": [snappedf(wind.x, 0.1), snappedf(wind.y, 0.1)],
		"layout": {
			"par": plan["par"], "length": length, "cup": [length, 0.0], "green": [length, 0.0], "green_radius": plan["green_radius"],
			"green_tilt": snappedf(rng.randf_range(-0.018, 0.018), 0.001), "relief": plan["relief"], "land_seed": rng.randi_range(1, 99999),
			"fairway": [[minf(35.0, length * 0.3), bend * 0.4], [length * 0.5, bend], [length * 0.8, bend * 0.45], [length, 0.0]],
			"fairway_half_width": 13.0, "features": features,
		}})


func result(state: WaiWorldState) -> Dictionary:
	var t: Dictionary = state.data["totals"]
	var best := 1 << 30
	for g: String in t:
		best = mini(best, int(t[g]))
	return {"totals": t.duplicate(), "card": state.data["card"].duplicate(true),
		"winners": t.keys().filter(func(g: String) -> bool: return int(t[g]) == best)}


func observe(actor_id: String, state: WaiWorldState, _seen: Array[WaiEvent]) -> Dictionary:
	return GolfObservation.world(self, state) if actor_id == world_id else GolfObservation.golfer(self, actor_id, state)
