class_name WaiMatchRunner
extends Node
## Runs one match: asks the ruleset who acts, collects intents from controllers
## (with deadlines and fallbacks), checks roles and rules, and commits events.
## Every state change goes through commit(): log, then reducer, then perception.
##
## Two schedules, chosen by ruleset.is_realtime():
##   - turns: next_step() names who decides, everyone answers, resolve() runs.
##   - real time: the world advances every physics tick; each actor is asked
##     only when something wakes it, its behaviours act in between, and its
##     answer is checked against the world as it is when the answer arrives.

signal event_committed(event: WaiEvent)
signal match_finished(result: Dictionary)

enum TimeMode {
	LIVE,      ## Wall clock; steps' deadlines apply; slow actors get fallbacks.
	LOCKSTEP,  ## Wait for every answer (up to budget.lockstep_timeout_ms). For headless sims and video.
	           ## In real time the simulation pauses while any decision is open, so runs do not depend on model speed.
}

## Real time: seconds before an actor whose decision timed out is asked again.
const RETRY_S := 1.0

var ruleset: WaiRuleset
var state := WaiWorldState.new()
var event_log := WaiEventLog.new()
var actors: Dictionary = {}  # actor_id -> WaiActor
var actor_order: PackedStringArray = []
var time_mode: TimeMode = TimeMode.LOCKSTEP
var budget := WaiBudget.new()
var seed_value: int = 0
var tick: int = 0
## Real time: simulated seconds since the match started.
var sim_time: float = 0.0
## While an actor's mind is unreachable: false = fall back at once,
## true = hold its decision open until it is back (lockstep timeout still applies).
var pause_when_unreachable: bool = false
## Real time in lockstep, for filming: wait for open decisions right here, without
## letting the engine draw frames in which nothing moves. Called again and again
## meanwhile; it must keep the connection to the minds going.
var wait_in_place := Callable()
var _rng := RandomNumberGenerator.new()
var _decision_counter := 0
var _running := false
var _reachable: Dictionary = {}  # actor_id -> bool, last value logged
var _open: Dictionary = {}     # real time: actor_id -> WaiDecisionRequest awaiting an answer
var _wake_at: Dictionary = {}  # real time: actor_id -> sim_time of its next decision
var _stale: Dictionary = {}    # real time: actor_id -> true when a wake event arrived mid-decision


func configure(config: WaiMatchConfig) -> void:
	config.apply_to(self)


func add_actor(actor: WaiActor) -> void:
	assert(not actors.has(actor.actor_id), "duplicate actor id %s" % actor.actor_id)
	actors[actor.actor_id] = actor
	actor_order.append(actor.actor_id)
	add_child(actor)
	if actor.behaviors:
		actor.behaviors.commit = commit
		actor.behaviors.submit = submit.bind(actor.actor_id)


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
	var reason := ""
	if ruleset.is_realtime():
		reason = await _run_realtime()
	else:
		reason = await _run_turns()
	var result := ruleset.result(state)
	commit(WaiEvent.make("match.ended", {"reason": reason, "result": result}))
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
			if _wake_at.has(id) and ruleset.wakes(id, event):
				_wake_at[id] = sim_time
				_stale[id] = _open.has(id)
	event_committed.emit(event)
	return event


## An intent from outside a decision: a behaviour acting for its actor (per-tick
## actions pass the same checks as the mind's). Returns "" when it was accepted
## and resolved, else the reason, which is also logged as intent.rejected.
func submit(intent: WaiIntent, actor_id: String, source: String = "behavior") -> String:
	var reason := _legality(actor_id, intent, source)
	if reason != "":
		commit(WaiEvent.make("intent.rejected", {"intent": intent.to_dict(), "reason": reason, "source": source}, actor_id, [actor_id]))
		return reason
	commit(WaiEvent.make("intent.submitted", {"intent": intent.to_dict(), "source": source}, actor_id, [actor_id]))
	if intent.speech != "":
		commit(WaiEvent.make("actor.said", {"text": intent.speech}, actor_id))
	_execute(actor_id, intent)
	return ""


## Real time: ask this actor again as soon as it is free.
func wake(actor_id: String) -> void:
	_wake_at[actor_id] = sim_time


## Real time: is a decision of this actor still open or about to be asked?
func is_deciding(actor_id: String) -> bool:
	return _open.has(actor_id) or sim_time >= float(_wake_at.get(actor_id, INF))


func _run_turns() -> String:
	while not ruleset.is_over(state):
		var step := ruleset.next_step(state)
		if step == null or step.actor_ids.is_empty():
			push_error("ruleset returned no step but match is not over")
			break
		var intents := await _collect(step)
		for e in ruleset.resolve(intents, state, _rng):
			commit(e)
		tick += 1
	return "rules"


func _run_realtime() -> String:
	var dt := 1.0 / Engine.physics_ticks_per_second
	for id in actor_order:
		_wake_at[id] = ruleset.first_wake_s(id)
	var reason := "rules"
	while not ruleset.is_over(state):
		await get_tree().physics_frame
		_service_decisions()
		while time_mode == TimeMode.LOCKSTEP and wait_in_place.is_valid() and not _open.is_empty():
			wait_in_place.call()
			_service_decisions()
		if time_mode == TimeMode.LOCKSTEP and not _open.is_empty():
			continue  # the world holds still while minds think
		tick += 1
		sim_time += dt
		for id in actor_order:
			var host := (actors[id] as WaiActor).behaviors
			if host:
				host.tick(dt)
		if budget.max_match_seconds > 0.0 and sim_time >= budget.max_match_seconds:
			reason = "time_limit"
			break
	for id in actor_order:
		if _open.has(id):
			(_open[id] as WaiDecisionRequest).close()
		var host := (actors[id] as WaiActor).behaviors
		if host:
			host.interrupt("match_end")
	_open.clear()
	_wake_at.clear()
	return reason


## Real time: handle answers and timeouts, and ask actors that are due.
func _service_decisions() -> void:
	var now := Time.get_ticks_msec()
	_check_reachability()
	for id in actor_order:
		var actor: WaiActor = actors[id]
		var req: WaiDecisionRequest = _open.get(id)
		if req != null:
			if not req.closed and not _reachable.get(id, true):
				if not pause_when_unreachable:
					req.close()  # behaviours carry on; the actor is asked again after RETRY_S
				elif time_mode == TimeMode.LIVE:
					req.issued_at_ms = now  # the deadline restarts when the mind is back
			if not req.closed and not req.expired(now):
				continue
			req.close()
			_open.erase(id)
			var stale: bool = _stale.get(id, false)
			_stale[id] = false
			if req.is_answered():
				_answer(req)
			else:
				commit(WaiEvent.make("decision.timed_out", {"decision_id": req.decision_id}, id, [id]))
				_wake_at[id] = sim_time + RETRY_S
			if stale:
				_wake_at[id] = sim_time  # something happened while it was thinking
		elif sim_time >= float(_wake_at[id]) and actor.controller and not _over_budget(actor):
			var deadline := budget.lockstep_timeout_ms if time_mode == TimeMode.LOCKSTEP else budget.decision_deadline_ms
			_open[id] = _ask(actor, deadline)
			_wake_at[id] = INF


## Real time: check and carry out an answer, and schedule the actor's next wake.
## The wake is set before anything is committed, so an event the answer causes
## (a rejection, a behaviour that ends at once) can still pull it earlier.
func _answer(req: WaiDecisionRequest) -> void:
	var intent := req.intent
	_wake_at[req.actor_id] = sim_time + (intent.wake_after_ms / 1000.0 if intent.wake_after_ms > 0 and ruleset.may_go_on(req.actor_id) else ruleset.default_wake_s())
	var reason := _check(req, intent)
	if reason != "":
		commit(WaiEvent.make("intent.rejected", {"decision_id": req.decision_id, "intent": intent.to_dict(), "reason": reason}, req.actor_id, [req.actor_id]))
		return
	commit(WaiEvent.make("intent.submitted", {"decision_id": req.decision_id, "intent": intent.to_dict(), "source": "controller"}, req.actor_id, [req.actor_id]))
	if intent.note != "":
		commit(WaiEvent.make("mind.note", {"decision_id": req.decision_id, "note": intent.note}, req.actor_id, [req.actor_id]))
	if intent.speech != "":
		commit(WaiEvent.make("actor.said", {"text": intent.speech}, req.actor_id))
	_execute(req.actor_id, intent)


func _execute(actor_id: String, intent: WaiIntent) -> void:
	if intent.is_directive():
		(actors[actor_id] as WaiActor).behaviors.apply(intent)
	else:
		for e in ruleset.resolve({actor_id: intent}, state, _rng):
			commit(e)


func _over_budget(actor: WaiActor) -> bool:
	return budget.max_decisions_per_actor > 0 and actor.decisions_made >= budget.max_decisions_per_actor


## Build a decision request for the actor, log it and hand it to its controller.
func _ask(actor: WaiActor, deadline_ms: int) -> WaiDecisionRequest:
	var id := actor.actor_id
	var req := WaiDecisionRequest.new()
	_decision_counter += 1
	req.decision_id = "d%d" % _decision_counter
	req.actor_id = id
	req.actions = ruleset.available_actions(id, state)
	var offered := req.action_names()
	for spec in ruleset.all_actions(id):
		if not spec["name"] in offered:
			req.other_actions.append(spec)
	if actor.behaviors:
		for spec in actor.behaviors.specs():
			if actor.role and actor.role.allows(spec["name"]):
				req.behaviors.append(spec)
		req.running_behavior = actor.behaviors.running()
	req.observation = ruleset.observe(id, state, actor.seen)
	req.deadline_ms = deadline_ms
	req.issued_at_ms = Time.get_ticks_msec()
	commit(WaiEvent.make("decision.requested", {"decision_id": req.decision_id, "deadline_ms": req.deadline_ms}, id, [id]))
	var over_budget := _over_budget(actor)
	actor.decisions_made += 1
	var unreachable := actor.controller != null and not actor.controller.is_reachable()
	if actor.controller and not over_budget and not (unreachable and not pause_when_unreachable):
		_hand_over(actor, req)
	else:
		req.close()
	return req


## Give the request to the mind, with a picture if this actor has eyes.
func _hand_over(actor: WaiActor, req: WaiDecisionRequest) -> void:
	if actor.eyes and actor.controller.takes_pictures():
		var file := req.decision_id + ".jpg"
		var picture := await actor.eyes.see(file)
		if req.closed:
			return
		if not picture.is_empty():
			if not req.observation.has("parts"):
				req.observation = {"parts": [{"type": "facts", "facts": req.observation}]}
			req.observation["parts"].append(picture)
			commit(WaiEvent.make("actor.saw", {"decision_id": req.decision_id, "picture": file, "caption": picture["caption"]}, actor.actor_id, [actor.actor_id]))
	actor.controller.decide(req)


## Ask every actor in the step, wait, then validate. Returns actor_id -> WaiIntent.
func _collect(step: WaiStep) -> Dictionary:
	var requests: Array[WaiDecisionRequest] = []
	for id in step.actor_ids:
		requests.append(_ask(actors[id], _deadline_for(step)))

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
		if intent.speech != "":
			commit(WaiEvent.make("actor.said", {"text": intent.speech}, r.actor_id))
		if source == "controller" and intent.note != "":
			commit(WaiEvent.make("mind.note", {"decision_id": r.decision_id, "note": intent.note}, r.actor_id, [r.actor_id]))
		accepted[r.actor_id] = intent
	return accepted


## Was it offered in this request, and is it legal in the world as it is now?
func _check(req: WaiDecisionRequest, intent: WaiIntent) -> String:
	var reason := _legality(req.actor_id, intent, "controller")
	if reason != "" or (intent.is_directive() and intent.op != WaiIntent.OP_START):
		return reason
	var offered := req.behavior_names() if intent.is_directive() else req.action_names()
	if not intent.action in offered:
		return "%s %s not available now" % ["behaviour" if intent.is_directive() else "action", intent.action]
	return _power_gate(actors[req.actor_id], intent.action, req.behaviors if intent.is_directive() else req.actions)


## Role first, then the rules (actions) or the behaviour host (directives).
func _legality(actor_id: String, intent: WaiIntent, source: String) -> String:
	var actor: WaiActor = actors[actor_id]
	var names_something := not intent.is_directive() or intent.op == WaiIntent.OP_START
	if names_something and (actor.role == null or not actor.role.allows(intent.action)):
		return "role %s may not %s" % [actor.role.role_name if actor.role else "?", intent.action]
	if intent.is_directive():
		return actor.behaviors.check(intent) if actor.behaviors else "actor has no body to direct"
	if intent.kind != WaiIntent.KIND_ACTION:
		return "unknown intent kind %s" % intent.kind
	if source == "controller" and actor.behaviors and actor.behaviors.current and ruleset.holds_body(intent.action):
		return "body is busy with %s; stop it first" % actor.behaviors.running()
	if source != "controller":  # no request to look the spec up in: ask the rules what is on offer now
		var reason := _power_gate(actor, intent.action, ruleset.available_actions(actor_id, state))
		if reason != "":
			return reason
	return ruleset.validate(actor_id, intent, state)


## "" when the role has the power the named spec asks for (or the spec is not listed).
func _power_gate(actor: WaiActor, name: String, specs: Array[Dictionary]) -> String:
	for spec in specs:
		if spec["name"] == name and WaiRole.power_of(spec) > actor.role.power:
			return "role %s lacks %s power for %s" % [actor.role.role_name, spec.get("power"), name]
	return ""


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
