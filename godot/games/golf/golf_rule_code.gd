class_name GolfRuleCode
extends RefCounted
## Rules the world agent writes as code while the match runs ("laws").
##
## A law is a trigger, an optional condition and a few assignments, each a Godot
## expression: {trigger: "bounce", when: "surface == 'sand'", set: {v_up: "v_up * 3"}}.
## The expressions are parsed by Godot's Expression class, but only after every
## name in them was checked against a whitelist, so a law can read the listed
## variables, call the listed math functions and write the listed outputs, and
## nothing else: no engine objects, no files, no methods.
## Laws never learn whose ball it is, so they apply to both golfers alike.

const TRIGGERS := {
	"launch": "once, as the ball leaves the club",
	"tick": "30 times a second while the ball moves",
	"bounce": "each time the ball hits the ground",
	"rest": "once, when the ball has stopped (not when it is holed)",
}
const INPUTS: PackedStringArray = [
	"t", "along", "right", "height", "v_along", "v_right", "v_up", "speed",
	"cup_along", "cup_right", "dist", "surface", "bounces", "round", "strokes", "behind",
]
const INPUT_HELP := "t (seconds since launch), along, right (position, m), height (above ground, m), v_along, v_right, v_up, speed (m/s), cup_along, cup_right, dist (to the cup, m), surface (text), bounces, round, strokes (this golfer, this hole, including this one), behind (strokes this golfer trails by in the match, negative when leading)"
const FLIGHT_OUTPUTS: PackedStringArray = ["v_along", "v_right", "v_up"]
const REST_OUTPUTS: PackedStringArray = ["along", "right", "penalty"]
const FUNCTIONS: PackedStringArray = [
	"sin", "cos", "tan", "atan2", "sqrt", "pow", "exp", "abs", "sign", "min", "max",
	"clamp", "floor", "ceil", "round", "fmod", "lerp",
]
const WORDS: PackedStringArray = ["and", "or", "not", "if", "else", "true", "false", "PI", "TAU"]
const MAX_CHARS := 240
const MAX_SPEED := 120.0

var law: Dictionary
var _when: Expression
var _set: Dictionary = {}  # output -> Expression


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
	var sources: Array = [str(p_law.get("when", ""))]
	sources.append_array((sets as Dictionary).values())
	for src: Variant in sources:
		var why := _source_problem(str(src))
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
		c._when = Expression.new()
		c._when.parse(str(p_law["when"]), INPUTS)
	for k: String in p_law["set"]:
		var e := Expression.new()
		e.parse(str(p_law["set"][k]), INPUTS)
		c._set[k] = e
	return c


## Values for the outputs, {} when the condition is false, null when the law failed.
func run(inputs: Dictionary) -> Variant:
	var values: Array = []
	for i in INPUTS:
		values.append(inputs[i])
	if _when:
		var cond: Variant = _when.execute(values, null, false)
		if _when.has_execute_failed():
			return null
		if not cond:
			return {}
	var out := {}
	for k: String in _set:
		var e: Expression = _set[k]
		var v: Variant = e.execute(values, null, false)
		if e.has_execute_failed() or not (typeof(v) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL]) or not is_finite(float(v)):
			return null
		out[k] = float(v)
	return out


static func _source_problem(src: String) -> String:
	if src.length() > MAX_CHARS:
		return "longer than %d characters" % MAX_CHARS
	var strings := RegEx.create_from_string("'[A-Za-z_ ]*'|\"[A-Za-z_ ]*\"")
	var bare := strings.sub(src, " 0 ", true)
	var allowed := RegEx.create_from_string("^[A-Za-z0-9_+\\-*/%<>=!&|(),.\\s]*$")
	if allowed.search(bare) == null:
		return "uses a character that is not allowed"
	if RegEx.create_from_string("\\.\\s*[A-Za-z_]").search(bare):
		return "member access is not allowed"
	for m in RegEx.create_from_string("(?<![0-9.A-Za-z_])[A-Za-z_][A-Za-z0-9_]*").search_all(bare):
		var word := m.get_string()
		var is_call := bare.substr(m.get_end()).strip_edges().begins_with("(")
		if is_call and not (word in FUNCTIONS or word in WORDS):
			return "%s() is not an allowed function" % word
		if not is_call and not (word in INPUTS or word in WORDS):
			return "%s is not a known variable" % word
	if src.strip_edges() != "":
		var e := Expression.new()
		if e.parse(src, INPUTS) != OK:
			return e.get_error_text()
	return ""
