class_name WaiIntent
extends RefCounted
## What an actor proposes to do. Never trusted: the runner checks the actor's
## role, then the ruleset validates it, before anything happens.
##
## Two kinds are implemented:
##   - "action": a game action from the ruleset (`action` + `args`).
##   - "directive": steers an in-engine behaviour. `op` is start | adjust | stop.
##     start: `action` names the behaviour, `args` are its goal and parameters,
##     `limits` bound it. adjust: `args` are the parameters to change. stop: nothing else.

const KIND_ACTION := "action"
const KIND_DIRECTIVE := "directive"
const OP_START := "start"
const OP_ADJUST := "adjust"
const OP_STOP := "stop"

var kind: String = KIND_ACTION
var action: String = ""
var args: Dictionary = {}
var speech: String = ""
var op: String = ""
## Directive start only. See WaiBehaviorHost for the keys.
var limits: Dictionary = {}
## Real-time play: wake this actor for its next decision after this long even
## if nothing it listens for happens. 0 = the ruleset's default.
var wake_after_ms: int = 0
## Private note the mind wants to remember. Committed as a mind.note event that
## only this actor perceives, so its memory can be rebuilt from the log.
var note: String = ""


static func make(p_action: String, p_args: Dictionary = {}, p_speech: String = "") -> WaiIntent:
	var i := WaiIntent.new()
	i.action = p_action
	i.args = p_args
	i.speech = p_speech
	return i


static func start(behavior: String, p_args: Dictionary = {}, p_limits: Dictionary = {}) -> WaiIntent:
	var i := make(behavior, p_args)
	i.kind = KIND_DIRECTIVE
	i.op = OP_START
	i.limits = p_limits
	return i


static func adjust(p_args: Dictionary) -> WaiIntent:
	var i := make("", p_args)
	i.kind = KIND_DIRECTIVE
	i.op = OP_ADJUST
	return i


static func stop() -> WaiIntent:
	var i := make("")
	i.kind = KIND_DIRECTIVE
	i.op = OP_STOP
	return i


func is_directive() -> bool:
	return kind == KIND_DIRECTIVE


func to_dict() -> Dictionary:
	var d := {"action": action, "args": args}
	if speech != "":
		d["speech"] = speech
	if is_directive():
		d["kind"] = kind
		d["op"] = op
		if not limits.is_empty():
			d["limits"] = limits
	if wake_after_ms > 0:
		d["wake_after_ms"] = wake_after_ms
	if note != "":
		d["note"] = note
	return d


static func from_dict(d: Dictionary) -> WaiIntent:
	var i := make(str(d.get("action", "")), _dict(d.get("args")), str(d.get("speech", "")))
	i.kind = str(d.get("kind", KIND_ACTION))
	i.op = str(d.get("op", ""))
	i.limits = _dict(d.get("limits"))
	i.wake_after_ms = maxi(0, int(d.get("wake_after_ms", 0)))
	i.note = str(d.get("note", ""))
	return i


## Model output is untrusted: anything that is not an object becomes {}.
static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}
