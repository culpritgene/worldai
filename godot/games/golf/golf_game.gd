extends Node3D
## Golf against an AI golfer on a course run by an AI world. Start it with
## tools/play_golf.sh.
##
## The match (rules, physics, log) runs ahead of the picture: events arrive at
## once and are played back in order. The screen's own copy of the state is built
## from those same events, so it always shows exactly what has been played back.
##
## Environment: WAI_MIND_URL and WAI_MIND_TOKEN connect the AIs; without them
## scripts play. WAI_GOLF_CONFIG is another config file. WAI_GOLF_DEMO=<folder>
## plays by itself, saves screenshots there and quits (used to check the game).

const HELP := "← → aim    ↑ ↓ distance    Q E club    Space swing (3 presses)    Tab map    T talk"
const METER_S := 1.15       # time for the bar to reach the planned power
const METER_TOP := 1.22
const SLIP_DEG := 26.0      # degrees off line per unit of missed timing
const RECHECK_S := 30.0

enum Swing { AIMING, POWER, TIMING, DONE }

var _match: GolfMatch
var _me := ""
var _rival := ""
var _view := GolfView.new()
var _hud := GolfHud.new()
var _shown := WaiWorldState.new()   # state as far as it has been played back
var _shown_rules := GolfRules.new()
var _queue: Array[WaiEvent] = []
var _busy := true
var _aiming := false
var _phase := Swing.AIMING
var _club := "driver"
var _aim_deg := 0.0
var _reach := 0.0
var _power := 0.0
var _say := ""
var _map := false
var _checked: Dictionary = {}       # actor_id -> msec of the last contact with its model
var _demo := OS.get_environment("WAI_GOLF_DEMO")
var _demo_shots := 0


func _ready() -> void:
	var window := get_window()  # same layout on every screen, sharp on high-density ones
	window.title = "worldai golf"
	window.content_scale_size = Vector2i(1280, 720)
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	add_child(_view)
	add_child(_hud)
	var path := OS.get_environment("WAI_GOLF_CONFIG")
	var config := GolfMatch.load_config(path if path != "" else GolfMatch.CONFIG_PATH)
	if _demo == "":
		config["seed"] = int(Time.get_unix_time_from_system())
	_match = GolfMatch.build(self, config, OS.get_environment("WAI_MIND_URL"), OS.get_environment("WAI_MIND_TOKEN"))
	_shown_rules = GolfRules.new()
	_shown_rules.config = config["game"]
	_shown_rules.golfers = _match.rules.golfers
	for g in _match.rules.golfers:
		if (_match.runner.actors[g] as WaiActor).controller == _match.human:
			_me = g
		elif _rival == "":
			_rival = g
	if _me == "":
		_me = _match.rules.golfers[0]
	_hud.said.connect(func(t: String) -> void:
		_say = t
		_hud.line("You will say: “%s”" % t))
	_match.runner.event_committed.connect(func(e: WaiEvent) -> void: _queue.append(e))
	var log_path := ProjectSettings.globalize_path("user://runs/golf_%d.jsonl" % int(Time.get_unix_time_from_system()))
	_match.runner.event_log.open(log_path)
	print("match log: ", log_path)
	await _check_minds()
	_match.runner.run_match()
	await _play_back()
	if _demo != "":
		get_tree().quit()


## Ask every AI for a real answer before play, so nobody tees off in a dead world.
func _check_minds() -> void:
	if _match.client == null:
		_hud.announce("No AI connected: scripts play the rival and the world.", 3.0)
		return
	_match.client.health.connect(_on_health)
	_hud.announce("Waking the World and your rival…", 60.0)
	var t0 := Time.get_ticks_msec()
	while not _match.client.is_reachable() and Time.get_ticks_msec() - t0 < 10000:
		await get_tree().process_frame
	for id: String in _match.guards:
		_match.client.check_health(id, _match.minds[id], true)
	while _match.guards.values().any(func(g: WaiGuardedController) -> bool: return g.state == WaiGuardedController.UNKNOWN) and Time.get_ticks_msec() - t0 < 75000:
		_update_status()
		await get_tree().process_frame
	for id: String in _match.guards:
		var g: WaiGuardedController = _match.guards[id]
		if g.state != WaiGuardedController.ONLINE:
			_hud.announce("%s cannot be reached: %s" % [id, g.reason if g.reason != "" else "no answer"], 6.0)
			await get_tree().create_timer(4.0).timeout


func _on_health(id: String, deep: bool, ok: bool, detail: String) -> void:
	if not deep or not _match.guards.has(id):
		return
	_checked[id] = Time.get_ticks_msec()
	(_match.guards[id] as WaiGuardedController).report(ok, detail)
	print("health %s: %s (%s)" % [id, "ok" if ok else "lost", detail])


## While a mind is lost, keep trying it; while the person ponders, make sure the
## World is still there before it is needed.
func _recheck_minds() -> void:
	if _match.client == null:
		return
	var idle_s: float = float(_match.config["game"].get("idle_check_s", 180))
	for id: String in _match.guards:
		var g: WaiGuardedController = _match.guards[id]
		if g.is_deciding() or g.state == WaiGuardedController.UNKNOWN:
			_checked[id] = Time.get_ticks_msec()
			continue
		var wait := idle_s if g.state == WaiGuardedController.ONLINE else RECHECK_S
		if Time.get_ticks_msec() - int(_checked.get(id, 0)) > wait * 1000.0:
			_checked[id] = Time.get_ticks_msec()
			_match.client.check_health(id, _match.minds[id], true)


# --- playback ---------------------------------------------------------------

func _play_back() -> void:
	while true:
		if _queue.is_empty():
			_busy = false
			if not _aiming and _match.human and _match.human.is_my_turn():
				_start_aiming()
			await get_tree().process_frame
			continue
		_busy = true
		var e: WaiEvent = _queue.pop_front()
		if e.type == "golf.shot":
			await _play_round(e)
			continue
		_shown_rules.apply(_shown, e)
		var p := e.payload
		match e.type:
			"golf.hole_started":
				await _show_hole()
			"golf.changed":
				await _show_change(p["change"])
			"golf.change_refused":
				var c: Variant = p["change"]
				var what := str(c.get("name", c.get("op", "a change"))) if typeof(c) == TYPE_DICTIONARY else "a change"
				_hud.line("Did not happen: “%s” (%s)." % [what, p["reason"]])
				_hud.announce("“%s” did not happen: %s." % [what, p["reason"]], 5.0)
				await _pause(2.5)
			"golf.world_acted":
				_refresh()
			"actor.said":
				_hud.line("%s: “%s”" % [_name(e.actor), p["text"]])
				if e.actor == _match.rules.world_id:
					_hud.announce(p["text"], 6.0)
			"actor.unreachable":
				var meanwhile := "the match waits; press K to let a script stand in" if p.get("meanwhile", "") == "holding" else "a script stands in"
				_hud.line("%s is out of reach (%s). For now %s." % [_name(e.actor), p.get("reason", "no contact"), meanwhile])
			"actor.reachable":
				if _shown.data.has("hole"):
					_hud.line("%s is here." % _name(e.actor))
			"golf.law_broke":
				_hud.line("The law “%s” broke and is struck out." % p["name"])
			"golf.hole_ended":
				await _show_card(p)
			"match.ended":
				await _show_result(p["result"])
				return


func _course() -> GolfCourse:
	return _shown_rules.course(_shown)


func _refresh(cut_to_ball: bool = false) -> void:
	var s := _shown.data
	_view.show_course(_course(), float(s["rules"]["cup_radius"]))
	var i := 0
	for g: String in s["golfers"]:
		_view.place_ball(g, i, s["balls"][g]["at"], not s["balls"][g]["done"])
		i += 1
	_update_text()
	if cut_to_ball:
		_look_from_ball(true)


func _show_hole() -> void:
	var s := _shown.data
	_refresh()
	_view.clear_trails()
	_hud.announce("Hole %d    par %d    %d m" % [s["hole"] + 1, s["layout"]["par"], s["layout"]["length"]], 4.0)
	var length: float = s["layout"]["length"]
	_view.look(GolfCourse.to_3d(length + 32.0, 26.0, 16.0), GolfCourse.to_3d(length * 0.8, 0.0, 0.0), 3.0, true)
	await _pause(1.0)
	await _capture("hole_%d" % (s["hole"] + 1))
	_view.look(GolfCourse.to_3d(-14.0, 9.0, 0.0), GolfCourse.to_3d(length * 0.45, 0.0, 0.0), 1.3)
	await _pause(2.6)


func _show_change(c: Dictionary) -> void:
	_refresh()
	_hud.line("World: " + _describe(c))
	if c.has("along"):
		var at := _view.spot([c["along"], c["right"]])
		var away := maxf(12.0, float(c.get("radius", c.get("size", 6.0))) * 2.2)
		_view.look(at + Vector3(away * 0.35, away * 0.7, away), at, 3.5)
		await _pause(1.9)
	elif c["op"] == "write_law":
		await _pause(2.5)
	elif c["op"] == "rule" and c["rule"] == "cup_radius":
		_look_at_cup(9.0)
		await _pause(1.9)
	else:
		await _pause(0.6)
	await _capture("world_%s" % c["op"])


func _describe(c: Dictionary) -> String:
	match c["op"]:
		"raise": return "a %s of %.0f m" % ["hill" if c["height"] > 0 else "hollow", absf(c["height"])]
		"paint": return "%s, %.0f m across" % [c["surface"], c["radius"] * 2.0]
		"place": return "a new %s" % c["object"]
		"remove": return "something is gone"
		"move_cup": return "the cup has moved"
		"wind": return "wind now %.0f m/s" % c["speed"]
		"physics": return "%s is now %.2f of normal" % [str(c["what"]).replace("_", " "), c["value"]]
		"rule": return "%s is now %s%s" % [str(c["rule"]).replace("_", " "), c["value"], _unit(c["rule"])]
		"write_law": return "new law “%s”, see top right" % c["name"]
		"repeal_law": return "the law “%s” is repealed" % c["name"]
	return str(c["op"])


## All shots of a round fly together.
func _play_round(first: WaiEvent) -> void:
	var shots: Array[WaiEvent] = [first]
	while _queue[0].type == "golf.shot":
		shots.append(_queue.pop_front())
	var tracks := {}
	for e in shots:
		tracks[e.actor] = e.payload["track"]
	_view.clear_trails()
	if tracks.has(_me) and tracks.has(_rival):
		_hud.show_second(_view.second_view.get_texture())
	if _demo != "":
		_capture_later("flight", 1.6)
	await _view.play_shots(tracks, _me, _rival, 1.15)
	_hud.show_second(null)
	for e in shots:
		_shown_rules.apply(_shown, e)
		_hud.line(_shot_line(e))
	_refresh()
	await _pause(0.9)


func _shot_line(e: WaiEvent) -> String:
	var p := e.payload
	var end := "%.1f m to go, on %s" % [p["to_cup"], p["surface"]]
	match p["outcome"]:
		"holed": end = "in the cup!"
		"water": end = "into the water, plays again"
		"out": end = "off the course, plays again"
	if p["picked_up"]:
		end = "picks up at %d strokes" % p["strokes"]
	var law := "" if p["laws_fired"].is_empty() else " [law: %s]" % ", ".join(p["laws_fired"])
	return "%s: %s %.0f m, %s%s" % [_name(e.actor), p["club"], p["distance"], end, law]


static func _unit(rule: String) -> String:
	return " m" if rule == "cup_radius" else " strokes"


func _look_at_cup(away: float) -> void:
	var cup := _view.spot([_course().cup.x, _course().cup.y])
	_view.look(cup + Vector3(away * 0.4, away * 0.6, away), cup + Vector3(0, 1.0, 0), 3.0)


func _show_card(p: Dictionary) -> void:
	_look_at_cup(14.0)
	var parts: Array[String] = []
	for g: String in p["strokes"]:
		parts.append("%s %d" % [_name(g), p["strokes"][g]])
	_hud.announce("Hole %d:  %s" % [p["hole"] + 1, "    ".join(parts)], 4.0)
	_update_text()
	await _pause(3.0)
	await _capture("card_%d" % (p["hole"] + 1))


func _show_result(r: Dictionary) -> void:
	var w: Array = r["winners"]
	var text := "A tie!" if w.size() > 1 else ("You win!" if w[0] == _me else "%s wins." % _name(w[0]))
	_hud.announce("%s\n%s" % [text, _totals(r["totals"])], 3600.0)
	_hud.line("Press Esc to quit.")
	await _pause(1.0)
	await _capture("result")


func _totals(t: Dictionary) -> String:
	var parts: Array[String] = []
	for g: String in t:
		parts.append("%s %d" % [_name(g), t[g]])
	return "    ".join(parts)


func _name(id: String) -> String:
	return id.capitalize()


func _pause(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


# --- the person's swing -------------------------------------------------------

func _start_aiming() -> void:
	_aiming = true
	_phase = Swing.AIMING
	_hud.meter_on = false
	_hud.meter_mark = -1.0
	_hud.hint.text = HELP
	_hud.show_swing(true)
	_aim_deg = 0.0
	_suggest_club()
	_look_from_ball(false)
	_update_aim()
	if _demo != "":
		_demo_swing()


func _ball() -> Array:
	return _shown.data["balls"][_me]["at"]


func _to_cup() -> float:
	return Vector2(_ball()[0], _ball()[1]).distance_to(_course().cup)


## How far the club goes from this lie at full power.
func _full() -> float:
	var lie := _course().surface(_ball()[0], _ball()[1])
	return float(_shown_rules.chart(_shown)[_club]["total"]) * float(GolfCourse.SURFACE[lie]["power"])


func _suggest_club() -> void:
	var d := _to_cup()
	_club = "putter"
	if _course().surface(_ball()[0], _ball()[1]) != "green":
		_club = "driver"
		for c in GolfPhysics.CLUB_NAMES:
			var was := _club
			_club = c
			if c == "putter" or _full() < d:
				_club = was
	_reach = clampf(d, 0.3, _full())


func _heading() -> float:
	return (_course().cup - Vector2(_ball()[0], _ball()[1])).angle() + deg_to_rad(_aim_deg)


func _update_aim() -> void:
	_reach = clampf(_reach, 0.3, _full())
	_view.show_aim(_ball(), _heading(), _reach, _full())
	_hud.club.text = "%s    %.*f m of %.0f    aim %+.1f°" % [_club.capitalize(), 1 if _reach < 20 else 0, _reach, _full(), _aim_deg]


func _look_from_ball(cut: bool) -> void:
	if _map:
		var mid := (Vector2(_ball()[0], _ball()[1]) + _course().cup) * 0.5
		var span := maxf(_to_cup(), 25.0)
		_view.look(GolfCourse.to_3d(mid.x - span * 0.45, span * 0.95, mid.y), GolfCourse.to_3d(mid.x, 0.0, mid.y), 5.0, cut)
		return
	var back := clampf(_to_cup() * 0.09, 3.2, 8.5)
	var dir := Vector2.from_angle(_heading())
	var from := Vector2(_ball()[0], _ball()[1]) - dir * back
	var h := _course().height(_ball()[0], _ball()[1])
	var target := Vector2(_ball()[0], _ball()[1]) + dir * back
	_view.look(GolfCourse.to_3d(from.x, h + back * 0.45, from.y), GolfCourse.to_3d(target.x, h + 0.2, target.y), 6.0, cut)


func _process(delta: float) -> void:
	_recheck_minds()
	_update_status()
	if not _aiming:
		return
	match _phase:
		Swing.AIMING:
			if _hud.chat.visible:
				return
			var turn := Input.get_axis("ui_left", "ui_right")
			var further := Input.get_axis("ui_down", "ui_up")
			if turn != 0.0 or further != 0.0:
				var fine := 0.25 if Input.is_key_pressed(KEY_SHIFT) else 1.0
				_aim_deg = wrapf(_aim_deg + turn * delta * 16.0 * fine, -180.0, 180.0)
				_reach += further * delta * maxf(_reach, 2.0) * 0.45 * fine
				_update_aim()
				_look_from_ball(false)
		Swing.POWER:
			_hud.meter_at += delta / METER_S
			if _hud.meter_at >= METER_TOP:  # held too long: full bar, and the way back starts
				_mark_power()
		Swing.TIMING:
			_hud.meter_at -= delta / METER_S * 1.1
			if _hud.meter_at <= -0.16:
				_hit()


func _press() -> void:
	match _phase:
		Swing.AIMING:
			_phase = Swing.POWER
			_hud.meter_on = true
			_hud.meter_at = 0.0
			_hud.meter_mark = -1.0
		Swing.POWER:
			if _hud.meter_at > 0.12:  # ignore a double tap
				_mark_power()
		Swing.TIMING:
			if _hud.meter_at < 0.35:
				_hit()


func _mark_power() -> void:
	_power = _reach / _full() * _hud.meter_at
	_hud.meter_mark = _hud.meter_at
	_phase = Swing.TIMING


func _hit() -> void:
	_phase = Swing.DONE
	_aiming = false
	_hud.meter_on = false
	_hud.show_swing(false)
	_view.hide_aim()
	var slip := _hud.meter_at * SLIP_DEG  # early is right, late is left
	_match.human.swing(_club, _aim_deg, clampf(_power, 0.005, 1.0), slip, _say)
	_say = ""


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	if k.keycode == KEY_ESCAPE:
		if _hud.chat.visible:
			_hud.close_chat()
		else:
			_match.runner.event_log.close()
			get_tree().quit()
	elif k.keycode == KEY_K:
		for g: WaiGuardedController in _match.guards.values():
			g.release()
	if _hud.chat.visible or not _aiming:
		return
	if k.keycode == KEY_SPACE:
		_press()
	elif _phase != Swing.AIMING:
		return
	elif k.keycode in [KEY_Q, KEY_E]:
		var i := GolfPhysics.CLUB_NAMES.find(_club) + (-1 if k.keycode == KEY_Q else 1)
		_club = GolfPhysics.CLUB_NAMES[posmod(i, GolfPhysics.CLUB_NAMES.size())]
		_reach = minf(_to_cup(), _full())
		_update_aim()
	elif k.keycode == KEY_TAB:
		_map = not _map
		_look_from_ball(false)
	elif k.keycode in [KEY_T, KEY_ENTER]:
		_hud.open_chat()
		get_viewport().set_input_as_handled()


# --- text ---------------------------------------------------------------------

func _update_text() -> void:
	var s := _shown.data
	var lie := _course().surface(_ball()[0], _ball()[1])
	var up := _course().height(_course().cup.x, _course().cup.y) - _course().height(_ball()[0], _ball()[1])
	var where_text := "%.1f m to the cup, %.1f m %s\nLie: %s%s" % [_to_cup(), absf(up), "up" if up >= 0 else "down", lie, _slope_text()]
	if s["balls"][_me]["done"]:
		where_text = "You are done with this hole."
	_hud.hole.text = "Hole %d of %d    par %d    round %d\n%s" % [
		s["hole"] + 1, s["holes"], s["layout"]["par"], s["round"], where_text]
	var rows: Array[String] = []
	for g: String in s["golfers"]:
		var b: Dictionary = s["balls"][g]
		var where := "in the cup" if b["holed"] else ("picked up" if b["done"] else "%.0f m left" % Vector2(b["at"][0], b["at"][1]).distance_to(_course().cup))
		var counted: bool = s["card"].size() > int(s["hole"])  # the hole is over and in the totals
		rows.append("%s    %d here, %d in all    %s" % [_name(g), b["strokes"], int(s["totals"][g]) + (0 if counted else int(b["strokes"])), where])
	_hud.scores.text = "\n".join(rows)
	var w := Vector2(s["wind"][0], s["wind"][1])
	_hud.sky.text = "Wind %.0f m/s %s" % [w.length(), _arrow(w)]
	var notes: Array[String] = []
	for k: String in s["physics"]:
		if not is_equal_approx(float(s["physics"][k]), 1.0):
			notes.append("%s × %.2f" % [k.replace("_", " ").capitalize(), s["physics"][k]])
	for k: String in s["rules"]:
		if float(s["rules"][k]) != float(GolfRules.TUNABLES[k][2]):
			notes.append("%s: %s%s" % [k.replace("_", " ").capitalize(), s["rules"][k], _unit(k)])
	for l: Dictionary in s["laws"]:
		notes.append("Law “%s”: %s" % [l["name"], l["tells_players"]])
	_hud.laws.text = "\n".join(notes) if not notes.is_empty() else "Normal golf rules. For now."


## Slope between ball and cup, near the green. The rival is told the same.
func _slope_text() -> String:
	var at := Vector2(_ball()[0], _ball()[1])
	if _to_cup() > 25.0 or _to_cup() < 0.1:
		return ""
	var mid := at.lerp(_course().cup, 0.5)
	var slope := _course().slope(mid.x, mid.y).rotated(-(_course().cup - at).angle()) * 100.0
	return "\nSlope: %.1f%% %s, falls %.1f%% to the %s" % [
		absf(slope.x), "uphill" if slope.x > 0 else "downhill", absf(slope.y), "left" if slope.y > 0 else "right"]


## Wind arrow as seen when facing the cup from the ball.
func _arrow(w: Vector2) -> String:
	if w.length() < 0.5:
		return "calm"
	var line := (_course().cup - Vector2(_ball()[0], _ball()[1])).angle()
	var i := posmod(roundi(wrapf(w.angle() - line, 0.0, TAU) / (TAU / 8.0)), 8)
	return ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"][i]


func _update_status() -> void:
	var parts: Array[String] = []
	for id: String in _match.guards:
		var g: WaiGuardedController = _match.guards[id]
		var word := {"unknown": "waking up", "online": "online", "standing_in": "out of reach, script stands in", "holding": "out of reach, waiting (K: go on without)"}[g.state] as String
		if g.is_deciding() and g.state == WaiGuardedController.ONLINE:
			word = "thinking…"
		parts.append("%s %s" % ["●" if g.state == WaiGuardedController.ONLINE else "○", "%s: %s" % [_name(id), word]])
	_hud.status.text = "    ".join(parts) if not parts.is_empty() else "Scripted rival and world"


# --- self-check ---------------------------------------------------------------

## Plays the person's part through the same three presses, using the script's choice.
func _demo_swing() -> void:
	var plan := GolfScriptPolicy.choose_swing(_shown_rules, _me, _shown).args
	_club = plan["club"]
	_aim_deg = plan["aim_deg"]
	_reach = float(plan["power"]) * _full()
	_update_aim()
	_look_from_ball(false)
	await _pause(0.8)
	await _capture("aim")
	_press()
	while _hud.meter_at < 0.99:
		await get_tree().process_frame
	_press()
	while _phase == Swing.TIMING and _hud.meter_at > 0.01:
		await get_tree().process_frame
	_press()


func _capture_later(what: String, seconds: float) -> void:
	await _pause(seconds)
	await _capture(what)


func _capture(what: String) -> void:
	if _demo == "":
		return
	await RenderingServer.frame_post_draw
	_demo_shots += 1
	get_viewport().get_texture().get_image().save_png("%s/%02d_%s.png" % [_demo, _demo_shots, what])
