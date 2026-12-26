class_name WaiSequence
extends WaiBehavior
## Several behaviours in a row, chosen in one decision: "go there, jump, wave".
## Lets a slow mind act fluently. Stops at the first step that fails.
## Register it last: it can run whatever is registered before it.

const MAX_STEPS := 8

var _step := -1
var _now: WaiBehavior
var _done: Array = []
var _elapsed := 0.0
var _options: Array[Dictionary] = []


## options: specs of the behaviours a step may use.
static func make(options: Array[Dictionary]) -> WaiSequence:
	var s := WaiSequence.new()
	s._options = options
	return s


func spec() -> Dictionary:
	var kinds := _options.map(func(o: Dictionary) -> Dictionary: return {
		"type": "object", "additionalProperties": false, "required": ["do", "args"],
		"properties": {"do": {"const": o["name"]}, "args": o["args"]}})
	return {
		"name": "do_steps",
		"description": "Do several things in a row without being asked in between, up to %d. Steps take the same args as the behaviours of the same name. It stops when a step fails and tells you which." % MAX_STEPS,
		"args": {"type": "object", "additionalProperties": false, "required": ["steps"], "properties": {
			"steps": {"type": "array", "minItems": 1, "maxItems": MAX_STEPS, "items": {"anyOf": kinds}}}},
	}


func default_timeout_s() -> float:
	return 3600.0  # each step has its own limit


func check(a: Dictionary) -> String:
	if typeof(a.get("steps")) != TYPE_ARRAY or a["steps"].is_empty() or a["steps"].size() > MAX_STEPS:
		return "steps must be a list of 1 to %d" % MAX_STEPS
	for i in a["steps"].size():
		var s: Variant = a["steps"][i]
		if typeof(s) != TYPE_DICTIONARY or typeof(s.get("args", {})) != TYPE_DICTIONARY or not _options.any(func(o: Dictionary) -> bool: return o["name"] == s.get("do")):
			return "step %d is not something you can do" % (i + 1)
		# Later steps may only become possible once earlier ones are done.
		var why := host.create(s["do"]).check(s.get("args", {})) if i == 0 else ""
		if why != "":
			return "step 1: " + why
	return ""


func begin() -> void:
	_next()


func tick(delta: float) -> void:
	_elapsed += delta
	if _now.status == Status.RUNNING:
		_now.tick(delta)
	if _now.status == Status.RUNNING and _elapsed > _now.default_timeout_s():
		_now.fail("timeout")
	if _now.status == Status.RUNNING:
		return
	_now.end()
	var name: String = args["steps"][_step]["do"]
	if _now.status == Status.FAILED:
		fail(_now.outcome["reason"], {"failed_step": _step + 1, "failed": name, "detail": _now.outcome, "done": _done})
		return
	_done.append({name: _now.outcome})
	_next()


func _next() -> void:
	_step += 1
	_elapsed = 0.0
	if _step >= args["steps"].size():
		finish({"done": _done})
		return
	var s: Dictionary = args["steps"][_step]
	_now = host.create(s["do"])
	_now.args = s.get("args", {})
	var why := _now.check(_now.args)
	if why != "":
		_now.fail("not possible now", {"why": why})
	else:
		_now.begin()


## What the body is doing at this moment.
func doing() -> String:
	return args["steps"][_step]["do"] if _step < args["steps"].size() else ""


func end() -> void:
	if _now and _now.status == Status.RUNNING:
		_now.end()


func progress() -> Dictionary:
	return {"step": _step + 1, "doing": doing()}
