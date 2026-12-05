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
var _rng := RandomNumberGenerator.new()
var _decision_counter := 0


func add_actor(actor: WaiActor) -> void:
	assert(not actors.has(actor.actor_id), "duplicate actor id %s" % actor.actor_id)
	actors[actor.actor_id] = actor
	actor_order.append(actor.actor_id)
	add_child(actor)


## Run to the end. Await it: `var result := await runner.run_match()`.
func run_match() -> Dictionary:
	_rng.seed = seed_value
	var roster: Array = []
	for id in actor_order:
		var a: WaiActor = actors[id]
		roster.append({"id": id, "role": a.role.role_name if a.role else ""})
	commit(WaiEvent.make("match.started", {"seed": seed_value, "game": ruleset.game_id(), "actors": roster}))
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
	event_log.close()
	match_finished.emit(result)
	return result


func commit(event: WaiEvent) -> WaiEvent:
	event_log.append(event, tick)
	ruleset.apply(state, event)
	for id in actor_order:
		if event.is_visible_to(id):
			(actors[id] as WaiActor).perceive(event)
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
		if actor.controller and not over_budget:
			actor.controller.decide(req)

	while true:
		var now := Time.get_ticks_msec()
		var waiting := false
		for r in requests:
			if not r.closed and not r.expired(now):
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
		accepted[r.actor_id] = intent
	return accepted


func _check(req: WaiDecisionRequest, intent: WaiIntent) -> String:
	var actor: WaiActor = actors[req.actor_id]
	if actor.role == null or not actor.role.allows(intent.action):
		return "role %s may not %s" % [actor.role.role_name if actor.role else "?", intent.action]
	if not intent.action in req.action_names():
		return "action %s not available now" % intent.action
	return ruleset.validate(req.actor_id, intent, state)


func _deadline_for(step: WaiStep) -> int:
	if time_mode == TimeMode.LOCKSTEP:
		return budget.lockstep_timeout_ms
	return step.deadline_ms if step.deadline_ms > 0 else budget.decision_deadline_ms
