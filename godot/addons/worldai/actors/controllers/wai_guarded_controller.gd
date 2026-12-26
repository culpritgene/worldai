class_name WaiGuardedController
extends WaiController
## Watches the mind behind an actor and never leaves a decision unanswered.
## Wraps the real controller (`primary`) and a controller that needs no model
## (`stand_in`). When the primary errors or is slower than `timeout_s`:
##   - STAND_IN: the stand-in decides this once; the primary is asked again next time.
##   - HOLD: keep asking the primary, and let the game wait, until it answers or
##     someone calls release().
## This covers more than WaiMatchRunner's reachability check, which only sees
## whether the mind service answers pings: here a model that is signed out, over
## its limit or stuck counts too, and each actor can have its own policy.
## Every change is reported through `availability_changed`, so the game can log
## it as actor.reachable / actor.unreachable and show it.

signal availability_changed(actor_id: String, state: String, reason: String)

enum Policy { STAND_IN, HOLD }

const UNKNOWN := "unknown"
const ONLINE := "online"
const STANDING_IN := "standing_in"
const HOLDING := "holding"

var primary: WaiController
var stand_in: WaiController
var policy := Policy.STAND_IN
var timeout_s := 90.0
var retry_s := 5.0
var state := UNKNOWN
var reason := ""
## Milliseconds the last answered decision took.
var last_latency_ms := 0
var _tree: SceneTree
var _attempt: WaiDecisionRequest
var _outer: WaiDecisionRequest
var _tries := 0


static func make(tree: SceneTree, p_primary: WaiController, p_stand_in: WaiController,
		p_policy: Policy = Policy.STAND_IN, p_timeout_s: float = 90.0) -> WaiGuardedController:
	var c := WaiGuardedController.new()
	c._tree = tree
	c.primary = p_primary
	c.stand_in = p_stand_in
	c.policy = p_policy
	c.timeout_s = p_timeout_s
	return c


func decide(request: WaiDecisionRequest) -> void:
	primary.actor = actor
	stand_in.actor = actor
	_outer = request
	_tries = 0
	_ask_primary()


func on_perceive(event: WaiEvent) -> void:
	primary.actor = actor
	stand_in.actor = actor
	primary.on_perceive(event)
	stand_in.on_perceive(event)


func takes_pictures() -> bool:
	return primary.takes_pictures()


func kind() -> String:
	return primary.kind()


## Tell the guard what a health check found, between decisions.
func report(ok: bool, detail: String) -> void:
	if is_deciding():
		return  # the open decision is the better evidence
	_set_state(ONLINE if ok else STANDING_IN if policy == Policy.STAND_IN else HOLDING, "" if ok else detail)


func is_deciding() -> bool:
	return _outer != null and not _outer.closed


## HOLD only: stop waiting and let the stand-in take this decision.
func release() -> void:
	if is_deciding() and state == HOLDING:
		_drop_attempt()
		_use_stand_in(reason)


func _ask_primary() -> void:
	_tries += 1
	var r := WaiDecisionRequest.new()
	r.decision_id = _outer.decision_id if _tries == 1 else "%s.%d" % [_outer.decision_id, _tries]
	r.actor_id = _outer.actor_id
	r.observation = _outer.observation
	r.actions = _outer.actions
	r.other_actions = _outer.other_actions
	r.behaviors = _outer.behaviors
	r.running_behavior = _outer.running_behavior
	r.deadline_ms = int(timeout_s * 1000)
	r.issued_at_ms = Time.get_ticks_msec()
	_attempt = r
	r.fulfilled.connect(_on_answer)
	r.failed.connect(_on_failed)
	_after(timeout_s, func() -> void:
		if not r.closed:
			primary.cancel(r.decision_id)
			r.fail("no answer in %d s" % int(timeout_s)))
	primary.decide(r)


## Real seconds, also when the game runs faster than real time (--fixed-fps).
func _after(seconds: float, then: Callable) -> void:
	var due := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < due:
		await _tree.process_frame
	then.call()


func _on_answer(r: WaiDecisionRequest) -> void:
	if r != _attempt or not is_deciding():
		return
	last_latency_ms = Time.get_ticks_msec() - r.issued_at_ms
	_set_state(ONLINE, "")
	_outer.fulfill(r.intent)


func _on_failed(r: WaiDecisionRequest) -> void:
	if r != _attempt or not is_deciding():
		return
	if policy == Policy.STAND_IN:
		_use_stand_in(r.failure)
		return
	_set_state(HOLDING, r.failure)
	_after(retry_s, func() -> void:
		if r == _attempt and is_deciding():
			_ask_primary())


func _use_stand_in(why: String) -> void:
	_set_state(STANDING_IN, why)
	stand_in.decide(_outer)


func _drop_attempt() -> void:
	var r := _attempt
	_attempt = null
	if r and not r.closed:
		r.close()
		primary.cancel(r.decision_id)


func _set_state(s: String, why: String) -> void:
	if s == state and why == reason:
		return
	state = s
	reason = why
	availability_changed.emit(actor.actor_id if actor else "", s, why)
