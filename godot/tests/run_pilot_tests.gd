extends SceneTree
## Headless tests for real-time play and the 3D pilot:
##   godot --headless --fixed-fps 60 --path godot -s tests/run_pilot_tests.gd
## --fixed-fps makes simulated time run as fast as the machine allows.
## Set WAI_MIND_URL and WAI_MIND_TOKEN to also drive the body from the mind service.

var _failures: Array[String] = []
var _count := 0


func _initialize() -> void:
	_run_all.call_deferred()


func _run_all() -> void:
	await _test_scripted_mind_solves_the_room()
	await _test_blocked_walk_reports_what_blocked_it()
	await _test_directives_limits_and_interrupts()
	await _test_illegal_intents_are_rejected()
	await _test_live_world_keeps_moving_while_the_mind_thinks()
	if OS.get_environment("WAI_MIND_URL") != "":
		await _test_mind_service_drives_the_body()
	else:
		print("skip  mind service drives the body (WAI_MIND_URL not set)")
	print("%d checks, %d failed" % [_count, _failures.size()])
	for f in _failures:
		printerr("FAIL  ", f)
	quit(1 if _failures.size() > 0 else 0)


func _check(cond: bool, what: String) -> void:
	_count += 1
	if not cond:
		_failures.append(what)


## A controller that plays the given intents in order, one per decision, then waits.
func _plan(steps: Array) -> WaiScriptController:
	var i := [0]
	return WaiScriptController.make(func(_r: WaiDecisionRequest) -> WaiIntent:
		i[0] += 1
		if i[0] > steps.size():
			var idle := WaiIntent.make("wait")
			idle.wake_after_ms = 600000
			return idle
		return steps[i[0] - 1])


func _match(controller: WaiController, max_seconds: float = 60.0) -> PilotRoomMatch:
	var m := PilotRoomMatch.build(root, controller)
	m.runner.budget.max_match_seconds = max_seconds
	await m.ready()
	return m


func _events(m: PilotRoomMatch, type: String) -> Array[WaiEvent]:
	return m.runner.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type == type)


func _after(ms: int, intent: WaiIntent) -> WaiIntent:
	intent.wake_after_ms = ms
	return intent


func _test_scripted_mind_solves_the_room() -> void:
	var m := await _match(PilotRoomScriptPolicy.controller())
	var result: Dictionary = await m.runner.run_match()
	_check(result.get("success", false), "scripted mind puts the gem on the pedestal: %s" % [result])
	_check(m.runner.event_log.events[-1].payload["reason"] == "rules", "match ends by the rules, not the time limit")
	_check(_events(m, "intent.rejected").is_empty(), "no intent was rejected: %s" % [_events(m, "intent.rejected").map(func(e: WaiEvent) -> Dictionary: return e.payload)])
	var order := m.runner.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type.begins_with("pilot_room.") and e.type != "pilot_room.setup").map(func(e: WaiEvent) -> String: return e.type.trim_prefix("pilot_room."))
	_check(order == ["picked_up", "door_opened", "picked_up", "gem_placed"], "world events in order: %s" % [order])
	_check(_events(m, "behavior.finished").size() == 4, "four behaviours finished, got %d" % _events(m, "behavior.finished").size())
	var decisions := _events(m, "decision.requested").size()
	_check(decisions <= 6, "the mind was asked only when something ended (%d decisions for %d ticks)" % [decisions, m.runner.tick])
	var acts := m.runner.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type == "intent.submitted" and e.payload["source"] == "behavior")
	_check(acts.size() == 4, "behaviours' own actions went through the validator and the log")
	var replayed := WaiReplay.rebuild(PilotRoomRules.new(), m.runner.event_log.events)
	_check(replayed.fingerprint() == m.runner.state.fingerprint(), "replaying the log rebuilds the same state")
	print("pass  scripted mind solves the room in %.1f simulated s, %d decisions" % [m.runner.sim_time, decisions])
	m.dispose()


func _test_blocked_walk_reports_what_blocked_it() -> void:
	var m := await _match(_plan([WaiIntent.start("go_to", {"target": "pedestal"})]), 20.0)
	await m.runner.run_match()
	var failed := _events(m, "behavior.failed")
	_check(failed.size() == 1 and failed[0].payload.get("reason") == "blocked", "walk into the locked door fails as blocked: %s" % [failed.map(func(e: WaiEvent) -> Dictionary: return e.payload)])
	_check(failed.size() == 1 and failed[0].payload.get("by") == "door", "the report names the door")
	_check(_events(m, "decision.requested").size() == 2, "the failure woke the mind once")
	_check(m.body.global_position.x < PilotRoomWorld.WALL_X, "the body stayed on its side of the door")
	print("pass  blocked walk reports the door")
	m.dispose()


func _test_directives_limits_and_interrupts() -> void:
	var m := await _match(_plan([
		_after(300, WaiIntent.start("go_to", {"target": "key"}, {"timeout_s": 0.2})),  # fails: timeout
		_after(300, WaiIntent.start("go_to", {"x": 5.0, "z": 3.0})),
		_after(300, WaiIntent.adjust({"speed": 1.0})),
		_after(300, WaiIntent.start("go_to", {"target": "gem"})),  # interrupts the walk above
		_after(300, WaiIntent.stop()),
		_after(300, WaiIntent.start("go_to", {"x": -4.0, "z": 3.0}, {"max_distance_m": 0.5})),  # fails: max_distance
	]), 10.0)
	await m.runner.run_match()
	var failed := _events(m, "behavior.failed").map(func(e: WaiEvent) -> String: return e.payload["reason"])
	_check(failed == ["timeout", "max_distance"], "limits end behaviours with a report: %s" % [failed])
	var by := _events(m, "behavior.interrupted").map(func(e: WaiEvent) -> String: return e.payload["by"])
	_check(by == ["directive", "stop"], "a new start and a stop both interrupt: %s" % [by])
	_check(_events(m, "behavior.adjusted").size() == 1, "adjust changes a running behaviour without a restart")
	_check(_events(m, "behavior.started").size() == 4, "four behaviours started")
	_check(_events(m, "intent.rejected").is_empty(), "all directives were legal")
	_check(m.hero.behaviors.current == null and m.body.velocity == Vector3.ZERO, "body is at rest at the end")
	print("pass  directives: limits, adjust, interrupt, stop")
	m.dispose()


func _test_illegal_intents_are_rejected() -> void:
	var m := await _match(_plan([
		WaiIntent.make("pick_up", {"target": "key"}),                      # too far
		WaiIntent.start("fly", {}),                                         # role does not allow it
		WaiIntent.start("go_to", {"target": "moon"}),                      # no such entity
		WaiIntent.start("go_to", {"target": "key"}, {"timeout_s": -1}),   # bad limit
		WaiIntent.stop(),                                                   # nothing to stop
		_after(300, WaiIntent.start("go_to", {"x": 5.0, "z": 3.0})),
		WaiIntent.make("drop"),                                             # body is busy and hands are empty
	]), 6.0)
	await m.runner.run_match()
	var reasons := _events(m, "intent.rejected").map(func(e: WaiEvent) -> String: return e.payload["reason"])
	_check(reasons.size() == 6, "six intents rejected, got %d: %s" % [reasons.size(), reasons])
	var text := "\n".join(reasons)
	for expected: String in ["key is", "role creature may not fly", "unknown target moon", "limit timeout_s must be", "no behaviour is running", "body is busy with go_to"]:
		_check(text.contains(expected), "rejection reason mentions '%s': %s" % [expected, reasons])
	_check(_events(m, "pilot_room.picked_up").is_empty(), "nothing illegal happened")
	print("pass  illegal intents are rejected with reasons")
	m.dispose()


func _test_live_world_keeps_moving_while_the_mind_thinks() -> void:
	var calls := [0]
	var slow := WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		calls[0] += 1
		if calls[0] == 1:
			return _after(200, WaiIntent.start("go_to", {"x": -3.0, "z": -1.0}))
		if calls[0] == 2:  # think for two seconds, then answer
			create_timer(2.0).timeout.connect(func() -> void: r.fulfill(_after(600000, WaiIntent.make("wait"))))
		return null)
	var m := await _match(slow, 4.0)
	m.runner.time_mode = WaiMatchRunner.TimeMode.LIVE
	m.runner.budget.decision_deadline_ms = 0
	var start := m.body.global_position
	await m.runner.run_match()
	_check(_events(m, "behavior.finished").size() == 1, "the walk finished while the mind was thinking")
	_check(m.body.global_position.distance_to(start) > 2.0, "the body moved during the open decision")
	_check(_events(m, "decision.requested").size() == 3, "the finish that arrived mid-thought woke the mind again")
	print("pass  live: world keeps moving while the mind thinks")
	m.dispose()


func _test_mind_service_drives_the_body() -> void:
	var client := WaiMindClient.new()
	root.add_child(client)
	_check(client.connect_to_service(OS.get_environment("WAI_MIND_URL"), OS.get_environment("WAI_MIND_TOKEN"), "pilot") == OK, "connect to mind service")
	var t0 := Time.get_ticks_msec()
	while not client.is_reachable() and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	_check(client.is_reachable(), "mind service handshake completes")
	var m := await _match(WaiLLMController.make(client, "random_legal"), 20.0)
	m.runner.ruleset.set("wake_s", 1.0)
	m.runner.budget.lockstep_timeout_ms = 5000
	await m.runner.run_match()
	_check(_events(m, "decision.timed_out").is_empty(), "the mind service answered every decision")
	# The random baseline cannot guess entity ids, so most of its directives are refused
	# by the behaviour host; what matters is that they arrive well-formed and get judged.
	var directives := m.runner.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type in ["intent.submitted", "intent.rejected"] and e.payload["intent"].get("kind", "") == "directive")
	_check(directives.size() > 0, "directives from the mind service reached the behaviour host")
	var bad := _events(m, "intent.rejected").filter(func(e: WaiEvent) -> bool: return e.payload["reason"].contains("not available") or e.payload["reason"].contains("role "))
	_check(bad.is_empty(), "random intents were all on offer: %s" % [bad.map(func(e: WaiEvent) -> String: return e.payload["reason"])])
	print("pass  mind service drives the body (%d decisions, %d directives)" % [_events(m, "decision.requested").size(), directives.size()])
	m.dispose()
	client.queue_free()
