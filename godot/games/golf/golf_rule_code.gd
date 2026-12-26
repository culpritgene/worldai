class_name GolfRuleCode
extends RefCounted
## Rules of flight the world agent writes as code while the match runs ("laws").
##
## A law is a trigger, an optional condition and a few assignments, each one
## expression: {trigger: "bounce", when: "surface == 'sand'", set: {v_up: "v_up * 3"}}.
## They run in WaiSandboxCode, so a law can read the listed variables, call the
## built-in maths and write the listed outputs, and nothing else.
## Laws never learn whose ball it is, so they apply to all golfers alike.

const TRIGGERS := {
	"launch": "once, as the ball leaves the club",
	"tick": "30 times a second while the ball moves",
	"bounce": "each time the ball hits the ground",
	"rest": "once, when the ball has stopped (not when it is holed)",
}
const INPUTS: PackedStringArray = [
	"t", "along", "right", "height", "v_along", "v_right", "v_up", "speed",
	"cup_along", "cup_right", "dist", "surface", "bounces", "strokes", "behind",
]
const INPUT_HELP := "t (seconds since launch), along, right (position, m), height (above ground, m), v_along, v_right, v_up, speed (m/s), cup_along, cup_right, dist (to the cup, m), surface (text), bounces, strokes (this golfer, this hole, including this one), behind (strokes this golfer trails by in the match, negative when leading)"
const FLIGHT_OUTPUTS: PackedStringArray = ["v_along", "v_right", "v_up"]
const REST_OUTPUTS: PackedStringArray = ["along", "right", "penalty"]
const MAX_CHARS := 240
const MAX_SPEED := 120.0

var law: Dictionary
var _when: WaiSandboxCode
var _set: Dictionary = {}  # output -> WaiSandboxCode


## "" when the law may be used, else what is wrong with it.
static func problem(p_law: Dictionary) -> String:
	if not TRIGGERS.has(p_law.get("trigger", "")):
		return "trigger must be one of %s" % ", ".join(TRIGGERS.keys())
	var sets: Variant = p_law.get("set")
	if typeof(sets) != TYPE_DICTIONARY or (sets as Dictionary).is_empty():
		return "set must assign at least one output"
	var outputs := REST_OUTPUTS if p_law["trigger"] == "rest" else FLIGHT_OUTPUTS
	for k: Variant in sets:
		if not str(k) in outputs:
			return "%s cannot be set on %s; only %s" % [k, p_law["trigger"], ", ".join(outputs)]
	var sources: Array = (sets as Dictionary).values()
	if str(p_law.get("when", "")).strip_edges() != "":
		sources.append(p_law["when"])
	for src: Variant in sources:
		var why := "longer than %d characters" % MAX_CHARS if str(src).length() > MAX_CHARS else WaiSandboxCode.expression(str(src), INPUTS).error
		if why != "":
			return "'%s': %s" % [src, why]
	var compiled := compile(p_law)
	var inputs := {}
	for i in INPUTS:
		inputs[i] = 1.0
	inputs["surface"] = "fairway"
	if compiled.run(inputs) == null:
		return "it fails when it runs"
	return ""


static func compile(p_law: Dictionary) -> GolfRuleCode:
	var c := GolfRuleCode.new()
	c.law = p_law
	if str(p_law.get("when", "")).strip_edges() != "":
		c._when = WaiSandboxCode.expression(str(p_law["when"]), INPUTS)
	for k: String in p_law["set"]:
		c._set[k] = WaiSandboxCode.expression(str(p_law["set"][k]), INPUTS)
	return c


## Values for the outputs, {} when the condition is false, null when the law failed.
func run(inputs: Dictionary) -> Variant:
	var values: Array = []
	for i in INPUTS:
		values.append(inputs[i])
	if _when:
		var cond: Variant = _when.run("_", values)
		if _when.error != "":
			return null
		if not cond:
			return {}
	var out := {}
	for k: String in _set:
		var v: Variant = (_set[k] as WaiSandboxCode).run("_", values)
		if not (typeof(v) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL]):
			return null
		out[k] = float(v)
	return out
