class_name WaiMatchRunner
extends Node
## Runs one match: asks the ruleset who acts, collects intents from controllers
## (with deadlines and fallbacks), checks roles and rules, and commits events.
## Every state change goes through commit(): log, then reducer, then perception.

signal event_committed(event: WaiEvent)
signal match_finished(result: Dictionary)

enum TimeMode {
	LIVE,      ## Wall clock; steps' deadlines apply; slow actors get fallbacks.
	LOCKSTEP,  ## Wait for every answer (up to budget.lockstep_timeout_ms). For headless sims and video.
}

var ruleset: WaiRuleset
var state := WaiWorldState.new()
var event_log := WaiEventLog.new()
var actors: Dictionary = {}  # actor_id -> WaiActor
var actor_order: PackedStringArray = []
var time_mode: TimeMode = TimeMode.LOCKSTEP
var budget := WaiBudget.new()
var seed_value: int = 0
var tick: int = 0
## While an actor's mind is unreachable: false = fall back at once,
## true = hold its decision open until it is back (lockstep timeout still applies).
var pause_when_unreachable: bool = false
var _rng := RandomNumberGenerator.new()
var _decision_counter := 0
var _running := false
var _reachable: Dictionary = {}  # actor_id -> bool, last value logged


func configure(config: WaiMatchConfig) -> void:
	config.apply_to(self)


func add_actor(actor: WaiActor) -> void:
	assert(not actors.has(actor.actor_id), "duplicate actor id %s" % actor.actor_id)
	actors[actor.actor_id] = actor
	actor_order.append(actor.actor_id)
	add_child(actor)


## Run to the end. Await it: `var result := await runner.run_match()`.
func run_match() -> Dictionary:
	_rng.seed = seed_value
	_running = true
	var roster: Array = []
	for id in actor_order:
		var a: WaiActor = actors[id]
		roster.append({"id": id, "role": a.role.role_name if a.role else ""})
	commit(WaiEvent.make("match.started", {"seed": seed_value, "game": ruleset.game_id(), "actors": roster}))
	_check_reachability()
	for e in ruleset.setup(state, actor_order, _rng):
		commit(e)
	while not ruleset.is_over(state):
		var step := ruleset.next_step(state)
		if step == null or step.actor_ids.is_empty():
			push_error("ruleset returned no step but match is not over")
			break
		var intents := await _collect(step)
		for e in ruleset.resolve(intents, state, _rng):
			commit(e)
		tick += 1
	var result := ruleset.result(state)
	commit(WaiEvent.make("match.ended", {"reason": "rules", "result": result}))
	_running = false
	event_log.close()
	match_finished.emit(result)
	return result


func commit(event: WaiEvent) -> WaiEvent:
	event_log.append(event, tick)
	ruleset.apply(state, event)
	for id in actor_order:
		var a: WaiActor = actors[id]
		if event.is_visible_to(id) or (a.role != null and a.role.sees_all):
			a.perceive(event)
	event_committed.emit(event)
	return event


## Ask every actor in the step, wait, then validate. Returns actor_id -> WaiIntent.
func _collect(step: WaiStep) -> Dictionary:
	var requests: Array[WaiDecisionRequest] = []
	for id in step.actor_ids:
		var actor: WaiActor = actors[id]
		var req := WaiDecisionRequest.new()
		_decision_counter += 1
		req.decision_id = "d%d" % _decision_counter
		req.actor_id = id
		req.actions = ruleset.available_actions(id, state)
		req.observation = ruleset.observe(id, state, actor.seen)
		req.deadline_ms = _deadline_for(step)
		req.issued_at_ms = Time.get_ticks_msec()
		requests.append(req)
		commit(WaiEvent.make("decision.requested", {"decision_id": req.decision_id, "deadline_ms": req.deadline_ms}, id, [id]))
		var over_budget := budget.max_decisions_per_actor > 0 and actor.decisions_made >= budget.max_decisions_per_actor
		actor.decisions_made += 1
		var unreachable := actor.controller != null and not actor.controller.is_reachable()
		if actor.controller and not over_budget and not (unreachable and not pause_when_unreachable):
			actor.controller.decide(req)
		else:
			req.close()

	while true:
		var now := Time.get_ticks_msec()
		_check_reachability()
		var waiting := false
		for r in requests:
			if r.closed:
				continue
			if not _reachable.get(r.actor_id, true):
				if pause_when_unreachable and time_mode == TimeMode.LIVE:
					r.issued_at_ms = now  # the deadline restarts when the mind is back
				elif not pause_when_unreachable:
					r.close()
					continue
			if not r.expired(now):
				waiting = true
		if not waiting:
			break
		await get_tree().process_frame

	var accepted: Dictionary = {}
	for r in requests:
		r.close()
		var intent: WaiIntent = r.intent
		if intent == null:
			commit(WaiEvent.make("decision.timed_out", {"decision_id": r.decision_id}, r.actor_id, [r.actor_id]))
		else:
			var reason := _check(r, intent)
			if reason != "":
				commit(WaiEvent.make("intent.rejected", {"decision_id": r.decision_id, "intent": intent.to_dict(), "reason": reason}, r.actor_id, [r.actor_id]))
				intent = null
		var source := "controller"
		if intent == null:
			intent = ruleset.fallback(r.actor_id, state)
			source = "fallback"
			if intent == null:
				continue
		commit(WaiEvent.make("intent.submitted", {"decision_id": r.decision_id, "intent": intent.to_dict(), "source": source}, r.actor_id, [r.actor_id]))
		if source == "controller" and intent.note != "":
			commit(WaiEvent.make("mind.note", {"decision_id": r.decision_id, "note": intent.note}, r.actor_id, [r.actor_id]))
		accepted[r.actor_id] = intent
	return accepted


func _check(req: WaiDecisionRequest, intent: WaiIntent) -> String:
	var actor: WaiActor = actors[req.actor_id]
	if actor.role == null or not actor.role.allows(intent.action):
		return "role %s may not %s" % [actor.role.role_name if actor.role else "?", intent.action]
	var spec: Dictionary = {}
	for a in req.actions:
		if a["name"] == intent.action:
			spec = a
	if spec.is_empty():
		return "action %s not available now" % intent.action
	if WaiRole.power_of(spec) > actor.role.power:
		return "role %s lacks %s power for %s" % [actor.role.role_name, spec.get("power"), intent.action]
	return ruleset.validate(req.actor_id, intent, state)


func _deadline_for(step: WaiStep) -> int:
	if time_mode == TimeMode.LOCKSTEP:
		return budget.lockstep_timeout_ms
	return step.deadline_ms if step.deadline_ms > 0 else budget.decision_deadline_ms


func _process(_delta: float) -> void:
	if _running:
		_check_reachability()


## Log every change in whether an actor's mind can answer. Public, so players,
## game masters and the review viewer all see when the world loses its "god".
func _check_reachability() -> void:
	for id in actor_order:
		var a: WaiActor = actors[id]
		var now_ok := a.controller == null or a.controller.is_reachable()
		var was_ok: bool = _reachable.get(id, true)
		if now_ok != was_ok:
			_reachable[id] = now_ok
			commit(WaiEvent.make("actor.reachable" if now_ok else "actor.unreachable",
				{"controller": a.controller.kind() if a.controller else ""}, id))
		elif not _reachable.has(id):
			_reachable[id] = now_ok
