class_name WaiBehaviorHost
extends RefCounted
## Runs one actor's behaviours. At most one runs at a time: it holds the body.
## The host applies directives, enforces limits so a report always comes, and
## turns everything that happens into events (started, adjusted, progress,
## finished, failed, interrupted) that the actor perceives.

const DEFAULT_TIMEOUT_S := 30.0
const MAX_TIMEOUT_S := 300.0

var actor_id: String
var body: Node3D
var world: WaiWorldQuery
## Set by the runner. commit: (WaiEvent) -> void. submit: (WaiIntent) -> String ("" = accepted).
var commit: Callable
var submit: Callable
## Seconds between behavior.progress events. 0 = none.
var progress_interval_s: float = 2.0
var current: WaiBehavior

var _factories: Dictionary = {}  # name -> Callable() -> WaiBehavior
var _specs: Array[Dictionary] = []
var _limits: Dictionary = {}
var _elapsed := 0.0
var _travelled := 0.0
var _last_pos := Vector3.ZERO
var _since_progress := 0.0


static func make(p_actor_id: String, p_body: Node3D, p_world: WaiWorldQuery) -> WaiBehaviorHost:
	var h := WaiBehaviorHost.new()
	h.actor_id = p_actor_id
	h.body = p_body
	h.world = p_world
	return h


## Register a behaviour by a factory that returns a fresh instance each start.
func register(factory: Callable) -> void:
	var b: WaiBehavior = factory.call()
	var s := b.spec()
	assert(not _factories.has(s["name"]), "duplicate behaviour %s" % s["name"])
	_factories[s["name"]] = factory
	_specs.append(s)


## A fresh behaviour by name, for behaviours made of other behaviours.
func create(name: String) -> WaiBehavior:
	return _new(name)


func specs() -> Array[Dictionary]:
	return _specs


func running() -> String:
	return current.spec()["name"] if current else ""


static func limits_schema() -> Dictionary:
	return {"type": "object", "additionalProperties": false, "properties": {
		"timeout_s": {"type": "number", "exclusiveMinimum": 0, "maximum": MAX_TIMEOUT_S,
			"description": "Give up after this many seconds (default %d)." % DEFAULT_TIMEOUT_S},
		"max_distance_m": {"type": "number", "exclusiveMinimum": 0,
			"description": "Give up after travelling this far."},
	}}


## "" when the directive can be applied right now, else a reason. Changes nothing.
func check(intent: WaiIntent) -> String:
	match intent.op:
		WaiIntent.OP_START:
			if not _factories.has(intent.action):
				return "unknown behaviour %s" % intent.action
			for k in intent.limits:
				if not k in ["timeout_s", "max_distance_m"]:
					return "unknown limit %s" % k
				if not typeof(intent.limits[k]) in [TYPE_INT, TYPE_FLOAT] or float(intent.limits[k]) <= 0.0:
					return "limit %s must be a positive number" % k
			return _new(intent.action).check(intent.args)
		WaiIntent.OP_ADJUST:
			return current.check_adjust(intent.args) if current else "no behaviour is running"
		WaiIntent.OP_STOP:
			return "" if current else "no behaviour is running"
	return "unknown directive op %s" % intent.op


## Apply a directive that passed check().
func apply(intent: WaiIntent) -> void:
	match intent.op:
		WaiIntent.OP_START:
			interrupt("directive")
			current = _new(intent.action)
			current.args = intent.args
			_limits = {
				"timeout_s": minf(float(intent.limits["timeout_s"]), MAX_TIMEOUT_S) if intent.limits.has("timeout_s") else current.default_timeout_s(),
				"max_distance_m": float(intent.limits.get("max_distance_m", INF)),
			}
			_elapsed = 0.0
			_travelled = 0.0
			_since_progress = 0.0
			_last_pos = body.global_position
			_emit("behavior.started", {"args": intent.args, "limits": intent.limits})
			current.begin()
			_settle()
		WaiIntent.OP_ADJUST:
			current.adjust(intent.args)
			_emit("behavior.adjusted", {"args": intent.args})
		WaiIntent.OP_STOP:
			interrupt("stop")


## End the running behaviour from outside. `by` says who or what did it.
func interrupt(by: String) -> void:
	if current:
		_close("behavior.interrupted", {"by": by})


## One physics tick of the running behaviour.
func tick(delta: float) -> void:
	if current == null:
		return
	current.tick(delta)
	_elapsed += delta
	var pos := body.global_position
	_travelled += (pos - _last_pos).length()
	_last_pos = pos
	if _settle():
		return
	if _elapsed >= float(_limits["timeout_s"]):
		_close("behavior.failed", {"reason": "timeout"})
	elif _travelled >= float(_limits["max_distance_m"]):
		_close("behavior.failed", {"reason": "max_distance"})
	elif progress_interval_s > 0.0:
		_since_progress += delta
		if _since_progress >= progress_interval_s:
			_since_progress = 0.0
			_emit("behavior.progress", _summary().merged(current.progress()))


func _new(name: String) -> WaiBehavior:
	var b: WaiBehavior = _factories[name].call()
	b.host = self
	return b


## Report a behaviour that finished or failed by itself. True when it ended.
func _settle() -> bool:
	if current == null or current.status == WaiBehavior.Status.RUNNING:
		return current == null
	if current.status == WaiBehavior.Status.FINISHED:
		_close("behavior.finished", {"result": current.outcome})
	else:
		_close("behavior.failed", current.outcome)
	return true


func _close(type: String, payload: Dictionary) -> void:
	var b := current
	current = null  # free the body before anyone reacts to the report
	b.end()
	_emit(type, _summary().merged(payload, true), b)


func _summary() -> Dictionary:
	return {"elapsed_s": snappedf(_elapsed, 0.01), "travelled_m": snappedf(_travelled, 0.01), "position": jsonify(body.global_position)}


func _emit(type: String, payload: Dictionary, b: WaiBehavior = current) -> void:
	payload["behavior"] = b.spec()["name"]
	commit.call(WaiEvent.make(type, payload, actor_id, [actor_id]))


static func jsonify(v: Vector3) -> Array:
	return [snappedf(v.x, 0.01), snappedf(v.y, 0.01), snappedf(v.z, 0.01)]
