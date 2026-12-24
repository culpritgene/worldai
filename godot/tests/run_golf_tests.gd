extends SceneTree
## Headless tests for the golf game:
##   godot --headless --path godot -s tests/run_golf_tests.gd
## With WAI_MIND_URL and WAI_MIND_TOKEN set, also plays a match through the mind service.

var _failures: Array[String] = []
var _count := 0


func _initialize() -> void:
	_run_all.call_deferred()


func _run_all() -> void:
	_test_clubs()
	_test_law_sandbox()
	_test_laws_change_flight()
	await _test_scripted_match()
	await _test_world_changes_are_judged()
	await _test_world_may_not_sleep()
	await _test_world_power_limits_its_changes()
	await _test_guard_covers_a_lost_world()
	if OS.get_environment("WAI_MIND_URL") != "":
		await _test_mind_service()
	print("%d checks, %d failed" % [_count, _failures.size()])
	for f in _failures:
		printerr("FAIL  ", f)
	quit(1 if _failures.size() > 0 else 0)


func _check(cond: bool, what: String) -> void:
	_count += 1
	if not cond:
		_failures.append(what)


func _config(changes: Dictionary = {}) -> Dictionary:
	var c := GolfMatch.load_config()
	c["time"]["mode"] = "lockstep"
	for a: Dictionary in c["actors"]:
		a["controller"] = "script"
	c["game"].merge(changes, true)
	return c


func _events(m: GolfMatch, type: String) -> Array[WaiEvent]:
	return m.runner.event_log.events.filter(func(e: WaiEvent) -> bool: return e.type == type)


func _test_clubs() -> void:
	var chart := GolfPhysics.club_chart(GolfPhysics.NORMAL)
	print("      clubs: ", chart)
	var last := 1000.0
	for c in GolfPhysics.CLUB_NAMES:
		_check(chart[c]["total"] < last, "%s goes less far than the club before it" % c)
		last = chart[c]["total"]
	_check(chart["driver"]["total"] > 180 and chart["driver"]["total"] < 280, "driver distance is believable")
	var moon := GolfPhysics.club_chart({"gravity": 0.3, "bounce": 1.0, "grip": 1.0, "club_power": 1.0})
	_check(moon["wedge"]["total"] > chart["wedge"]["total"] * 1.5, "low gravity makes shots longer")
	print("pass  clubs")


func _law(trigger: String, when: String, sets: Dictionary, name: String = "L") -> Dictionary:
	return {"op": "write_law", "name": name, "tells_players": "test", "trigger": trigger, "when": when, "set": sets}


func _test_law_sandbox() -> void:
	for ok: Dictionary in [
		_law("bounce", "surface == 'sand'", {"v_up": "12"}),
		_law("tick", "", {"v_right": "v_right + sin(t * 3) * 0.2"}),
		_law("rest", "dist < 10 and not surface == \"green\"", {"penalty": "1 if behind < 0 else -1"}),
		_law("tick", "dist < 8", {"v_along": "v_along + (cup_along - along) / max(dist, 1e-3) * 0.1"}),
	]:
		_check(GolfRuleCode.problem(ok) == "", "good law refused: %s %s" % [ok, GolfRuleCode.problem(ok)])
	for src: String in ["OS.execute('ls')", "load('x')", "str_to_var('1')", "Engine", "self", "get_script()", "v_up.x", "[1, 2]",
			"surface.length()", "'a\\n'", "$Node", "x = 3", "v_up +", "\"res://x\"", "bytes_to_var(1)", "sqrt", "speed(1)", "1.0 .x", "'on'"]:
		_check(GolfRuleCode.problem(_law("tick", "", {"v_up": src})) != "", "bad source allowed: %s" % src)
	_check(GolfRuleCode.problem(_law("tick", "", {"penalty": "1"})) != "", "tick may not set a penalty")
	_check(GolfRuleCode.problem(_law("never", "", {"v_up": "1"})) != "", "unknown trigger")
	print("pass  laws can only do sums")


func _flat() -> GolfCourse:
	return GolfCourse.build({"length": 200.0, "cup": [200.0, 0.0], "green": [200.0, 0.0], "green_radius": 10.0, "green_tilt": 0.0,
		"fairway": [[0.0, 0.0], [200.0, 0.0]], "fairway_half_width": 50.0, "land_seed": 1, "relief": 0.0, "features": []})


func _env(laws: Array = []) -> Dictionary:
	return {"wind": [0.0, 0.0], "physics": GolfPhysics.NORMAL, "laws": laws, "cup_radius": 0.4, "facts": {}}


func _test_laws_change_flight() -> void:
	var shot := {"club": "iron8", "aim_deg": 0.0, "power": 0.7}
	var plain := GolfPhysics.fly(_flat(), Vector2.ZERO, shot, _env())
	_check(plain["outcome"] == "rest" and absf(plain["end"][1]) < 0.5, "a straight shot stays straight: %s" % [plain["end"]])
	var curved := GolfPhysics.fly(_flat(), Vector2.ZERO, shot, _env([_law("tick", "height > 1", {"v_right": "v_right + 0.2"})]))
	_check(curved["end"][1] > 5.0 and curved["laws_fired"] == ["L"], "a law bends the flight")
	var moved := GolfPhysics.fly(_flat(), Vector2.ZERO, shot, _env([_law("rest", "", {"along": "along - 10", "penalty": "9"})]))
	_check(absf(moved["end"][0] - (plain["end"][0] - 10.0)) < 0.1 and moved["penalty"] == 2, "a law moves the ball at rest, penalty is capped")
	var home := GolfPhysics.fly(_flat(), Vector2.ZERO, shot, _env([_law("rest", "", {"along": "cup_along", "right": "cup_right"})]))
	_check(home["outcome"] == "holed", "a law that rolls the ball into the cup holes it")
	var broken := GolfPhysics.fly(_flat(), Vector2.ZERO, shot, _env([_law("tick", "", {"v_up": "1 / (height * 0)"})]))
	_check(broken["laws_broken"] == ["L"] and broken["outcome"] == "rest", "a failing law is dropped and the flight goes on")
	var putt := GolfPhysics.fly(_flat(), Vector2(194.0, 0.0), {"club": "putter", "aim_deg": 0.0, "power": 7.0 / GolfPhysics.club_chart(GolfPhysics.NORMAL)["putter"]["total"]}, _env())
	_check(putt["outcome"] == "holed", "a good putt drops: %s" % [putt["end"]])
	print("pass  laws change flight; putts drop")


func _test_scripted_match() -> void:
	var m := GolfMatch.build(root, _config())
	var path := OS.get_environment("WAI_RUNS_DIR")
	path = (path if path != "" else OS.get_user_data_dir()) + "/golf_scripted.jsonl"
	m.runner.event_log.open(path)
	var t0 := Time.get_ticks_msec()
	var result: Dictionary = await m.runner.run_match()
	_check(result["card"].size() == 3 and not result["winners"].is_empty(), "three holes and a winner: %s" % [result])
	_check(_events(m, "intent.rejected").is_empty(), "no scripted intent was rejected")
	_check(_events(m, "golf.change_refused").is_empty(), "no scripted change was refused: %s" % [_events(m, "golf.change_refused").map(func(e: WaiEvent) -> Dictionary: return e.payload)])
	_check(result["totals"].values().all(func(n: Variant) -> bool: return int(n) < 24), "scripted golfers hole out in reasonable time: %s" % [result["totals"]])
	var back := WaiEventLog.load_jsonl(path)
	var rebuilt := WaiReplay.rebuild(GolfRules.new(), back)
	_check(rebuilt.fingerprint() == m.runner.state.fingerprint(), "the log file alone rebuilds the match")
	print("pass  scripted match %s in %d ms, log %d KB" % [result["card"], Time.get_ticks_msec() - t0, FileAccess.get_file_as_bytes(path).size() / 1024])
	m.dispose()


## Let the world play one list of changes on its first turn, then stop there.
func _world_turn(changes: Array, power: String = "code") -> GolfMatch:
	var c := _config({"holes": 1, "changes_per_turn": 20, "quiet_rounds_allowed": 99})
	c["roles"]["world"]["power"] = power
	var m := GolfMatch.build(root, c)
	var first := [true]
	(m.runner.actors["world"] as WaiActor).set_controller(WaiScriptController.make(func(_r: WaiDecisionRequest) -> WaiIntent:
		if first[0]:
			first[0] = false
			return WaiIntent.make("shape_world", {"changes": changes})
		return WaiIntent.make("watch")))
	await m.runner.run_match()
	return m


func _test_world_changes_are_judged() -> void:
	var m := await _world_turn([
		{"op": "raise", "along": 60, "right": 0, "radius": 20, "height": 500},
		{"op": "paint", "surface": "water", "along": 150, "right": 0, "radius": 10},
		{"op": "paint", "surface": "lava", "along": 50, "right": 0, "radius": 10},
		{"op": "place", "object": "wall", "along": 2, "right": 0, "size": 20},
		{"op": "move_cup", "along": 155, "right": 5},
		{"op": "move_cup", "along": 10, "right": 5},
		{"op": "rule", "rule": "cup_radius", "value": 1.5},
		{"op": "physics", "what": "gravity", "value": 0.01},
		_law("bounce", "", {"v_up": "v_up * 1.1"}, "Springy"),
		_law("bounce", "", {"v_up": "OS.get_name()"}, "Escape"),
		{"op": "raise", "along": "far", "right": 0, "radius": 20, "height": 5},
		"nonsense", {"op": "explode"}, {"op": "remove", "id": -1}, {"op": "remove", "id": 77},
	])
	var s := m.runner.state.data
	var refused := _events(m, "golf.change_refused").map(func(e: WaiEvent) -> String: return e.payload["reason"])
	_check(refused.size() == 9, "nine bad changes refused, got %d: %s" % [refused.size(), refused])
	var made := _events(m, "golf.changed").map(func(e: WaiEvent) -> Dictionary: return e.payload["change"])
	_check(made.size() == 6, "six good changes made: %s" % [made.map(func(c: Dictionary) -> String: return c["op"])])
	_check(made[0]["height"] == 14.0, "height was brought into range")
	_check(s["rules"]["cup_radius"] == 1.5 and s["physics"]["gravity"] == 0.25 and s["laws"].size() == 1, "rules, physics and laws took effect")
	_check(_events(m, "golf.change_refused").all(func(e: WaiEvent) -> bool: return e.is_visible_to("birdie")), "golfers hear what was refused")
	print("pass  the world's changes are judged one by one")
	m.dispose()


func _test_world_may_not_sleep() -> void:
	var m := GolfMatch.build(root, _config({"holes": 1}))
	var offers: Array = []
	(m.runner.actors["world"] as WaiActor).set_controller(WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		offers.append("watch" in r.action_names())
		return WaiIntent.make("watch") if offers[-1] else WaiIntent.make("shape_world", {"changes": [{"op": "wind", "speed": 1, "toward_deg": 0}]})))
	for g: String in ["you", "birdie"]:  # tap along, so the hole lasts
		(m.runner.actors[g] as WaiActor).set_controller(WaiScriptController.make(func(_r: WaiDecisionRequest) -> WaiIntent:
			return WaiIntent.make("swing", {"club": "wedge", "aim_deg": 0, "power": 0.05})))
	await m.runner.run_match()
	_check(offers.slice(0, 5) == [false, true, false, true, false], "watching is offered only after a change: %s" % [offers])
	print("pass  the world may rest one round, not two")
	m.dispose()


func _test_world_power_limits_its_changes() -> void:
	var tries := [{"op": "wind", "speed": 5, "toward_deg": 0}, {"op": "rule", "rule": "water_penalty", "value": 2}, _law("bounce", "", {"v_up": "3"})]
	var expected := {"none": 1, "rules": 2, "code": 3}
	for power: String in expected:
		var m := await _world_turn(tries, power)
		_check(_events(m, "golf.changed").size() == expected[power], "power %s allows %d of the three changes" % [power, expected[power]])
		m.dispose()
	print("pass  the role's power decides what the world may change")


func _test_guard_covers_a_lost_world() -> void:
	var m := GolfMatch.build(root, _config({"holes": 1, "quiet_rounds_allowed": 99}))
	var calls := [1]  # hangs in round one, answers from round two
	var flaky := WaiController.new()
	var script := GolfScriptPolicy.world(m.runner)
	flaky.set_script(_flaky_script())
	flaky.set("calls", calls)
	var guard := WaiGuardedController.make(self, flaky, script, WaiGuardedController.Policy.STAND_IN, 0.2)
	guard.availability_changed.connect(m._on_availability)
	(m.runner.actors["world"] as WaiActor).set_controller(guard)
	await m.runner.run_match()
	var lost := _events(m, "actor.unreachable")
	_check(lost.size() >= 1 and lost[0].payload["meanwhile"] == "standing_in", "losing the world is announced")
	_check(_events(m, "actor.reachable").size() >= 1, "its return is announced")
	_check(_events(m, "decision.timed_out").is_empty(), "no turn of the world went unanswered")
	m.dispose()

	m = GolfMatch.build(root, _config({"holes": 1, "quiet_rounds_allowed": 99}))
	calls = [0]
	flaky = WaiController.new()
	flaky.set_script(_flaky_script())
	flaky.set("calls", calls)
	guard = WaiGuardedController.make(self, flaky, script, WaiGuardedController.Policy.HOLD, 0.2)
	guard.retry_s = 0.05
	guard.availability_changed.connect(m._on_availability)
	(m.runner.actors["world"] as WaiActor).set_controller(guard)
	await m.runner.run_match()
	_check(_events(m, "actor.unreachable")[0].payload["meanwhile"] == "holding", "the match holds for the world")
	_check(_events(m, "golf.changed").is_empty(), "nobody stood in while holding")
	print("pass  a lost world is covered, or waited for")
	m.dispose()


## Fails, hangs, then answers "watch" from the third call on.
func _flaky_script() -> GDScript:
	var g := GDScript.new()
	g.source_code = """extends WaiController
var calls: Array
func decide(r: WaiDecisionRequest) -> void:
	calls[0] += 1
	if calls[0] == 1:
		r.fail("signed out")
	elif calls[0] > 2:
		r.fulfill(WaiIntent.make("watch"))
"""
	g.reload()
	return g


func _test_mind_service() -> void:
	var c := _config({"holes": 1})
	var mind := OS.get_environment("WAI_GOLF_TEST_MIND")
	for a: Dictionary in c["actors"]:
		if a["id"] != "you":
			a["controller"] = "llm"
			a["mind"] = mind if mind != "" else "random_legal"
	var m := GolfMatch.build(root, c, OS.get_environment("WAI_MIND_URL"), OS.get_environment("WAI_MIND_TOKEN"))
	await m.client.connected
	var health: Array = []
	m.client.health.connect(func(id: String, _deep: bool, ok: bool, detail: String) -> void: health.append([id, ok, detail]))
	m.client.check_health("world", c["actors"][2]["mind"], true)
	await m.runner.run_match()
	_check(health.size() == 1 and health[0][1], "health check answered: %s" % [health])
	_check(_events(m, "actor.unreachable").is_empty(), "minds answered every turn: %s" % [_events(m, "actor.unreachable").map(func(e: WaiEvent) -> Dictionary: return e.payload)])
	_check(_events(m, "golf.hole_ended").size() == 1, "the hole was finished")
	print("pass  a hole through the mind service: %s" % [m.rules.result(m.runner.state)])
	m.dispose()
