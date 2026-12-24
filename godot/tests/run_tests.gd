extends SceneTree
## Headless test runner:
##   godot --headless --path godot -s tests/run_tests.gd
## Exits 0 when every test passes. Set WAI_MIND_URL and WAI_MIND_TOKEN to also
## run the end-to-end test against a running mind service.

var _failures: Array[String] = []
var _count := 0
var _runs_dir := ""


func _initialize() -> void:
	_runs_dir = OS.get_environment("WAI_RUNS_DIR")
	if _runs_dir == "":
		_runs_dir = ProjectSettings.globalize_path("user://runs")
	_run_all.call_deferred()


func _run_all() -> void:
	await _test_lockstep_match_and_replay()
	await _test_role_and_rule_rejections()
	await _test_live_deadline_and_late_answers()
	await _test_private_visibility()
	await _test_config_roles_and_powers()
	await _test_game_master_sees_hidden()
	await _test_unreachable_falls_back()
	await _test_unreachable_pauses_world_ai()
	await _test_notes_and_log_detail()
	if OS.get_environment("WAI_MIND_URL") != "":
		await _test_mind_service_end_to_end()
	else:
		print("skip  mind service end-to-end (WAI_MIND_URL not set)")
	print("%d checks, %d failed" % [_count, _failures.size()])
	for f in _failures:
		printerr("FAIL  ", f)
	quit(1 if _failures.size() > 0 else 0)


func _check(cond: bool, what: String) -> void:
	_count += 1
	if not cond:
		_failures.append(what)


func _voter(color: String) -> WaiScriptController:
	return WaiScriptController.make(func(_r: WaiDecisionRequest) -> WaiIntent: return WaiIntent.make("vote", {"color": color}))


func _runner(rounds: int = 3) -> WaiMatchRunner:
	var rules := ColorVoteRules.new()
	rules.rounds = rounds
	var r := WaiMatchRunner.new()
	r.ruleset = rules
	r.seed_value = 42
	root.add_child(r)
	return r


func _count_type(r: WaiMatchRunner, t: String) -> int:
	return r.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type == t).size()


func _test_lockstep_match_and_replay() -> void:
	var r := _runner()
	var voter := WaiRole.make("voter", ["vote"])
	r.add_actor(WaiActor.make("a", voter, _voter("red")))
	r.add_actor(WaiActor.make("b", voter, _voter("red")))
	r.add_actor(WaiActor.make("c", voter, _voter("blue")))
	var path := _runs_dir.path_join("color_vote_lockstep.jsonl")
	_check(r.event_log.open(path) == OK, "log opens at %s" % path)
	var result: Dictionary = await r.run_match()
	_check(result["scores"] == {"a": 3, "b": 3, "c": 0}, "majority voters score every round: %s" % [result])
	_check(r.event_log.events[0].type == "match.started", "first event is match.started")
	_check(r.event_log.events[-1].type == "match.ended", "last event is match.ended")
	var seqs_ok := true
	for i in r.event_log.events.size():
		seqs_ok = seqs_ok and r.event_log.events[i].seq == i
	_check(seqs_ok, "seq is dense and ordered")
	var loaded := WaiEventLog.load_jsonl(path)
	_check(loaded.size() == r.event_log.events.size(), "log file has every event")
	var replayed := WaiReplay.rebuild(ColorVoteRules.new(), loaded)
	_check(replayed.fingerprint() == r.state.fingerprint(), "replaying the log file rebuilds the same state")
	var mid := WaiReplay.rebuild(ColorVoteRules.new(), loaded, loaded[loaded.size() / 2].seq)
	_check(int(mid.data.get("round", -1)) in [1, 2], "replay can stop part-way")
	print("pass  lockstep match, log file, replay (%s)" % path)
	r.queue_free()


func _test_role_and_rule_rejections() -> void:
	var r := _runner(1)
	var voter := WaiRole.make("voter", ["vote"])
	var mute := WaiRole.make("spectator", [])
	r.add_actor(WaiActor.make("ok", voter, _voter("green")))
	r.add_actor(WaiActor.make("cheat", mute, _voter("green")))
	r.add_actor(WaiActor.make("typo", voter, _voter("purple")))
	var result: Dictionary = await r.run_match()
	var rejected := r.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type == "intent.rejected")
	_check(rejected.size() == 2, "two intents rejected, got %d" % rejected.size())
	var reasons := rejected.map(func(e: WaiEvent) -> String: return e.actor + ": " + e.payload["reason"])
	_check(str(reasons).contains("cheat: role spectator may not vote"), "role check runs before rules: %s" % [reasons])
	_check(str(reasons).contains("typo: color must be one of"), "ruleset validation reason logged: %s" % [reasons])
	_check(result["scores"]["ok"] == 1 and result["scores"]["cheat"] == 0, "rejected actors abstain")
	print("pass  role and rule rejections")
	r.queue_free()


func _test_live_deadline_and_late_answers() -> void:
	var r := _runner(2)
	r.time_mode = WaiMatchRunner.TimeMode.LIVE
	(r.ruleset as ColorVoteRules).deadline_ms = 80
	var voter := WaiRole.make("voter", ["vote"])
	r.add_actor(WaiActor.make("fast", voter, _voter("red")))
	r.add_actor(WaiActor.make("silent", voter, WaiScriptController.make(func(_q: WaiDecisionRequest) -> WaiIntent: return null)))
	var late_ctrl := WaiScriptController.make(func(q: WaiDecisionRequest) -> WaiIntent:
		get_root().get_tree().create_timer(0.3).timeout.connect(func() -> void: q.fulfill(WaiIntent.make("vote", {"color": "red"})))
		return null)
	r.add_actor(WaiActor.make("late", voter, late_ctrl))
	var t0 := Time.get_ticks_msec()
	var result: Dictionary = await r.run_match()
	var took := Time.get_ticks_msec() - t0
	_check(_count_type(r, "decision.timed_out") == 4, "silent and late actors time out each round")
	_check(result["scores"] == {"fast": 2, "silent": 0, "late": 0}, "late answers are ignored: %s" % [result])
	_check(took < 1000, "live match does not wait for slow actors (%d ms)" % took)
	print("pass  live deadlines, fallbacks, late answers dropped (%d ms)" % took)
	r.queue_free()


func _test_private_visibility() -> void:
	var r := _runner(1)
	var voter := WaiRole.make("voter", ["vote"])
	var a := WaiActor.make("a", voter, _voter("red"))
	var b := WaiActor.make("b", voter, _voter("blue"))
	r.add_actor(a)
	r.add_actor(b)
	await r.run_match()
	var a_sees_b_intent := a.seen.any(func(e: WaiEvent) -> bool: return e.type == "intent.submitted" and e.actor == "b")
	var a_sees_result := a.seen.any(func(e: WaiEvent) -> bool: return e.type == "color_vote.round_resolved")
	_check(not a_sees_b_intent, "actors do not perceive others' private intents")
	_check(a_sees_result, "actors perceive public results")
	print("pass  perception respects visibility")
	r.queue_free()


class PowerRules extends ColorVoteRules:
	func available_actions(actor_id: String, state: WaiWorldState) -> Array[Dictionary]:
		var out := super.available_actions(actor_id, state)
		out.append({"name": "set_rounds", "description": "Change the number of rounds.", "power": "rules",
			"args": {"type": "object", "properties": {"rounds": {"type": "integer"}}}})
		return out

	func validate(actor_id: String, intent: WaiIntent, state: WaiWorldState) -> String:
		return "" if intent.action == "set_rounds" else super.validate(actor_id, intent, state)

	func resolve(intents: Dictionary, state: WaiWorldState, rng: RandomNumberGenerator) -> Array[WaiEvent]:
		var votes := {}
		for id in intents:
			if intents[id].action == "vote":
				votes[id] = intents[id]
		return super.resolve(votes, state, rng)


## Answers only while reachable; a decision asked while unreachable is answered
## the moment it comes back.
class FlakyController extends WaiController:
	var reachable := false
	var pending: WaiDecisionRequest

	func is_reachable() -> bool:
		return reachable

	func decide(request: WaiDecisionRequest) -> void:
		if reachable:
			request.fulfill(WaiIntent.make("vote", {"color": "red"}))
		else:
			pending = request

	func come_back() -> void:
		reachable = true
		if pending:
			pending.fulfill(WaiIntent.make("vote", {"color": "red"}))
			pending = null


func _config(extra: Dictionary = {}) -> WaiMatchConfig:
	var d := {
		"roles": {
			"player": {"actions": ["vote", "set_rounds"], "power": "none"},
			"world": {"actions": ["vote", "set_rounds"], "power": "rules"},
			"gm_omniscient": {"actions": ["vote"], "sees_all": true},
		},
	}
	d.merge(extra, true)
	return WaiMatchConfig.from_dict(d)


func _test_config_roles_and_powers() -> void:
	var cfg := _config({"time": {"mode": "live"}, "seed": 7})
	var r := _runner(1)
	r.ruleset = PowerRules.new()
	(r.ruleset as ColorVoteRules).rounds = 1
	r.configure(cfg)
	_check(r.time_mode == WaiMatchRunner.TimeMode.LIVE and r.seed_value == 7, "config sets time mode and seed")
	var file_cfg := WaiMatchConfig.load_json("res://games/color_vote/match_config.json")
	_check(file_cfg.roles["referee"].sees_all and file_cfg.roles["referee"].power == WaiRole.Power.RULES, "config loads from a JSON file")
	var tweak := WaiScriptController.make(func(_q: WaiDecisionRequest) -> WaiIntent: return WaiIntent.make("set_rounds", {"rounds": 9}))
	r.add_actor(WaiActor.make("creature", cfg.roles["player"], tweak))
	r.add_actor(WaiActor.make("god", cfg.roles["world"], WaiScriptController.make(func(_q: WaiDecisionRequest) -> WaiIntent: return WaiIntent.make("set_rounds", {"rounds": 9}))))
	await r.run_match()
	var rej := r.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type == "intent.rejected")
	_check(rej.size() == 1 and rej[0].actor == "creature" and str(rej[0].payload["reason"]).contains("lacks rules power"),
		"a creature cannot use a rules-power action even if its role lists it: %s" % [rej.map(func(e: WaiEvent) -> String: return e.payload["reason"])])
	var god_ok := r.event_log.events.any(func(e: WaiEvent) -> bool: return e.type == "intent.submitted" and e.actor == "god" and e.payload["source"] == "controller")
	_check(god_ok, "a world role with rules power can")
	print("pass  config, roles and the power gate")
	r.queue_free()


func _test_game_master_sees_hidden() -> void:
	var cfg := _config()
	var r := _runner(1)
	var gm := WaiActor.make("gm", cfg.roles["gm_omniscient"], _voter("blue"))
	var p := WaiActor.make("p", cfg.roles["player"], _voter("red"))
	var q := WaiActor.make("q", cfg.roles["player"], _voter("red"))
	r.add_actor(gm)
	r.add_actor(p)
	r.add_actor(q)
	await r.run_match()
	var gm_sees := gm.seen.any(func(e: WaiEvent) -> bool: return e.type == "intent.submitted" and e.actor == "p")
	var p_sees := p.seen.any(func(e: WaiEvent) -> bool: return e.type == "intent.submitted" and e.actor == "q")
	_check(gm_sees and not p_sees, "sees_all lets a game master read private events; players still cannot")
	print("pass  game master hidden-information switch")
	r.queue_free()


func _test_unreachable_falls_back() -> void:
	var r := _runner(2)
	r.configure(_config({"time": {"mode": "live", "decision_deadline_ms": 2000}, "reachability": {"on_unreachable": "fallback"}}))
	var flaky := FlakyController.new()
	r.add_actor(WaiActor.make("ok", WaiRole.make("voter", ["vote"]), _voter("red")))
	r.add_actor(WaiActor.make("gone", WaiRole.make("voter", ["vote"]), flaky))
	var t0 := Time.get_ticks_msec()
	var result: Dictionary = await r.run_match()
	var took := Time.get_ticks_msec() - t0
	_check(_count_type(r, "actor.unreachable") == 1, "losing a mind is logged once")
	_check(took < 1000, "the match does not wait out deadlines for an unreachable mind (%d ms)" % took)
	_check(result["scores"]["gone"] == 0, "an unreachable actor falls back (abstains)")
	print("pass  unreachable mind falls back at once (%d ms)" % took)
	r.queue_free()


func _test_unreachable_pauses_world_ai() -> void:
	var r := _runner(1)
	r.configure(_config({"reachability": {"on_unreachable": "pause"}}))
	var flaky := FlakyController.new()
	r.add_actor(WaiActor.make("ok", WaiRole.make("voter", ["vote"]), _voter("red")))
	r.add_actor(WaiActor.make("god", WaiRole.make("voter", ["vote"]), flaky))
	get_root().get_tree().create_timer(0.3).timeout.connect(flaky.come_back)
	var t0 := Time.get_ticks_msec()
	var result: Dictionary = await r.run_match()
	var took := Time.get_ticks_msec() - t0
	_check(_count_type(r, "actor.unreachable") == 1 and _count_type(r, "actor.reachable") == 1, "loss and return are both logged")
	_check(result["scores"]["god"] == 1, "in pause mode the world waits for its AI and uses its answer")
	_check(took >= 250, "the match held still while the AI was away (%d ms)" % took)
	print("pass  pause mode waits for a world AI to come back (%d ms)" % took)
	r.queue_free()


func _test_notes_and_log_detail() -> void:
	var r := _runner(1)
	r.configure(_config({"log": {"detail": "acted"}}))
	var noter := WaiScriptController.make(func(_q: WaiDecisionRequest) -> WaiIntent:
		var i := WaiIntent.make("vote", {"color": "red"})
		i.note = "b always votes blue"
		return i)
	var a := WaiActor.make("a", WaiRole.make("voter", ["vote"]), noter)
	var b := WaiActor.make("b", WaiRole.make("voter", ["vote"]), _voter("blue"))
	r.add_actor(a)
	r.add_actor(b)
	var path := _runs_dir.path_join("color_vote_notes.jsonl")
	r.event_log.open(path)
	await r.run_match()
	_check(a.seen.any(func(e: WaiEvent) -> bool: return e.type == "mind.note"), "the author perceives its own note")
	_check(not b.seen.any(func(e: WaiEvent) -> bool: return e.type == "mind.note"), "notes are private")
	var file_types := WaiEventLog.load_jsonl(path).map(func(e: WaiEvent) -> String: return e.type)
	_check("mind.note" in file_types and not "decision.requested" in file_types, "acted detail keeps notes and intents, drops unacted requests: %s" % [file_types])
	print("pass  private notes in the log; acted log detail")
	r.queue_free()


func _test_mind_service_end_to_end() -> void:
	var client := WaiMindClient.new()
	root.add_child(client)
	var err := client.connect_to_service(OS.get_environment("WAI_MIND_URL"), OS.get_environment("WAI_MIND_TOKEN"), "e2e")
	_check(err == OK, "connect to mind service")
	var t0 := Time.get_ticks_msec()
	while not client.is_reachable() and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	_check(client.is_reachable(), "mind service handshake completes")
	var r := _runner(3)
	var voter := WaiRole.make("voter", ["vote"])
	for id in ["m1", "m2", "m3"]:
		r.add_actor(WaiActor.make(id, voter, WaiLLMController.make(client, "random_legal")))
	r.budget.lockstep_timeout_ms = 5000
	var result: Dictionary = await r.run_match()
	_check(_count_type(r, "decision.timed_out") == 0, "mind service answered every decision")
	_check(_count_type(r, "intent.rejected") == 0, "mind service intents were all legal")
	var subs := r.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type == "intent.submitted" and e.payload["source"] == "controller")
	_check(subs.size() == 9, "9 intents came from the mind service, got %d" % subs.size())
	_check(client.is_reachable(), "heartbeat keeps the mind service marked reachable")
	_check(_count_type(r, "actor.unreachable") == 0, "no reachability drops during a healthy run")
	var wait0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - wait0 < 2500:  # span several heartbeats
		await process_frame
	_check(client.is_reachable(), "still reachable after 2.5 s of heartbeats")
	print("pass  mind service end-to-end: %s" % [result])
	r.queue_free()
	client.queue_free()
