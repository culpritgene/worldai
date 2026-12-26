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
		_test_shaping_and_obstacles, _test_balls_meet_people_and_balls, _test_kicks, _test_creature_code_is_judged, _test_a_creature_at_large, _test_world_mends_its_code,
		_test_a_broadcast, _test_two_minds_do_not_chat_for_ever, _test_hard_course,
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
	c["game"]["difficulty"] = "friendly"  # most tests count on it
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
	var m := _build({"holes": 2, "changes_per_break": 20, "code_tries": 0}, power)
	(m.runner.actors["world"] as WaiActor).set_controller(WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		return WaiIntent.make("shape_world", {"changes": changes}) if "shape_world" in r.action_names() else WaiIntent.make("watch")))
	m.runner.run_match()
	await _until(m, func() -> bool: return _events(m, "golf.world_acted").size() >= 2, "the World's break")
	return m


func _test_world_changes_are_judged() -> void:
	var m := await _world_break([
		{"op": "raise", "along": 60, "right": 0, "radius": 20, "height": 500},
		{"op": "paint", "surface": "water", "along": 178, "right": 0, "radius": 10},
		{"op": "paint", "surface": "cheese", "along": 50, "right": 0, "radius": 10},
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
	var steady: Dictionary = {}  # what a mind can keep for a whole match, in one conversation
	(m.runner.actors["world"] as WaiActor).set_controller(WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		offers.append([m.runner.state.data["phase"], "shape_world" in r.action_names()])
		var specs := r.actions + r.other_actions
		specs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["name"] < b["name"])
		steady[r.observation["parts"][0]["text"] + JSON.stringify(specs)] = true
		return WaiIntent.make("watch")))
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.state.data.get("phase") == "play", "play")
	_check(m.runner.submit(WaiIntent.make("shape_world", {"changes": []}), "world", "test") != "", "nothing changes while a hole is played")
	await _until(m, func() -> bool: return m.runner.state.data["over"], "the end", 900.0)
	_check(offers == [["break", false], ["break", true], ["break", true]], "asked once per break, not before the first hole: %s" % [offers])
	_check(steady.size() == 1, "its brief and its list of actions stay the same all match")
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


func _near(a: float, b: float, by: float) -> bool:
	return absf(a - b) <= by


func _course_with(features: Array) -> GolfCourse:
	var layout := _flat().layout.duplicate(true)
	layout["features"] = features
	return GolfCourse.build(layout)


func _test_shaping_and_obstacles() -> void:
	var shot := {"club": "iron8", "aim_deg": 0.0, "power": 0.8}
	var plain := GolfPhysics.fly(_flat(), Vector2.ZERO, shot, _env())
	var right := GolfPhysics.fly(_flat(), Vector2.ZERO, shot.merged({"curve": 1.0}), _env())
	var left := GolfPhysics.fly(_flat(), Vector2.ZERO, shot.merged({"curve": -1.0}), _env())
	_check(right["end"][1] > 4.0 and _near(right["end"][1], -left["end"][1], 0.5), "curve bends both ways alike: %s %s" % [right["end"], left["end"]])
	var chip := {"club": "wedge", "aim_deg": 0.0, "power": 0.5}
	var soft := GolfPhysics.fly(_flat(), Vector2.ZERO, chip.merged({"spin": 1.0}), _env())
	var hot := GolfPhysics.fly(_flat(), Vector2.ZERO, chip.merged({"spin": -1.0}), _env())
	_check(soft["end"][0] - soft["carry"] < 1.5 and hot["end"][0] - hot["carry"] > 5.0, "backspin stops, topspin runs: %s/%s %s/%s" % [soft["carry"], soft["end"][0], hot["carry"], hot["end"][0]])
	_check(GolfPhysics.lie_power("sand_wedge", "sand") > 2.0 * GolfPhysics.lie_power("driver", "sand"), "clubs differ in sand")
	var roll := {"club": "putter", "aim_deg": 0.0, "power": 1.0}
	var free: float = GolfPhysics.fly(_flat(), Vector2.ZERO, roll, _env())["end"][0]
	var put := func(kind: String, more: Dictionary) -> Dictionary:
		var f := {"op": "paint" if kind in GolfCourse.SURFACES else "place", "along": 6.0, "right": 0.0, "id": 1}
		f["surface" if kind in GolfCourse.SURFACES else "object"] = kind
		return GolfPhysics.fly(_course_with([f.merged(more)]), Vector2.ZERO, roll, _env())
	_check(put.call("mud", {"radius": 3.0})["end"][0] < 6.0, "mud stops a ball")
	_check(put.call("boost", {"radius": 4.0, "toward_deg": 0.0})["end"][0] > free + 10.0, "a belt drives it on")
	_check(put.call("lava", {"radius": 3.0})["outcome"] == "lava", "lava burns it")
	_check(put.call("log", {"size": 6.0, "angle_deg": 0.0})["end"][0] < 6.0, "a log stops a rolling ball")
	var ramp: Dictionary = put.call("ramp", {"size": 4.0, "toward_deg": 0.0})
	_check((ramp["track"] as Array).any(func(p: Array) -> bool: return p[1] > 0.3), "a ramp throws it up")
	var gate: Dictionary = put.call("portal", {"size": 1.0, "exit_along": 100.0, "exit_right": 5.0})
	_check(gate["end"][0] > 100.0 and _near(gate["end"][1], 5.0, 0.5), "a portal carries it away: %s" % [gate["end"]])
	var fan := GolfPhysics.fly(_course_with([{"op": "place", "object": "fan", "along": 60.0, "right": 0.0, "size": 8.0, "toward_deg": 90.0, "id": 1}]), Vector2.ZERO, shot, _env())
	_check(fan["end"][1] > plain["end"][1] + 2.0, "a fan blows it aside: %s" % [fan["end"]])
	var mill := [{"op": "place", "object": "windmill", "along": 8.0, "right": 0.0, "size": 12.0, "toward_deg": 0.0, "id": 1}]
	var stopped := 0
	for clock in 12:
		var e := _env()
		e["clock"] = clock * 0.6
		stopped += int(GolfPhysics.fly(_course_with(mill), Vector2(0.0, 3.0), roll, e)["end"][0] < 7.0)
	_check(stopped > 0 and stopped < 12, "windmill blades stop some balls: %d of 12" % stopped)
	print("pass  spin, curve, clubs, new ground and obstacles")


## The first hole under way, played by hand and by a puppet, on bare land.
func _at_play(changes: Dictionary = {}) -> GolfMatch:
	var m := _build({"holes": 1, "patience_s": 100000, "obstacles": false}.merged(changes))
	_by_hand(m)
	_puppet(m, [])
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.state.data.get("phase") == "play", "the first hole")
	return m


func _lie(m: GolfMatch, golfer: String, at: Vector2) -> void:
	m.runner.state.data["balls"][golfer].merge({"at": [at.x, at.y], "strokes": 2}, true)


func _test_balls_meet_people_and_balls() -> void:
	var m := await _at_play()
	var c := m.places.course
	var spot := c.cup + Vector2(-9.0, 0.0)
	var way := (c.cup - spot).normalized()
	var you: GolfBody = m.places.bodies["player"]
	var birdie: GolfBody = m.places.bodies["birdie"]
	_lie(m, "player", spot)
	_lie(m, "birdie", spot + way * 3.0)
	birdie.stand_at(c.cup + Vector2(0.0, 9.0))
	you.address(spot, way.angle())
	_check(m.act("swing", {"club": "putter", "aim_deg": 0.0, "power": 0.5}) == "", "a putt into the other ball")
	await _until(m, func() -> bool: return _events(m, "golf.ball_at_rest").size() == 2, "both balls to stop")
	var moved := _events(m, "golf.ball_knocked")
	_check(moved.size() == 1 and moved[0].payload["ball"] == "birdie" and moved[0].payload["costs"] == 0, "one ball knocks the other: %s" % [moved.map(func(e: WaiEvent) -> Dictionary: return e.payload)])
	_check(GolfRules.ball_at(m.runner.state, "birdie").distance_to(spot + way * 3.0) > 0.8 or m.runner.state.data["balls"]["birdie"]["holed"], "and it lies elsewhere now: %s" % [_events(m, "golf.ball_at_rest").map(func(e: WaiEvent) -> Array: return [e.actor, e.payload["at"], e.payload["outcome"], e.payload["hits"], e.payload["how"], e.payload["distance"]])])
	# A drive into somebody's back.
	_lie(m, "player", c.tee)
	_lie(m, "birdie", c.cup + Vector2(0, 2))
	m.runner.state.data["balls"]["birdie"]["done"] = false
	var line := (c.cup - c.tee).normalized()
	birdie.stand_at(c.tee + line * 4.0)
	birdie.jump(0.0, Vector3.ZERO)
	birdie.air = 0.0
	you.address(c.tee, line.angle())
	_check(m.act("swing", {"club": "driver", "aim_deg": 0.0, "power": 0.9}) == "", "a drive")
	await _until(m, func() -> bool: return _events(m, "golf.felled").size() == 1, "somebody to fall", 60.0)
	_check(birdie.is_down() and _events(m, "golf.ball_struck")[0].payload["golfer"] == "birdie", "a hard ball knocks a golfer flat")
	await _until(m, func() -> bool: return _events(m, "golf.back_up").size() == 1, "them to get up", 80.0)
	_check(not birdie.is_down() and not birdie.can_be_felled(), "back up, and left alone for a while")
	print("pass  balls meet balls and people")
	m.dispose()


func _test_kicks() -> void:
	var m := await _at_play()
	var c := m.places.course
	_lie(m, "player", c.cup + Vector2(-12.0, 0.0))
	_lie(m, "birdie", c.cup + Vector2(0.0, 6.0))
	(m.places.bodies["birdie"] as GolfBody).stand_at(c.cup + Vector2(4.0, 10.0))
	var was := GolfRules.ball_at(m.runner.state, "player")
	_check(m.runner.submit(WaiIntent.start("kick", {"ball": "player", "power": 1.0, "target": "tee"}), "birdie", "test") == "", "a rival's ball may be kicked")
	await _until(m, func() -> bool: return _events(m, "golf.ball_at_rest").size() == 1, "the kicked ball to stop", 60.0)
	var balls: Dictionary = m.runner.state.data["balls"]
	_check(GolfRules.ball_at(m.runner.state, "player").distance_to(was) > 2.0, "it moved")
	_check(balls["birdie"]["strokes"] == 3 and balls["player"]["strokes"] == 2, "the kicker pays")
	# Behaviours walk around a ball; a person who runs into one kicks it.
	var birdie: GolfBody = m.places.bodies["birdie"]
	var ball := GolfRules.ball_at(m.runner.state, "birdie")
	birdie.stand_at(ball + Vector2(-5.0, 0.0))
	var beyond := c.on_ground(ball + Vector2(5.0, 0.0))
	m.runner.submit(WaiIntent.start("go_to", {"x": beyond.x, "z": beyond.z}), "birdie", "test")
	await _until(m, func() -> bool: return (m.runner.actors["birdie"] as WaiActor).behaviors.running() == "", "a walk past the ball", 80.0)
	_check(_events(m, "golf.ball_knocked").size() == 1 and birdie.at().distance_to(ball + Vector2(5.0, 0.0)) < 1.5, "walking somewhere never kicks a ball")
	var you: GolfBody = m.places.bodies["player"]
	you.careful = false
	you.stand_at(ball + Vector2(-2.0, 0.0))
	await physics_frame
	for i in 30:
		you.drive(GolfCourse.to_3d(6.0, 0.0, 0.0), 1.0 / 60.0)
		await physics_frame
	_check(_events(m, "golf.ball_knocked").size() == 2 and balls["player"]["strokes"] == 3, "running into one does")
	print("pass  feet move balls, at a price")
	m.dispose()


func _thing(source: String, more: Dictionary = {}) -> Dictionary:
	return {"op": "write_code", "name": "Rex", "tells_players": "A test.", "look": "dragon", "along": 30, "right": 5, "size": 2.0, "holes": 1, "source": source}.merged(more, true)


func _test_creature_code_is_judged() -> void:
	_check(GolfCreature.problem(_thing(GolfObservation.EXAMPLE)) == "", "the example in the brief works: %s" % GolfCreature.problem(_thing(GolfObservation.EXAMPLE)))
	for src: String in ["", "var a = 1", "func tick():\n\tpass", "func tick(dt):\n\tOS.execute('ls')", "func tick(dt):\n\twhile true:\n\t\tpass", "func tick(dt):\n\twalk_to(3)",
			"func tick(dt):\n\tdirector.free()", "func tick(dt):\n\tknock_down(golfers())", "func tick(dt)\n\tpass", "func start():\n\tvar x = pos('cup').z"]:
		_check(GolfCreature.problem(_thing(src)) != "", "bad program allowed: %s" % src)
	_check(GolfCreature.problem(_thing("func start():\n\tpass", {"look": "parts", "parts": [{"shape": "box", "at": [0, 1, 0], "size": [1, 1, 1], "colour": "#ff0000"}]})) == "", "own looks are allowed")
	_check(GolfCreature.problem(_thing("func start():\n\tpass", {"look": "parts", "parts": [{"shape": "gun"}]})) != "", "not any look")
	for src: Array in [["1 if 2 < 1 else 5", 5], ["false and 1 / 0 > 1", false], ["2 + 3 * 4 % 5", 4], ["not 1 == 2", true], ["'a' in ['a', 'b']", true], ["-2 * -3", 6]]:
		_check(WaiSandboxCode.expression(src[0], []).run("_") == src[1], "%s gives %s" % src)
	print("pass  creatures' programs are checked before they run")


func _test_a_creature_at_large() -> void:
	var m := await _at_play()
	var c := m.places.course
	var log_of := func(type: String) -> Array: return _events(m, type).map(func(e: WaiEvent) -> Dictionary: return e.payload)
	var free := func(source: String, at: Vector2) -> GolfCreature:
		var spec := _thing(source, {"along": at.x, "right": at.y})
		m.runner.state.data["things"] = [spec]
		m.director.creatures.assign([GolfCreature.make(spec, m.director)])
		return m.director.creatures[0]
	var birdie: GolfBody = m.places.bodies["birdie"]
	birdie.stand_at(c.tee + Vector2(20.0, 0.0))
	m.places.bodies["player"].stand_at(c.tee + Vector2(-10.0, 0.0))
	free.call("func tick(dt):\n\twalk_to(pos('birdie'), 9)\nfunc touched(who):\n\tswallow(who, 2)", c.tee + Vector2(45.0, 0.0))
	await _until(m, func() -> bool: return not _events(m, "golf.felled").is_empty(), "the dragon's lunch", 60.0)
	_check(birdie.swallowed != null and log_of.call("golf.felled")[0]["how"] == "swallowed", "it eats a golfer")
	_check(_events(m, "golf.creature_near").size() >= 1, "who was warned")
	await _until(m, func() -> bool: return not _events(m, "golf.back_up").is_empty(), "the golfer to be spat out", 80.0)
	_check(c.walkable(birdie.at()) and birdie.swallowed == null, "and spits them out on dry land")
	# Clubs and balls hurt it; a broken program is stopped and reported.
	var rex: GolfCreature = free.call("var hp = 2\nfunc hit_by_club(who, power):\n\thp -= 1\n\tsay('Ouch ' + str(hp))\n\tif hp == 0: vanish()\nfunc hit_by_ball(who, speed):\n\tpos('x').x = [1][3]", birdie.at() + Vector2(3.0, 0.0))
	for i in 2:
		m.runner.submit(WaiIntent.start("swing", {"club": "driver", "power": 1.0, "target": "Rex"}), "birdie", "test")
		await _until(m, func() -> bool: return (m.runner.actors["birdie"] as WaiActor).behaviors.running() == "", "a blow", 120.0)
	_check(rex.gone and _events(m, "golf.club_hit_creature").size() == 2, "two blows with a club drive it off")
	_check(log_of.call("golf.creature_said") == [{"name": "Rex", "text": "Ouch 1"}], "it speaks, though not too often: %s" % [log_of.call("golf.creature_said")])
	# It steals a ball and drops it.
	_lie(m, "birdie", c.cup + Vector2(-20.0, 0.0))
	free.call("func tick(dt):\n\tif holding() == '' and time() < 2: grab_ball('birdie')\n\tfly_to(pos('cup') + Vector2(8, 0), 4, 12)\n\tif distance(pos('me'), pos('cup')) < 9: drop_ball()", c.cup + Vector2(-21.0, 0.0))
	await _until(m, func() -> bool: return m.runner.state.data["balls"]["birdie"]["moving"], "the theft", 150.0)
	await _until(m, func() -> bool: return not m.runner.state.data["balls"]["birdie"]["moving"], "the drop", 170.0)
	_check(GolfRules.ball_at(m.runner.state, "birdie").distance_to(c.cup) < 18.0, "the ball is played from where it was dropped")
	_lie(m, "birdie", c.cup + Vector2(-6.0, 0.0))
	free.call("func tick(dt):\n\tif holding() == '' and time() < 2: grab_ball('birdie')\n\tfly_to(pos('cup'), 4, 12)\n\tif distance(pos('me'), pos('cup')) < 0.1: drop_ball()", c.cup + Vector2(-7.0, 0.0))
	await _until(m, func() -> bool: return m.runner.state.data["balls"]["birdie"]["moving"], "another theft", 180.0)
	await _until(m, func() -> bool: return not m.runner.state.data["balls"]["birdie"]["moving"], "the gift", 200.0)
	_check(not m.runner.state.data["balls"]["birdie"]["done"] and GolfRules.ball_at(m.runner.state, "birdie").distance_to(c.cup) < 3.0, "but it cannot hole a ball for anyone")
	rex = free.call("func tick(dt):\n\tif time() > 0.5:\n\t\tvar a = [1]\n\t\ta[4] = 2", c.tee + Vector2(50.0, 0.0))
	await _until(m, func() -> bool: return rex.error != "", "the crash", 180.0)
	_check(log_of.call("golf.code_broke").size() == 1 and "line 4" in rex.error and not rex.is_there(), "a program that fails is stopped: %s" % rex.error)
	print("pass  a creature hunts, eats, steals, gets hurt and breaks down")
	m.dispose()


func _test_world_mends_its_code() -> void:
	var m := _build({"holes": 2, "code_tries": 2, "changes_per_break": 3})
	var answers := [[_thing("func tick(dt):\n\tfly()"), {"op": "wind", "speed": 9, "toward_deg": 0}], [_thing("func tick(dt):\n\tstop()")]]
	(m.runner.actors["world"] as WaiActor).set_controller(WaiScriptController.make(func(r: WaiDecisionRequest) -> WaiIntent:
		return WaiIntent.make("shape_world", {"changes": answers.pop_front()}) if "shape_world" in r.action_names() and not answers.is_empty() else WaiIntent.make("watch")))
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.state.data.get("hole", 0) == 1 and m.runner.state.data["phase"] == "play", "the second hole")
	_check(_events(m, "golf.change_refused").size() == 1 and not _events(m, "golf.change_refused")[0].is_visible_to("birdie"), "the slip stays between the World and the rules")
	_check(_events(m, "golf.changed").size() == 2 and m.director.creatures.size() == 1, "what worked was kept, and the mended code runs")
	_check(_events(m, "golf.world_acted")[-1].payload["changes"] == 2, "both count")
	await _until(m, func() -> bool: return m.runner.state.data["over"], "the end", 900.0)
	_check(m.runner.state.data["things"].is_empty(), "it is gone when its holes are over")
	print("pass  the World may mend its code")
	m.dispose()


## The whole game scene with nobody at the keys: the camera has to find its own way.
func _test_a_broadcast() -> void:
	var config := GolfMatch.load_config("res://games/golf/competition_config.json")
	for a: Dictionary in config["actors"]:
		a["controller"] = "script"
	config["game"]["holes"] = 2
	var path := "user://broadcast_test.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(config))
	f.close()
	OS.set_environment("WAI_GOLF_CONFIG", path)
	var g: Node = load("res://games/golf/golf_game.tscn").instantiate()
	root.add_child(g)
	await process_frame
	var m: GolfMatch = g._match
	var dragon := {"op": "write_code", "name": "Smaug", "tells_players": "A dragon.", "look": "dragon", "size": 3, "along": 60, "right": 10, "holes": 1, "source": GolfObservation.EXAMPLE}
	(m.runner.actors["world"] as WaiActor).set_controller(WaiScriptController.make(func(_r: WaiDecisionRequest) -> WaiIntent:
		return WaiIntent.make("shape_world", {"changes": [dragon]}, "Mind the dragon.")))
	var shots: Dictionary = {}
	await _until(m, func() -> bool:
		shots[g._show._shot.get_slice(" ", 0)] = true
		return m.runner.state.data["over"], "a watched match", 900.0)
	for shot: String in ["swing", "ball", "walk", "visit"]:
		_check(shots.has(shot), "the camera shows a %s" % shot)
	_check(GolfRules._shorten("three hits and it leaves", 16) == "three hits and…", "long words to the golfers end at a word")
	_check(m.human == "" and g._view.creature_figure("Smaug") == null, "nobody plays by hand, and the dragon is gone")
	print("pass  a match without a person films itself")
	g.queue_free()
	OS.unset_environment("WAI_GOLF_CONFIG")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_two_minds_do_not_chat_for_ever() -> void:
	var config := GolfMatch.load_config("res://games/golf/competition_config.json")
	config["time"]["mode"] = "lockstep"
	for a: Dictionary in config["actors"]:
		a["controller"] = "script"
	var m := GolfMatch.build(root, config)
	var chatty := WaiScriptController.make(func(_r: WaiDecisionRequest) -> WaiIntent: return WaiIntent.make("talk", {}, "And another thing."))
	for g in m.rules.golfers:
		(m.runner.actors[g] as WaiActor).set_controller(chatty)
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.sim_time > 5.0, "a few seconds")
	_check(_events(m, "actor.said").size() in [2, 3, 4], "a short exchange, then golf: %d lines" % _events(m, "actor.said").size())
	print("pass  two minds do not chat for ever")
	m.dispose()


func _test_hard_course() -> void:
	var easy := GolfPhysics.club_chart(GolfPhysics.NORMAL)
	var chart := GolfPhysics.club_chart(GolfPhysics.NORMAL, GolfRules.HARD_PLAY)
	_check(chart["driver"]["total"] < easy["driver"]["total"] * 0.8 and chart["putter"]["total"] > easy["putter"]["total"], "clubs carry less, greens run faster: %s" % [chart])
	var flat := GolfCourse.flat(20.0, 30.0, GolfRules.HARD_PLAY)
	var env := {"wind": [0.0, 0.0], "physics": GolfPhysics.NORMAL, "laws": [], "cup_radius": 0.2, "facts": {}}
	var putt := func(aim_deg: float, reach: float) -> String:
		return GolfPhysics.fly(flat, Vector2(15.0, 0.0), {"club": "putter", "aim_deg": aim_deg, "power": reach / chart["putter"]["total"]}, env)["outcome"]
	_check(putt.call(0.0, 5.5) == "holed" and putt.call(0.0, 14.0) == "rest", "only a gentle ball drops")
	_check(putt.call(1.9, 5.5) == "holed" and putt.call(1.9, 9.0) == "rest", "at the edge it must be gentler still")
	var shot := {"club": "driver", "power": 1.0, "curve": 1.0}
	_check(GolfPhysics.risk(shot, "rough") > GolfPhysics.risk(shot, "tee") and GolfPhysics.risk(shot, "tee") > 3.0 * GolfPhysics.risk({"club": "wedge", "power": 0.5}, "tee"), "bold strokes stray more")
	var m := _build({"difficulty": "hard", "holes": 4})
	m.runner.run_match()
	await _until(m, func() -> bool: return m.runner.state.data.get("phase") == "play", "play")
	var s: Dictionary = m.runner.state.data
	_check(s["rules"]["cup_radius"] == 0.2 and s["layout"]["holes"].all(func(h: Dictionary) -> bool: return h["cup"] != h["green"]), "a small cup off the middle of its green")
	var facts: Dictionary = m.rules.observe("birdie", m.runner.state, [] as Array[WaiEvent])["parts"][1]["facts"]
	_check(facts.has("typical_miss") and not facts.has("slope_percent") and facts["slope"]["at_cup"] is String and not facts.has("rules_this_hole"), "slopes in words, and how far each club strays")
	var ground := m.rules.course(m.runner.state)
	var their: Dictionary = s["balls"]["player"].duplicate()
	s["balls"]["player"].merge({"strokes": 2, "at": [ground.cup.x + 1.2, ground.cup.y]}, true)
	_check(m.rules.can_concede_to(m.runner.state, "birdie") == "", "a putt of 1.2 m has to be holed")
	s["balls"]["player"]["at"] = [ground.cup.x + 0.4, ground.cup.y]
	_check(m.rules.can_concede_to(m.runner.state, "birdie") == "player", "one of 0.4 m may be given")
	s["balls"]["player"] = their
	for i in s["layout"]["holes"].size():  # a ball must be able to lie still by the cup
		var c := GolfCourse.build(s["layout"], i)
		var steepest := 0.0
		for k in 8:
			var p := c.cup + Vector2.from_angle(k * TAU / 8.0) * 1.5
			steepest = maxf(steepest, c.slope(p.x, p.y).length())
		_check(steepest < c.grip("green") and c.surface(c.cup.x, c.cup.y) == "green", "hole %d: slope %.3f by the cup" % [i + 1, steepest])
	await _until(m, func() -> bool: return m.runner.state.data["over"], "the end", 1200.0)
	_check(m.runner.state.data["over"], "scripted golfers finish it: %s" % [m.runner.state.data["totals"]])
	print("pass  the hard course: %s" % [m.runner.state.data["totals"]])
	m.dispose()
