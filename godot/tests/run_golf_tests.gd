extends SceneTree
## Headless tests for the golf game:
##   godot --headless --fixed-fps 60 --path godot -s tests/run_golf_tests.gd
## With WAI_MIND_URL and WAI_MIND_TOKEN set, also plays a match through the mind service.
## WAI_TEST=turns runs only the tests with that in their name.

var _failures: Array[String] = []
var _count := 0


func _initialize() -> void:
	_run_all.call_deferred()


func _run_all() -> void:
	var tests: Array[Callable] = [
		_test_clubs, _test_law_sandbox, _test_laws_change_flight, _test_scripted_match, _test_every_ball_can_be_reached,
		_test_turns_and_company, _test_world_changes_are_judged, _test_world_acts_between_holes_only,
		_test_idle_minds_do_not_stall_the_match, _test_world_power_limits_its_changes, _test_guard_covers_a_lost_world,
		_test_free_moves, _test_going_on_alone_has_a_limit, _test_a_ball_that_comes_back,
	]
	var only := OS.get_environment("WAI_TEST")
	for t in tests:
		if only == "" or only in t.get_method():
			await t.call()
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
	return GolfCourse.flat(200.0, 10.0)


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


## Everyone walks fast, so tests stay short.
func _build(changes: Dictionary = {}, power: String = "code") -> GolfMatch:
	var c := _config(changes)
	c["roles"]["world"]["power"] = power
	var m := GolfMatch.build(root, c)
	for b: GolfBody in m.places.bodies.values():
		b.max_speed = 25.0
	return m


func _until(m: GolfMatch, done: Callable, what: String, seconds: float = 400.0) -> void:
	while not done.call():
		if m.runner.sim_time > seconds or m.runner.state.data.get("over", false):
			_check(done.call(), "waited in vain for: " + what)
			return
		await physics_frame


## A golfer who plays by hand from the test, like the person at the keyboard.
func _by_hand(m: GolfMatch) -> void:
	(m.runner.actors["player"] as WaiActor).set_controller(null)
	m.rules.ai_golfers.remove_at(m.rules.ai_golfers.find("player"))
	m.human = "player"


func _test_scripted_match() -> void:
	var m := _build({"holes": 9})
	var path := OS.get_environment("WAI_RUNS_DIR")
	path = (path if path != "" else OS.get_user_data_dir()) + "/golf_scripted.jsonl"
	m.runner.event_log.open(path)
	var t0 := Time.get_ticks_msec()
	var swung_away: Array = []
	m.runner.event_committed.connect(func(e: WaiEvent) -> void:
		if e.type == "golf.shot":
			var from := Vector2(e.payload["from"][0], e.payload["from"][1])
			if m.places.bodies[e.actor].at().distance_to(from) > GolfRules.BALL_REACH:
				swung_away.append(e.payload["from"]))
	m.runner.run_match()
	while not m.runner.state.data.get("over", false) and m.runner.sim_time < 2400.0:
		await physics_frame
	await physics_frame
	var result := m.rules.result(m.runner.state)
	_check(result["card"].size() == 9 and not result["winners"].is_empty(), "nine holes and a winner: %s" % [result])
	_check(_events(m, "intent.rejected").is_empty(), "no scripted intent was rejected: %s" % [_events(m, "intent.rejected").map(func(e: WaiEvent) -> Dictionary: return e.payload)])
	_check(_events(m, "behavior.failed").is_empty(), "every walk arrived: %s" % [_events(m, "behavior.failed").map(func(e: WaiEvent) -> Dictionary: return e.payload)])
	_check(swung_away.is_empty(), "nobody hits a ball from afar")
	_check(_events(m, "golf.change_refused").is_empty(), "no scripted change was refused: %s" % [_events(m, "golf.change_refused").map(func(e: WaiEvent) -> Dictionary: return e.payload)])
	_check(result["totals"].values().all(func(n: Variant) -> bool: return int(n) < 60), "scripted golfers hole out in reasonable time: %s" % [result["totals"]])
	_check(_events(m, "golf.changed").size() == 3, "the scripted World leaves most holes alone")
	var back := WaiEventLog.load_jsonl(path)
	var rebuilt := WaiReplay.rebuild(GolfRules.new(), back)
	_check(rebuilt.fingerprint() == m.runner.state.fingerprint(), "the log file alone rebuilds the match")
	print("pass  scripted match %s, %d s of play in %d ms, log %d KB" % [result["totals"], m.runner.sim_time, Time.get_ticks_msec() - t0, FileAccess.get_file_as_bytes(path).size() / 1024])
	m.dispose()


func _test_every_ball_can_be_reached() -> void:
	var m := _build()
	m.runner.run_match()
	await _until(m, func() -> bool: return not m.runner.state.data.is_empty(), "set-up")
	var c := m.places.course
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var stuck: Array = []
	for i in 150:
		var a := Vector2(rng.randf_range(c.low.x + 5, c.high.x - 5), rng.randf_range(c.low.y + 5, c.high.y - 5))
		if not c.walkable(a):
			continue
		var p := m.places.path(c.on_ground(c.tee), c.on_ground(a))
		if GolfCourse.to_map(p[-1]).distance_to(a) > 0.1:
			stuck.append(a)
	_check(stuck.is_empty(), "every open spot can be walked to: %s" % [stuck])
	print("pass  every spot on the course can be walked to")
	m.dispose()


func _test_turns_and_company() -> void:
	var m := _build({"holes": 2})
	_by_hand(m)
	m.runner.run_match()
	var data := func() -> Dictionary: return m.runner.state.data
	await _until(m, func() -> bool: return data.call().get("phase") == "play", "the first hole")
	_check(m.act("swing", {"club": "wedge", "aim_deg": 0.0, "power": 0.5}) == "you must stand at your ball", "a swing needs the golfer at the ball")
	var you: GolfBody = m.places.bodies["player"]
	var birdie: GolfBody = m.places.bodies["birdie"]
	_check(m.rules.turn(m.runner.state) == "player", "the first golfer has the first tee")
	_check(m.act("shape_world", {"changes": []}) != "", "a golfer cannot shape the world")
	_check(m.act("concede") != "", "no putt to concede yet")
	_check(m.act("gesture", {"gesture": "high_five"}) == "" or you.at().distance_to(birdie.at()) > 3.5, "a high five needs company")
	await _until(m, func() -> bool: return (m.runner.actors["birdie"] as WaiActor).behaviors.running() == "play_shot", "Birdie heads for the ball")
	_check(m.act("gesture", {"gesture": "wave"}) == "", "waving is allowed")
	await _until(m, func() -> bool: return _events(m, "golf.gestured").any(func(e: WaiEvent) -> bool: return e.actor == "birdie"), "Birdie waves back", 20.0)
	you.address(GolfRules.ball_at(m.runner.state, "player"), 0.0)
	_check(m.act("swing", {"club": "wedge", "aim_deg": 0.0, "power": 0.3}) == "", "you may play on your turn")
	_check(m.act("swing", {"club": "wedge", "aim_deg": 0.0, "power": 0.3}) == "not your turn", "one ball at a time")
	await _until(m, func() -> bool: return _events(m, "golf.shot").size() >= 2, "Birdie's tee shot")
	_check(_events(m, "golf.shot")[1].actor == "birdie", "Birdie plays after you")
	await _until(m, func() -> bool: return m.rules.turn(m.runner.state) == "player" and _events(m, "golf.ball_at_rest").size() >= 2, "your turn: you are further away")
	# Put Birdie's ball by the cup and give the putt away.
	var cup := m.places.course.cup
	data.call()["balls"]["birdie"]["at"] = [cup.x + 1.0, cup.y]
	var before: int = data.call()["balls"]["birdie"]["strokes"]
	_check(m.act("concede") == "", "a short putt can be conceded")
	_check(data.call()["balls"]["birdie"]["done"] and data.call()["balls"]["birdie"]["strokes"] == before + 1, "it counts as one stroke")
	print("pass  turns, gestures and conceded putts")
	m.dispose()


## A match whose World makes these changes in the first break; returns once it did.
func _world_break(changes: Array, power: String = "code") -> GolfMatch:
	var m := _build({"holes": 2, "changes_per_break": 20}, power)
	(m.runner.actors["world"] as WaiActor).set_controller(WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		return WaiIntent.make("shape_world", {"changes": changes}) if "shape_world" in r.action_names() else WaiIntent.make("watch")))
	m.runner.run_match()
	await _until(m, func() -> bool: return _events(m, "golf.world_acted").size() >= 2, "the World's break")
	return m


func _test_world_changes_are_judged() -> void:
	var m := await _world_break([
		{"op": "raise", "along": 60, "right": 0, "radius": 20, "height": 500},
		{"op": "paint", "surface": "water", "along": 178, "right": 0, "radius": 10},
		{"op": "paint", "surface": "lava", "along": 50, "right": 0, "radius": 10},
		{"op": "place", "object": "wall", "along": 2, "right": 0, "size": 20},
		{"op": "move_cup", "along": 184, "right": 5},
		{"op": "move_cup", "along": 10, "right": 5},
		{"op": "rule", "rule": "cup_radius", "value": 1.5},
		{"op": "physics", "what": "gravity", "value": 0.01},
		_law("bounce", "", {"v_up": "v_up * 1.1"}, "Springy"),
		_law("bounce", "", {"v_up": "OS.get_name()"}, "Escape"),
		{"op": "raise", "along": "far", "right": 0, "radius": 20, "height": 5},
		"nonsense", {"op": "explode"}, {"op": "remove", "id": -1}, {"op": "remove", "id": 9999},
	])
	var s := m.runner.state.data
	var refused := _events(m, "golf.change_refused").map(func(e: WaiEvent) -> String: return e.payload["reason"])
	_check(refused.size() == 9, "nine bad changes refused, got %d: %s" % [refused.size(), refused])
	var made := _events(m, "golf.changed").map(func(e: WaiEvent) -> Dictionary: return e.payload["change"])
	_check(made.size() == 6, "six good changes made: %s" % [made.map(func(c: Dictionary) -> String: return c["op"])])
	_check(made[0]["height"] == 14.0, "height was brought into range")
	var hill := m.places.course.to_hole(Vector2(made[0]["along"], made[0]["right"]))
	_check(hill.distance_to(Vector2(60, 0)) < 0.2, "the hill is where the next hole's own frame says: %s" % hill)
	_check(s["rules"]["cup_radius"] == 1.5 and s["physics"]["gravity"] == 0.25 and s["laws"].size() == 1, "rules, physics and laws took effect")
	_check(_events(m, "golf.change_refused").all(func(e: WaiEvent) -> bool: return e.is_visible_to("birdie")), "golfers hear what was refused")
	await _until(m, func() -> bool: return s["over"], "the hole with changes")
	_check(s["rules"] == GolfRules.normal_rules() and s["laws"].is_empty() and s["layout"]["features"].any(func(f: Dictionary) -> bool: return f["op"] == "raise"), "rules last one hole, land stays")
	print("pass  the world's changes are judged one by one")
	m.dispose()


func _test_world_acts_between_holes_only() -> void:
	var m := _build({"holes": 3})
	var offers: Array = []
	(m.runner.actors["world"] as WaiActor).set_controller(WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		offers.append([m.runner.state.data["phase"], "shape_world" in r.action_names()])
		return WaiIntent.make("watch")))
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.state.data.get("phase") == "play", "play")
	_check(m.runner.submit(WaiIntent.make("shape_world", {"changes": []}), "world", "test") != "", "nothing changes while a hole is played")
	await _until(m, func() -> bool: return m.runner.state.data["over"], "the end", 900.0)
	_check(offers == [["break", false], ["break", true], ["break", true]], "asked once per break, not before the first hole: %s" % [offers])
	_check(_events(m, "golf.changed").is_empty() and m.runner.state.data["quiet_holes"] == 3, "it may leave everything alone")
	print("pass  the world acts between holes only, and may do nothing")
	m.dispose()


func _test_world_power_limits_its_changes() -> void:
	var tries := [{"op": "wind", "speed": 5, "toward_deg": 0}, {"op": "rule", "rule": "water_penalty", "value": 2}, _law("bounce", "", {"v_up": "3"})]
	var expected := {"none": 1, "rules": 2, "code": 3}
	for power: String in expected:
		var m := await _world_break(tries, power)
		_check(_events(m, "golf.changed").size() == expected[power], "power %s allows %d of the three changes" % [power, expected[power]])
		m.dispose()
	print("pass  the role's power decides what the world may change")


## Minds that only chat, or answer nonsense, must not stop the match.
func _test_idle_minds_do_not_stall_the_match() -> void:
	var m := _build({"holes": 1})
	for id: String in ["birdie", "world"]:
		(m.runner.actors[id] as WaiActor).set_controller(WaiScriptController.make(func(_r: WaiDecisionRequest) -> WaiIntent:
			return WaiIntent.make("talk", {}, "Lovely day.") if id == "birdie" else WaiIntent.make("explode")))
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.state.data.get("over", false), "a match with idle minds")
	_check(_events(m, "golf.hole_ended").size() == 1, "the hole was finished without their help")
	print("pass  idle minds do not stall the match")
	m.dispose()


func _guarded_world(policy: int, calls: Array) -> GolfMatch:
	var m := _build({"holes": 1})
	var flaky := WaiController.new()
	flaky.set_script(_flaky_script())
	flaky.set("calls", calls)
	var guard := WaiGuardedController.make(self, flaky, GolfScriptPolicy.world(m.runner), policy, 0.2)
	guard.retry_s = 0.05
	guard.availability_changed.connect(m._on_availability)
	(m.runner.actors["world"] as WaiActor).set_controller(guard)
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.state.data.get("phase") == "play", "the first hole")
	return m


func _test_guard_covers_a_lost_world() -> void:
	var m := await _guarded_world(WaiGuardedController.Policy.STAND_IN, [0])
	var lost := _events(m, "actor.unreachable")
	_check(lost.size() == 1 and lost[0].payload["meanwhile"] == "standing_in", "losing the world is announced")
	m.dispose()
	m = await _guarded_world(WaiGuardedController.Policy.HOLD, [0])
	_check(_events(m, "actor.unreachable")[0].payload["meanwhile"] == "holding", "the match holds for the world")
	_check(_events(m, "actor.reachable").size() == 1, "its return is announced")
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
	var c := _config({"holes": 2})
	var mind := OS.get_environment("WAI_GOLF_TEST_MIND")
	for a: Dictionary in c["actors"]:
		if a["id"] != "player":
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
	_check(_events(m, "golf.hole_ended").size() == 2, "both holes were finished")
	print("pass  two holes through the mind service: %s" % [m.rules.result(m.runner.state)])
	m.dispose()


## An AI golfer that does whatever the test tells it next, then keeps quiet.
func _puppet(m: GolfMatch, plan: Array) -> Array:
	var asked: Array = []
	(m.runner.actors["birdie"] as WaiActor).set_controller(WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		asked.append(r)
		return plan.pop_front() if not plan.is_empty() else WaiIntent.make("keep_quiet")))
	return asked


func _test_free_moves() -> void:
	var m := _build({"holes": 1, "patience_s": 100000})
	_by_hand(m)
	var birdie: GolfBody = m.places.bodies["birdie"]
	var peak: Array[float] = [0.0]
	_puppet(m, [WaiIntent.start("do_steps", {"steps": [
		{"do": "go_to", "args": {"target": "cup", "arrive_distance": 6.0}},
		{"do": "look", "args": {"target": "tee"}},
		{"do": "jump", "args": {"height_m": 1.0, "distance_m": 2.0}},
		{"do": "swing", "args": {"club": "driver", "power": 1.0, "target": "tee"}},
	]})])
	m.runner.event_committed.connect(func(e: WaiEvent) -> void:
		if e.type == "body.jumped":
			while birdie.airborne():
				peak[0] = maxf(peak[0], birdie.air)
				await physics_frame)
	m.runner.run_match()
	await _until(m, func() -> bool: return _events(m, "golf.swung").size() > 0, "Birdie to walk, look, jump and swing")
	var c := m.places.course
	_check(birdie.at().distance_to(c.cup) < 9.0, "it went to the cup on somebody else's turn")
	_check(birdie.gaze().angle_to(c.on_ground(c.tee) - birdie.position) < 0.4, "it looks back at the tee")
	_check(peak[0] > 0.85 and peak[0] < 1.05, "it jumped 1 m high: %.2f" % peak[0])
	_check(_events(m, "golf.shot").is_empty() and _events(m, "golf.swung")[0].payload["hit"] == "nothing", "a swing away from the ball moves no ball")
	await _until(m, func() -> bool: return _events(m, "behavior.finished").any(func(e: WaiEvent) -> bool: return e.payload["behavior"] == "do_steps"), "the plan's end")
	# Stepwise play: the person hits first, then Birdie walks to its ball and swings there.
	var plan := [WaiIntent.start("do_steps", {"steps": [
		{"do": "go_to", "args": {"target": "birdie_ball", "arrive_distance": 1.0}},
		{"do": "swing", "args": {"club": "wedge", "power": 0.4, "target": "cup"}},
	]})]
	_puppet(m, plan)
	var you: GolfBody = m.places.bodies["player"]
	you.address(GolfRules.ball_at(m.runner.state, "player"), 0.0)
	_check(m.act("swing", {"club": "wedge", "aim_deg": 0.0, "power": 0.3}) == "", "the person tees off")
	await _until(m, func() -> bool: return _events(m, "golf.shot").size() >= 2, "Birdie's stroke in steps")
	_check(_events(m, "golf.shot")[-1].actor == "birdie", "swinging at its own ball on its turn is a stroke")
	# It studies the cup while it has a shot to choose, and afterwards sees what it faces.
	m.runner.submit(WaiIntent.start("go_to", {"target": "player", "arrive_distance": 8.0}), "birdie", "test")
	await _until(m, func() -> bool: return (m.runner.actors["birdie"] as WaiActor).behaviors.running() == "", "a walk", 800.0)
	birdie.look = NAN
	var to_cup := (c.cup - birdie.at()).angle()
	_check(absf(angle_difference(GolfObservation.view_heading(m.rules, "birdie", m.runner.state), to_cup)) < 0.01, "with a shot to choose it sees the cup")
	var old_plan := m.rules.has_plan
	m.rules.has_plan = func(_id: String) -> bool: return true
	_check(absf(angle_difference(GolfObservation.view_heading(m.rules, "birdie", m.runner.state), GolfCourse.to_map(birdie.facing()).angle())) < 0.01, "with its shot chosen it sees what it faces")
	m.rules.has_plan = old_plan
	# Waiting a little out of reach, it still steps up to the ball for play_shot.
	var swung := _events(m, "golf.swung").size()
	var data := m.runner.state.data
	data["balls"]["player"]["done"] = true
	await _until(m, func() -> bool: return m.rules.turn(m.runner.state) == "birdie", "Birdie's next turn")
	birdie.stand_at(GolfRules.ball_at(m.runner.state, "birdie") + Vector2(0, 2.6))
	m.runner.submit(WaiIntent.start("play_shot", {"club": "wedge", "aim_deg": 0, "power": 0.2}), "birdie", "test")
	await _until(m, func() -> bool: return _events(m, "golf.shot").size() >= 3, "a stroke from 2.6 m away")
	_check(_events(m, "golf.swung").size() == swung, "play_shot never swings at the air")
	# A pond stops nobody in the air, but one cannot stand in it.
	var pond: Dictionary = c.paints.filter(func(f: Dictionary) -> bool: return f["surface"] == "water")[0]
	var shore := Vector2(pond["along"] - float(pond["radius"]) - 1.0, pond["right"])
	birdie.stand_at(shore)
	birdie.jump(3.0, GolfCourse.to_3d(6.0, 0, 0))
	while birdie.airborne():
		birdie.glide(1.0 / 60.0)
	_check(c.walkable(birdie.at()) and birdie.at().distance_to(shore) < 1.5, "a leap that ends in a pond is taken back")
	print("pass  golfers move, look, jump and swing as they like")
	m.dispose()


func _test_going_on_alone_has_a_limit() -> void:
	var m := _build({"holes": 1, "own_initiative": 5})
	_by_hand(m)
	var hops: Array = []
	for i in 60:
		hops.append(WaiIntent.start("jump", {}))
	var asked := _puppet(m, hops)
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.sim_time > 60.0, "a minute of nothing")
	_check(asked.size() >= 5 and asked.size() <= 7, "it acts on its own a few times, then waits: %d" % asked.size())
	var before := asked.size()
	m.act("talk", {}, "Hello!")
	await _until(m, func() -> bool: return m.runner.sim_time > 90.0, "a while")
	_check(asked.size() >= before + 5 and asked.size() <= before + 7, "company starts it again: %d" % (asked.size() - before))
	var facts: Dictionary = (asked[-1] as WaiDecisionRequest).observation["parts"][1]["facts"]
	_check(facts["ground_to_cup"].size() >= 5 and facts["places"].has("birdie_ball") and facts["slope_percent"].has("at_ball"), "it knows the ground and the places")
	print("pass  nobody around, nothing to do: it comes to rest")
	m.dispose()


func _test_a_ball_that_comes_back() -> void:
	_check(GolfRules._came_back(Vector2.ZERO, [[0, 0, 0], [20, 3, 0], [12, 1, 0]]) == 8.0, "rolling back is reported")
	_check(GolfRules._came_back(Vector2.ZERO, [[0, 0, 0], [20, 3, 0], [19, 1, 0]]) == 0.0, "a small roll back is not worth a word")
