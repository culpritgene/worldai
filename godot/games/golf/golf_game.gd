extends Node3D
## Golf on foot against an AI golfer, on a course an AI World may change between
## holes. Start it with tools/play_golf.sh.
##
## Everything drawn follows from the match's events and from where the bodies
## are. The person acts only through GolfMatch.act(), like every other actor.
##
## Environment: WAI_MIND_URL and WAI_MIND_TOKEN connect the AIs; without them
## scripts play. WAI_MATCH_DIR is where the match log and the pictures go.
## WAI_GOLF_CONFIG is another config file. WAI_GOLF_DEMO=<folder>
## plays by itself, saves screenshots there and quits (used to check the game).
##
## With no person in the config, two AI golfers play and this is a broadcast: the
## camera finds its own way, and the match can be filmed (tools/play_golf.sh record).

const RUN_MPS := 11.0
const JOG_MPS := 6.0
const METER_S := 1.15       # time for the bar to reach the planned power
const METER_TOP := 1.22
const SLIP_DEG := 26.0      # degrees off line per unit of missed timing
const RECHECK_S := 30.0
const YOU := Color(1.0, 0.86, 0.35)
const RIVAL := Color(0.45, 0.80, 1.0)
const WORLD := Color(0.80, 0.95, 0.72)
const BEAST := Color(1.0, 0.62, 0.45)
const LOOKS: Array[Dictionary] = [
	{"shirt": Color(0.72, 0.33, 0.20), "cap": Color(0.93, 0.91, 0.86), "Skin": Color(0.80, 0.62, 0.50)},
	{"shirt": Color(0.16, 0.40, 0.66), "cap": Color(0.98, 0.82, 0.30), "Hair": Color(0.80, 0.36, 0.14), "Skin": Color(0.72, 0.50, 0.38)},
]

enum Mode { WALK, AIM, POWER, TIMING, DOWN, THROUGH }

var _match: GolfMatch
var _me := ""
var _rival := ""
var _view := GolfView.new()
var _hud := GolfHud.new()
var _sound := GolfSound.new()
var _figures: Dictionary = {}       # golfer -> GolferFigure
var _steps: Dictionary = {}         # golfer -> footfalls heard
var _mode := Mode.WALK
var _t := 0.0                       # seconds in this mode
var _yaw := 0.0                     # camera, relative to the map
var _pitch := 0.28
var _club := "driver"
var _aim_deg := 0.0
var _reach := 0.0
var _power := 0.0
var _slip := 0.0
var _watching := ""                 # whose ball the camera follows
var _visit := {}                    # a place the World changed: {at, away, left}
var _world_words := ""
var _changes: Array[String] = []
var _twist_card := ""
var _was_turn := ""
var _eyes: Dictionary = {}          # golfer -> WaiEyes: what its mind is shown
var _spin := 0.0
var _curve := 0.0
var _show: GolfBroadcast            # instead of a person, when nobody plays by hand
var _filming := OS.has_feature("movie")
var _checked: Dictionary = {}       # actor_id -> msec of the last contact with its model
var _demo := OS.get_environment("WAI_GOLF_DEMO")
var _demo_shots := 0
var _demo_wait := 0.0


func _ready() -> void:
	var window := get_window()  # same layout on every screen, sharp on high-density ones
	window.title = "worldai golf"
	window.content_scale_size = Vector2i(1280, 720)
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	add_child(_view)
	add_child(_hud)
	add_child(_sound)
	if _demo != "":  # a self-check never makes a sound
		AudioServer.set_bus_mute(0, true)
		_sound.muted = true
	var log_dir := OS.get_environment("WAI_MATCH_DIR")
	if log_dir == "":
		log_dir = ProjectSettings.globalize_path("user://runs/golf_%d" % int(Time.get_unix_time_from_system()))
	DirAccess.make_dir_recursive_absolute(log_dir)
	var path := OS.get_environment("WAI_GOLF_CONFIG")
	var config := GolfMatch.load_config(path if path != "" else GolfMatch.CONFIG_PATH)
	if _demo == "":
		config["seed"] = int(Time.get_unix_time_from_system())
	var kept := FileAccess.open(log_dir.path_join("config.json"), FileAccess.WRITE)
	if kept:
		kept.store_string(JSON.stringify(config, "  "))
		kept.close()
	_sound.voices_on = config["game"].get("voices", true)
	_match = GolfMatch.build(self, config, OS.get_environment("WAI_MIND_URL"), OS.get_environment("WAI_MIND_TOKEN"))
	_me = _match.human if _match.human != "" else _match.rules.golfers[0]
	for g in _match.rules.golfers:
		if g != _me:
			_rival = g
	for g in _match.rules.golfers:
		if g != _match.human and _match.config["game"].get("actors", {}).get(g, {}).get("sees", false):
			_open_eyes(g, log_dir.path_join("seen"))
	_view.flights = _match.director.flights
	_view.clock = func() -> float: return _match.runner.sim_time
	_view.colours = {_me: YOU, _rival: RIVAL}
	for g: String in _match.places.bodies:
		var f := GolferFigure.make(_match.places.bodies[g], LOOKS[0 if g == _me else 1])
		add_child(f)
		_figures[g] = f
	_figures[_me].other = _figures[_rival]
	_figures[_rival].other = _figures[_me]
	_hud.leave_chosen.connect(_on_leave_chosen)
	_hud.said.connect(func(t: String) -> void: _match.act("talk", {}, t))
	_hud.line_shown.connect(func(who: String, text: String) -> void:
		if who != "You":
			_hud.hold_line(_sound.speak(_voice_of(who), text)))
	_view.ball_hit.connect(func(what: String, speed: float, at: Vector3) -> void: _sound.land(what, speed, at))
	if _match.human == "":
		_show = GolfBroadcast.new()
		_show.view = _view
		_show.match_ = _match
		_show.figures = _figures
		_match.runner.event_committed.connect(_show.on_event)
	if _filming:
		get_window().set_flag(Window.FLAG_NO_FOCUS, true)
		_sound.to_files = true
		_match.runner.time_mode = WaiMatchRunner.TimeMode.LOCKSTEP
		_match.runner.wait_in_place = func() -> void:
			if _match.client:
				_match.client.poll()
			OS.delay_msec(4)
	_match.runner.event_committed.connect(_on_event)
	var log_path := log_dir.path_join("match.jsonl")
	_match.runner.event_log.open(log_path)
	print("match log: ", log_path)
	set_process(false)
	await _check_minds()
	_match.runner.run_match()
	await get_tree().physics_frame
	set_process(true)
	if _demo == "" and _show == null:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## An AI golfer's own camera, of the same kind as the person's.
func _open_eyes(golfer: String, folder: String) -> void:
	var state := _match.runner.state
	var layer := GolfView.EYES_LAYER + _eyes.size()
	var eyes := WaiEyes.make(func() -> Transform3D:
		_marks_for(golfer, layer)
		return _behind(golfer, GolfObservation.view_heading(_match.rules, golfer, state), 0.28), func() -> String:
		return GolfObservation.view_caption(_match.rules, golfer, state))
	eyes.at_once = _filming
	eyes.camera.far = 900.0
	eyes.camera.set_cull_mask_value(GolfView.PERSON_LAYER, false)
	for i in 4:
		eyes.camera.set_cull_mask_value(GolfView.EYES_LAYER + i, GolfView.EYES_LAYER + i == layer)
	eyes.save_to = folder
	add_child(eyes)
	_eyes[golfer] = eyes
	_view.eyes.append(eyes.camera)
	(_match.runner.actors[golfer] as WaiActor).eyes = eyes


## Ask every AI for a real answer before play, so nobody tees off in a dead world.
func _check_minds() -> void:
	if _match.client == null:
		return
	_match.client.health.connect(_on_health)
	_hud.show_card("Waking up %s…" % " and ".join(_match.guards.keys().map(func(id: String) -> String: return id.capitalize())))
	var t0 := Time.get_ticks_msec()
	while not _match.client.is_reachable() and Time.get_ticks_msec() - t0 < 10000:
		await _breathe()
	for id: String in _match.guards:
		_match.client.check_health(id, _match.minds[id], true)
	while _match.guards.values().any(func(g: WaiGuardedController) -> bool: return g.state == WaiGuardedController.UNKNOWN) and Time.get_ticks_msec() - t0 < 75000:
		await _breathe()
	_hud.dismiss()


## Let the minds answer. A film stands still meanwhile, so that nobody has to watch it.
func _breathe() -> void:
	if _filming:
		_match.runner.wait_in_place.call()
	else:
		await get_tree().process_frame


func _on_health(id: String, deep: bool, ok: bool, detail: String) -> void:
	if not deep or not _match.guards.has(id):
		return
	_checked[id] = Time.get_ticks_msec()
	(_match.guards[id] as WaiGuardedController).report(ok, detail)
	print("health %s: %s (%s)" % [id, "ok" if ok else "lost", detail])


## While a mind is lost, keep trying it; while the person ponders, make sure the
## World is still there before it is needed.
func _recheck_minds() -> void:
	if _match.client == null or _s().get("over", false):
		return
	var idle_s: float = float(_match.config["game"].get("idle_check_s", 180))
	for id: String in _match.guards:
		var g: WaiGuardedController = _match.guards[id]
		if g.is_deciding() or g.state == WaiGuardedController.UNKNOWN:
			_checked[id] = Time.get_ticks_msec()
			continue
		if idle_s <= 0.0 and g.state == WaiGuardedController.ONLINE:
			continue
		var wait := idle_s if g.state == WaiGuardedController.ONLINE else RECHECK_S
		if Time.get_ticks_msec() - int(_checked.get(id, 0)) > wait * 1000.0:
			_checked[id] = Time.get_ticks_msec()
			_match.client.check_health(id, _match.minds[id], true)


# --- short names ---------------------------------------------------------------

func _s() -> Dictionary:
	return _match.runner.state.data


func _course() -> GolfCourse:
	return _match.rules.course(_match.runner.state)


func _body(id: String) -> GolfBody:
	return _match.places.bodies[id]


func _name(id: String) -> String:
	return "You" if id == _match.human else id.capitalize()


func _voice_of(who: String) -> String:
	for i in _match.rules.golfers.size():
		if who == _name(_match.rules.golfers[i]):
			return "golfer" if _match.human != "" or i == 0 else "golfer_2"
	return "world" if who == _name(_match.rules.world_id) else "creature"


## The verb after a golfer's name: "You walk", "Birdie walks".
func _does(id: String, verb: String) -> String:
	return "%s %s" % [_name(id), verb if id == _match.human else verb + "s"]


func _my_turn() -> bool:
	return _match.rules.turn(_match.runner.state) == _me


func _ball() -> Vector2:
	return GolfRules.ball_at(_match.runner.state, _me)


func _to_cup() -> float:
	return _ball().distance_to(_course().cup)


# --- what the match reports ------------------------------------------------------

func _on_event(e: WaiEvent) -> void:
	var p := e.payload
	match e.type:
		"golf.match_set_up":
			_show_course()
			_yaw = _course().axis
			_place_camera(0.0, true)
		"golf.hole_started":
			_show_course()
			_view.clear_trails()
			_view.show_creatures(_match.director.creatures)
			for c in _match.director.creatures:
				if not c.bodiless() and _show == null:
					_visit = {"at": c.at, "away": 7.0 + c.size * 3.0, "left": 4.0}
			_sound.set_wind(Vector2(_s()["wind"][0], _s()["wind"][1]).length())
			if _show == null and _twist_card == "" and int(p["hole"]) == 0:
				_hud.show_card("Hole 1. Press F to walk up to your ball and take your stance.", 9.0)
			_later("hole_%d" % (int(p["hole"]) + 1), 2.0)
		"golf.changed" when _s()["phase"] == "play":  # by something the World wrote
			_hud.tell("%s: %s" % [p.get("by", "The World"), _describe(p["change"])])
			_sound.set_wind(Vector2(_s()["wind"][0], _s()["wind"][1]).length())
		"golf.changed":
			_changes.append(_describe(p["change"]))
			if p["change"].has("along"):
				var c: Dictionary = p["change"]
				_visit = {"at": Vector2(c["along"], c["right"]), "away": maxf(12.0, float(c.get("radius", c.get("size", 6.0))) * 2.2), "left": 4.5}
			elif p["change"].get("rule") == "cup_radius":
				_visit = {"at": _course().cup, "away": 9.0, "left": 4.5}
			if _show and not _visit.is_empty():
				if p["change"]["op"] != "write_code":  # those are looked at once they are there
					_show.visits.append(_visit)
				_visit = {}
		"golf.change_refused" when typeof(e.visibility) == TYPE_ARRAY:
			pass  # the World mends it and tries again
		"golf.change_refused":
			var c: Variant = p["change"]
			_changes.append("(“%s” did not happen: %s.)" % [str(c.get("name", c.get("op", "a change"))) if typeof(c) == TYPE_DICTIONARY else "A change", p["reason"]])
		"golf.world_acted":
			_show_world()
		"golf.shot":
			_view.clear_trails()
			_sound.hit(p["club"], p["power"], _figures[e.actor].global_position)
			if e.actor == _match.human and float(p["power"]) * float(_match.rules.chart(_match.runner.state)[p["club"]]["total"]) > 25.0:
				_watching = _me
				_later("flight", 1.3)
			elif e.actor == _rival:
				_later("rival_shot", 0.15)
		"golf.ball_at_rest":
			_on_landed(e.actor)
			_remark(e.actor, p)
		"golf.ball_knocked":
			var whose: String = "your" if p["ball"] == _match.human else ("their own" if p["ball"] == e.actor else p["ball"].capitalize() + "'s")
			if p["how"] == "kick":
				_hud.tell("%s %s ball. That costs a stroke." % [_does(e.actor, "kick"), "your own" if e.actor == _match.human and p["ball"] == e.actor else whose])
				_sound.play("knock", _view.ball(p["ball"]))
				if p["ball"] == _match.human or e.actor == _match.human:
					_watching = _match.human if p["ball"] == _match.human else ""
				if p["ball"] == _match.human:
					_leave_stance()
			elif not str(p["how"]).ends_with("_ball"):
				_hud.tell("%s moves %s ball!" % [p["how"], whose])
		"golf.ball_struck":
			_hud.tell("%s hit by %s ball." % ["You are" if p["golfer"] == _match.human else _name(p["golfer"]) + " is", "your" if e.actor == _match.human else _name(e.actor) + "'s"])
		"golf.felled":
			_sound.play("thud", _figures[p["golfer"]].global_position, 2.0)
			if p["golfer"] == _match.human:
				_leave_stance()
			if p["how"] != "hit":
				_hud.tell("%s %s %s!" % [p["by"], {"swallowed": "swallows", "burnt": "burns", "knocked_down": "knocks down"}[p["how"]], "you" if p["golfer"] == _match.human else _name(p["golfer"])])
		"golf.back_up":
			if e.actor == _match.human:
				_hud.tell("Back on your feet.")
		"golf.creature_said":
			if _hud.lines_waiting() < 2:
				_hud.subtitle(p["name"], p["text"], BEAST)
		"golf.creature_did":
			var figure := _view.creature_figure(p["name"])
			var there := figure.global_position if figure else Vector3.INF
			match p["what"]:
				"fire":
					_sound.play("fire", there, 4.0)
					if figure:
						figure.breathe(p["reach"])
				"sound": _sound.play(p["sound"], there, 4.0)
				"vanish":
					_sound.play("whoosh", there)
					_hud.tell("%s is gone." % p["name"])
			_later("creature_%s" % p["what"], 0.35)
		"golf.club_hit_creature", "golf.ball_hit_creature":
			var hurt := _view.creature_figure(p["name"])
			_sound.play("boing", hurt.global_position if hurt else Vector3.INF, 0.0)
			_hud.tell("%s %s %s." % [_does(e.actor, "hit"), p["name"], "with the ball" if e.type == "golf.ball_hit_creature" else "with a club"])
		"golf.fined":
			_hud.tell("%s: %+d stroke for %s." % [p["by"], p["strokes"], "you" if p["golfer"] == _match.human else _name(p["golfer"])])
		"golf.went_through_portal":
			_sound.play("whoosh", _figures[e.actor].global_position)
		"golf.code_broke":
			_view.show_creatures(_match.director.creatures)
			_hud.tell("%s breaks down." % p["name"])
		"golf.time_up":
			_hud.tell("This hole took too long. Unfinished balls are picked up.")
			for g: String in p["strokes"]:
				_view.place_ball(g, _s()["balls"][g]["at"], false)
		"mind.note":
			if _show and e.actor in _match.rules.golfers:
				_hud.show_thought(_name(e.actor), p["note"])
		"golf.conceded":
			_view.place_ball(p["to"], _s()["balls"][p["to"]]["at"], false)
			_hud.tell("%s %s the putt." % [_does(e.actor, "give"), "you" if p["to"] == _match.human else _name(p["to"])])
			if p["to"] == _match.human:
				_leave_stance()
		"actor.saw":
			_seen_file = p["picture"]
		"golf.swung":
			_sound.play("whoosh", _figures[e.actor].global_position, -10.0)
		"golf.gestured":
			if e.actor == _rival:
				_later("gesture_%s" % p["gesture"], 0.7)
		"actor.said":
			if e.actor == _match.rules.world_id:
				_world_words = p["text"]
			else:
				_hud.subtitle(_name(e.actor), p["text"], _view.colours[e.actor])
		"actor.unreachable":
			_hud.remember("%s is out of reach: %s" % [_name(e.actor), p.get("reason", "no contact")])
		"golf.law_broke":
			_hud.tell("The law “%s” broke and no longer counts." % p["name"])
		"golf.hole_ended":
			_view.show_creatures(_match.director.creatures)
			_show_hole_card(p)
		"match.ended":
			_show_result(p["result"])


func _show_course() -> void:
	var s := _s()
	_view.show_course(_course(), _match.rules.current_hole(_match.runner.state), float(s["rules"]["cup_radius"]))
	for g: String in s["golfers"]:
		_view.place_ball(g, s["balls"][g]["at"], not s["balls"][g]["done"])


## The World did something, or chose not to. Nothing happened: at most a line.
func _show_world() -> void:
	if _changes.is_empty():
		if _world_words != "":
			_hud.subtitle(_name(_match.rules.world_id), _world_words, WORLD)
	else:
		var text := "The World changes the next hole\n\n" + "\n".join(_changes)
		if _world_words != "":
			_hud.subtitle(_name(_match.rules.world_id), _world_words, WORLD)
		_twist_card = text
		if _show:  # the score of the last hole stays up for a moment first
			get_tree().create_timer(GolfBroadcast.CARD_S).timeout.connect(_hud.show_card.bind(text, clampf(GolfHud.read_s(text), 8.0, 16.0)))
		else:
			_hud.show_card(text + "\n\nSpace to continue")
		_hud.remember("World: " + "; ".join(_changes))
		_sound.play("world")
		_show_course()
		_later("world_change", 2.0)
	_changes.clear()
	_world_words = ""


func _describe(c: Dictionary) -> String:
	match c["op"]:
		"raise": return "A %s rises, %.0f m high." % ["hill", c["height"]] if c["height"] > 0 else "The ground sinks by %.0f m." % -c["height"]
		"paint": return "A patch of %s, %.0f m across." % [c["surface"], c["radius"] * 2.0]
		"place": return "A new %s." % c["object"]
		"remove": return "Something is gone."
		"move_cup": return "The cup has moved."
		"wind": return "The wind blows at %.0f m/s." % c["speed"]
		"physics": return "%s is %.1f times normal." % [str(c["what"]).replace("_", " ").capitalize(), c["value"]]
		"rule": return "%s is now %s%s." % [str(c["rule"]).replace("_", " ").capitalize(), c["value"], _unit(c["rule"])]
		"write_law": return "New law, “%s”: %s" % [c["name"], c["tells_players"]]
		"write_code": return "%s: %s" % [c["name"], c["tells_players"]]
		"dismiss": return "%s is gone." % c["name"]
	return str(c["op"])


static func _unit(rule: String) -> String:
	return " m" if rule == "cup_radius" else " strokes"


func _on_landed(g: String) -> void:
	var b: Dictionary = _s()["balls"][g]
	if b["holed"]:
		_sound.play("cup", _view.ball(g))
		if int(b["strokes"]) <= int(_course().hole["par"]):
			_sound.play("applause", Vector3.INF, -8.0)
	_view.place_ball(g, b["at"], not b["done"])
	if _watching == g and _show == null:
		_visit = {"at": GolfCourse.to_map(_view.ball(g)), "away": 9.0, "left": 1.3, "near": true}
		_watching = ""
		_yaw = (_ball() - _body(_me).at()).angle()


## One plain sentence about a finished shot.
func _remark(g: String, p: Dictionary) -> void:
	var me := g == _match.human
	var b: Dictionary = _s()["balls"][g]
	var end := "%s left." % _metres(p["to_cup"])
	match p["outcome"]:
		"holed": end = "In the cup, %d stroke%s." % [b["strokes"], "" if b["strokes"] == 1 else "s"]
		"lava": end = "Burnt in the lava. %s again from the same spot." % ("Play" if me else "Plays")
		"water": end = "In the water. %s again from the same spot." % ("Play" if me else "Plays")
		"out": end = "Off the course. %s again from the same spot." % ("Play" if me else "Plays")
		_:
			if b["done"]:
				end = "%d strokes, the most a hole can cost." % b["strokes"]
			elif p["surface"] in ["sand", "rough", "ice", "mud", "gravel", "deep_rough", "boost"]:
				end = "On %s, %s left." % [str(p["surface"]).replace("_", " "), _metres(p["to_cup"])]
	_hud.tell(end if me else "%s: %s" % [_name(g), end])


static func _metres(d: float) -> String:
	return "%.1f m" % d if d < 10.0 else "%.0f m" % d


func _show_hole_card(p: Dictionary) -> void:
	_twist_card = ""
	var parts: Array[String] = []
	for g: String in p["strokes"]:
		parts.append("%s %d" % [_name(g), p["strokes"][g]])
	_hud.show_card("Hole %d\n%s" % [p["hole"] + 1, "      ".join(parts)], 6.0)
	_later("card", 0.5)


func _show_result(r: Dictionary) -> void:
	var w: Array = r["winners"]
	var text := "A tie!" if w.size() > 1 else ("You win!" if w[0] == _match.human else "%s wins." % _name(w[0]))
	var parts: Array[String] = []
	for g: String in r["totals"]:
		parts.append("%s %d" % [_name(g), r["totals"][g]])
	_hud.show_card("%s\n%s" % [text, "      ".join(parts)])
	_hud.hint.text = "Esc  quit"
	_sound.play("applause")
	if _filming:
		await get_tree().create_timer(7.0).timeout
		get_tree().quit()
	if _demo != "":
		await get_tree().create_timer(1.0).timeout
		await _capture("result")
		get_tree().quit()


# --- every frame ----------------------------------------------------------------

func _process(delta: float) -> void:
	_recheck_minds()
	if _filming and not DisplayServer.window_can_draw():
		RenderingServer.force_draw(false)  # filming goes on behind other windows
	if _s().is_empty():
		return
	_t += delta
	if not _s()["over"]:
		if _show:
			_look_around()
		else:
			_turn_bell()
		if _show:
			pass
		elif _mode == Mode.WALK:
			_idle(delta)
		else:
			_swing_step(delta)
	_place_camera(delta)
	_footsteps()
	_marks()
	_text()
	if _demo != "" and not _s()["over"] and _show == null:
		_demo_play(delta)


func _physics_process(delta: float) -> void:
	if _s().is_empty() or _mode != Mode.WALK or _show:
		return
	if (_match.runner.actors[_me] as WaiActor).behaviors.running() == "jump":
		return
	var body := _body(_me)
	if body.is_down():
		return
	var auto := (_match.runner.actors[_me] as WaiActor).behaviors
	var way := Vector2.ZERO
	if not _hud.chat.visible:
		way = Vector2(_axis(KEY_S, KEY_W), _axis(KEY_A, KEY_D))
	if way != Vector2.ZERO:
		auto.interrupt("person")
		way = way.normalized().rotated(_yaw)
		body.max_speed = RUN_MPS if Input.is_key_pressed(KEY_SHIFT) else JOG_MPS
		body.careful = body.max_speed < RUN_MPS  # at a run one kicks what lies in the way
		body.drive(GolfCourse.to_3d(way.x, 0, way.y) * body.max_speed, delta)
	elif auto.current == null:
		body.halt()
	else:
		body.careful = true
	var rival := _body(_rival)  # face whoever is close, when there is nothing else to do
	if (_match.runner.actors[_rival] as WaiActor).behaviors.current == null and is_nan(rival.look) and rival.at().distance_to(body.at()) < 15.0:
		rival.face(body.at(), delta)


static func _axis(less: Key, more: Key) -> float:
	return float(Input.is_physical_key_pressed(more)) - float(Input.is_physical_key_pressed(less))


## A soft chime when it becomes your turn.
func _turn_bell() -> void:
	var now := _match.rules.turn(_match.runner.state)
	if now == _me and _was_turn != _me:
		_sound.play("turn")
	_was_turn = now


## On foot: turn the camera with the arrow keys, and step up to the ball on arrival.
func _idle(delta: float) -> void:
	_look_around()
	if _hud.chat.visible:
		return
	_yaw += _axis(KEY_LEFT, KEY_RIGHT) * delta * 2.0
	_pitch = clampf(_pitch + _axis(KEY_DOWN, KEY_UP) * delta, -0.1, 1.2)
	if _heading_for_ball and (_match.runner.actors[_me] as WaiActor).behaviors.current == null and _my_turn():
		_heading_for_ball = false
		if _near_ball():
			_take_stance()


func _look_around() -> void:
	for g: String in _figures:
		_figures[g].looking = _body(g).at().distance_to(_body(_me if g == _rival else _rival).at()) < 12.0 and _body(g).speed_now < 0.2 and is_nan(_body(g).look)


var _heading_for_ball := false
var _seen_file := ""


func _near_ball() -> bool:
	return _body(_me).at().distance_to(_ball()) < 3.5


## F: walk to the ball (or the next tee) and take your stance when it is your turn.
func _go() -> void:
	var owes := _match.rules.owes_shot(_match.runner.state, _me)
	if owes and _my_turn() and _near_ball():
		_take_stance()
		return
	_body(_me).max_speed = RUN_MPS if Input.is_key_pressed(KEY_SHIFT) else JOG_MPS + 1.5
	var args := {"target": "tee", "arrive_distance": 3.0}
	if owes:
		var p := _course().on_ground(_ball())
		args = {"x": p.x, "z": p.z, "arrive_distance": 2.0}
		_heading_for_ball = true
	elif _s()["phase"] == "play":
		args = {"target": "cup", "arrive_distance": 5.0}
	_yaw = (_ball() if owes else _course().tee if _s()["phase"] == "break" else _course().cup).angle_to_point(_body(_me).at()) + PI
	_match.runner.submit(WaiIntent.start("go_to", args), _me, "human")


## Space on foot: up, or forward when walking.
func _jump() -> void:
	var body := _body(_me)
	var args := {"height_m": 0.6}
	if body.speed_now > 1.0:
		args["distance_m"] = 3.5 if body.speed_now > JOG_MPS + 1.0 else 2.2
	_match.runner.submit(WaiIntent.start("jump", args), _me, "human")


## C: kick the nearest ball, the way the camera looks.
func _kick() -> void:
	var best := ""
	for g in _match.rules.golfers:
		if _match.director.can_knock(g) and (best == "" or _match.director.ball_position(g).distance_to(_body(_me).at()) < _match.director.ball_position(best).distance_to(_body(_me).at())):
			best = g
	if best == "" or _match.director.ball_position(best).distance_to(_body(_me).at()) > 3.0:
		_hud.tell("No ball to kick here. On the tee they stay put until they are hit.")
		return
	var there := GolfCourse.to_map(_view.ball(best)) + Vector2.from_angle(_yaw) * 10.0
	var p := GolfCourse.to_3d(there.x, 0, there.y)
	_body(_me).careful = true
	_match.runner.submit(WaiIntent.start("kick", {"ball": best, "power": 1.0, "x": p.x, "z": p.z}), _me, "human")


## X: a swing at nothing, the way the camera looks.
func _swing_freely() -> void:
	if _my_turn() and _body(_me).at().distance_to(_ball()) <= GolfSwing.REACH_M:
		_hud.tell("F takes your stance for the real stroke.")
		return
	var to := _body(_me).at() + Vector2.from_angle(_yaw) * 10.0
	var there := GolfCourse.to_3d(to.x, 0, to.y)
	_match.runner.submit(WaiIntent.start("swing", {"club": _club, "power": 0.7, "x": there.x, "z": there.z}), _me, "human")


func _footsteps() -> void:
	for g: String in _figures:
		var n := int(_figures[g].step)
		if n != int(_steps.get(g, 0)):
			_steps[g] = n
			if n % 2 == 1:
				continue  # every other step is enough
			_sound.footstep(_figures[g].global_position)


func _place_camera(delta: float, cut: bool = false) -> void:
	var c := _course()
	if Input.is_key_pressed(KEY_TAB) and _demo == "" or _demo_map:
		var mid := (c.tee + c.cup) * 0.5
		var span := maxf(c.tee.distance_to(c.cup), 60.0)
		var from := mid - Vector2.from_angle(c.axis) * span * 0.35
		_view.look(GolfCourse.to_3d(from.x, span * 0.95, from.y), GolfCourse.to_3d(mid.x, 0, mid.y), 7.0)
		return
	if _show:
		if cut:
			_view.look(c.on_ground(c.tee) + Vector3(9, 6, 9), c.on_ground(c.tee), 4.0, true)
		_show.step(delta)
		return
	if _mode == Mode.THROUGH and (_t < 0.9 or _watching == "") and _visit.is_empty():
		return  # see the swing through before following the ball
	if not _visit.is_empty() and not _visit.has("near") and _view.is_flying(_me):
		_visit = {}
	if _watching != "" and _view.is_flying(_watching):
		_view.chase(_watching)
		return
	if not _visit.is_empty():
		_visit["left"] -= delta
		var at := c.on_ground(_visit["at"])
		var away: float = _visit["away"]
		if not _visit.has("near"):
			_view.look(at + Vector3(away * 0.35, away * 0.7, away), at, 3.0)
		if _visit["left"] <= 0.0:
			_visit = {}
		return
	if _mode != Mode.WALK:
		var back := clampf(_to_cup() * 0.07, 3.4, 6.0)
		var dir := Vector2.from_angle(_heading())
		var from := _ball() - dir * back + dir.orthogonal() * 0.5
		var target := _ball() + dir * back * 0.75
		var h := c.height(_ball().x, _ball().y)
		_view.look(GolfCourse.to_3d(from.x, h + back * 0.5, from.y), GolfCourse.to_3d(target.x, h + 0.1, target.y), 6.0, cut)
		return
	var at := _behind(_me, _yaw, _pitch, cut)
	_view.look(at.origin, at.origin - at.basis.z, 12.0, cut)


## Where a camera floats that looks over a golfer's shoulder.
func _behind(golfer: String, yaw: float, pitch: float, on_body: bool = false) -> Transform3D:
	var c := _course()
	var head: Vector3 = _figures[golfer].head_position() if not on_body else c.on_ground(_body(golfer).at()) + Vector3(0, 1.65, 0)
	var forward := Vector2.from_angle(yaw)
	var look_dir := GolfCourse.to_3d(forward.x, 0, forward.y)
	var side := look_dir.cross(Vector3.UP)
	var from := head
	for away: float in [4.6, 3.4, 2.4, 1.6]:  # come closer rather than look through leaves
		from = head - look_dir * away * cos(pitch) + Vector3.UP * (away * sin(pitch) + 0.35) + side * 0.7
		if not _in_leaves(from):
			break
	from.y = maxf(from.y, c.height(-from.z, from.x) + 0.5)
	return Transform3D(Basis.IDENTITY, from).looking_at(head + look_dir * 3.0 + side * 0.7 - Vector3.UP * pitch)


func _in_leaves(p: Vector3) -> bool:
	var at := GolfCourse.to_map(p)
	for o: Dictionary in _course().objects_near(at.x, at.y):
		if o["object"] == "tree":
			var size: float = o["size"]
			var middle := _course().on_ground(Vector2(o["along"], o["right"])) + Vector3(0, size * 0.66, 0)
			if p.distance_to(middle) < size * 0.4 + 0.4 or at.distance_to(Vector2(o["along"], o["right"])) < size * 0.05 + 0.5:
				return true
	return false


## Floating words: your ball, the flag, and the rival when they are far or thinking.
func _marks() -> void:
	if _show:
		_broadcast_marks()
		return
	var me := _body(_me).at()
	var c := _course()
	var far := me.distance_to(_ball())
	var owes := _match.rules.owes_shot(_match.runner.state, _me) and not _view.is_flying(_me)
	var clear := not (_hud.has_card() and _twist_card != "")
	_view.mark("ball", _view.ball(_me) + Vector3(0, 1.2, 0), "your ball  %s" % _metres(far) if owes and far > 4.0 and _mode == Mode.WALK else "", YOU, -45.0)
	var next := c.tee if _s()["phase"] == "break" else c.cup
	var d := (me if _mode == Mode.WALK else _ball()).distance_to(next)
	_view.mark("goal", c.on_ground(next) + Vector3(0, 5.2 if _s()["phase"] == "play" else 2.6, 0), "%s  %s" % ["next tee" if _s()["phase"] == "break" else "flag", _metres(d)] if d > 12.0 and clear and not _s()["over"] else "", Color(1, 1, 1, 0.9), 45.0)
	var rival := _body(_rival).at()
	var thinking: bool = _match.guards.has(_rival) and _match.runner.is_deciding(_rival)
	_figures[_rival].tag("…" if thinking else "")
	_view.mark("rival", _figures[_rival].global_position + Vector3(0, 2.6, 0), "%s  %s" % [_name(_rival), _metres(me.distance_to(rival))] if me.distance_to(rival) > 14.0 else "", RIVAL)


func _broadcast_marks() -> void:
	var c := _course()
	for g: String in _figures:
		var far := _view.camera.global_position.distance_to(_figures[g].global_position)
		_view.mark("who_" + g, _figures[g].global_position + Vector3(0, 2.25, 0), _name(g) if far < 70.0 and _body(g).swallowed == null else "", _view.colours[g])
	for k in _match.director.creatures:
		var f := _view.creature_figure(k.name)
		if f:
			_view.mark("beast_" + k.name, f.global_position + Vector3(0, k.size * 2.6 + 0.4, 0), k.name if k.is_there() else "", BEAST)
	_view.mark("goal", c.on_ground(c.cup) + Vector3(0, 5.2, 0), "%s" % _metres(_view.camera.global_position.distance_to(c.on_ground(c.cup))) if _s()["phase"] == "play" and _view.camera.global_position.distance_to(c.on_ground(c.cup)) > 25.0 else "", Color(1, 1, 1, 0.9), 45.0)


## The same kind of words for an AI golfer, seen only in its own picture.
func _marks_for(golfer: String, layer: int) -> void:
	var c := _course()
	var from := _body(golfer).at()
	for g: String in _figures:
		var own := g == golfer
		var there := GolfCourse.to_map(_view.ball(g)) if _view.has_ball(g) else from
		var shown := _view.has_ball(g) and _match.rules.owes_shot(_match.runner.state, g) and from.distance_to(there) > 1.5
		_view.mark("%s_sees_ball_%s" % [golfer, g], c.on_ground(there) + Vector3(0, 1.2, 0), "%s  %s" % ["your ball" if own else g + "_ball", _metres(from.distance_to(there))] if shown else "", _view.colours[g], -45.0 if own else -90.0, layer)
		if not own:
			_view.mark("%s_sees_%s" % [golfer, g], _figures[g].global_position + Vector3(0, 2.3, 0), g if _body(g).swallowed == null else "", _view.colours[g], 0.0, layer)
	for k in _match.director.creatures:
		_view.mark("%s_sees_%s" % [golfer, k.name], GolfCourse.to_3d(k.middle().x, k.middle().y + k.size * 1.6, k.middle().z), k.name if k.is_there() else "", BEAST, 0.0, layer)
	var goal := c.tee if _s()["phase"] == "break" else c.cup
	_view.mark("%s_sees_goal" % golfer, c.on_ground(goal) + Vector3(0, 5.2 if _s()["phase"] == "play" else 2.6, 0), "%s  %s" % ["next tee" if _s()["phase"] == "break" else "cup", _metres(from.distance_to(goal))], Color(1, 1, 1, 0.9), 45.0, layer)


func _text() -> void:
	var s := _s()
	var hole := _match.rules.current_hole(_match.runner.state)
	_hud.hole.text = "Hole %d of %d     par %d     %d m" % [hole + 1, s["holes"], _course().hole["par"], roundi(_course().tee.distance_to(_course().cup))]
	var rows: Array[String] = []
	for g: String in s["golfers"]:
		var here: int = s["balls"][g]["strokes"] if s["phase"] == "play" else 0
		rows.append("%s  %d%s" % [_name(g), s["totals"][g] + here, "  (%d here)" % here if here > 0 else ""])
	_hud.scores.text = "      ".join(rows)
	var w := Vector2(s["wind"][0], s["wind"][1])
	var notes: Array[String] = []
	for k: String in s["physics"]:
		if not is_equal_approx(float(s["physics"][k]), 1.0):
			notes.append("%s × %.1f" % [k.replace("_", " ").capitalize(), s["physics"][k]])
	for k: String in s["rules"]:
		if float(s["rules"][k]) != float(GolfRules.normal_rules(s["layout"])[k]):
			notes.append("%s: %s%s" % [k.replace("_", " ").capitalize(), s["rules"][k], _unit(k)])
	for l: Dictionary in s["laws"]:
		notes.append(l["tells_players"])
	for t: Dictionary in s["things"]:
		if s["phase"] == "play" and not t.has("broken"):
			notes.append("%s: %s" % [t["name"], t["tells_players"]])
	if not _view.is_flying(_me):
		_hud.show_sky("Wind %.0f m/s  %s" % [w.length(), _arrow(w)] if w.length() >= 0.5 else "No wind", "\n".join(notes))
	_hud.show_journal((Input.is_key_pressed(KEY_TAB) and _demo == "") or _demo_map)
	var lost: Array[String] = []
	for id: String in _match.guards:
		var g: WaiGuardedController = _match.guards[id]
		if g.state == WaiGuardedController.STANDING_IN:
			lost.append("%s is out of reach; a script stands in" % _name(id))
		elif g.state == WaiGuardedController.HOLDING:
			lost.append("%s is out of reach; waiting (K: go on without)" % _name(id))
	_hud.status.text = "\n".join(lost)
	if not s["over"]:
		_hud.hint.text = _hint()


## One line: what you can do right now.
func _hint() -> String:
	if _show:
		return ""
	if _hud.chat.visible:
		return "Enter  say it      Esc  never mind"
	match _mode:
		Mode.AIM: return "A D  aim      W S  distance      Q E  club      Z C  curve      R B  spin      Space  swing      F  away"
		Mode.POWER: return "Space  when the bar reaches green, for the distance you planned"
		Mode.TIMING: return "Space  when it is back at blue, to hit it straight"
		Mode.DOWN, Mode.THROUGH: return ""
	var parts: Array[String] = []
	var st := _match.runner.state
	if _s()["phase"] == "break":
		parts.append("F  walk to the next tee")
	elif _match.rules.owes_shot(st, _me):
		if not _near_ball():
			parts.append("F  walk to your ball")
		elif _my_turn():
			parts.append("F  take your stance")
		else:
			parts.append("%s plays first" % _name(_rival))
	else:
		parts.append("%s is still playing" % _name(_rival))
	if _match.rules.can_concede_to(st, _me) != "":
		parts.append("G  give %s the putt" % _name(_rival))
	parts.append("T  talk")
	if _body(_me).at().distance_to(_body(_rival).at()) < 12.0:
		parts.append("1 wave  2 cheer  3 laugh  4 shrug  5 bow  6 high five  7 dance")
	else:
		parts.append("WASD  walk      Space  jump      X  swing      C  kick      Tab  map      V  Birdie's view")
	return "      ".join(parts)


## Wind arrow as seen when facing the flag.
func _arrow(w: Vector2) -> String:
	var line := (_course().cup - (_ball() if _s()["phase"] == "play" else _course().tee)).angle()
	return ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"][posmod(roundi(wrapf(w.angle() - line, 0.0, TAU) / (TAU / 8.0)), 8)]


# --- the person's swing -----------------------------------------------------------

func _set_mode(m: Mode) -> void:
	_mode = m
	_t = 0.0


func _take_stance() -> void:
	if _body(_me).is_down():
		return
	(_match.runner.actors[_me] as WaiActor).behaviors.interrupt("person")
	_heading_for_ball = false
	_hud.dismiss()
	_visit = {}
	_view.clear_trails()
	_set_mode(Mode.AIM)
	_hud.meter_on = false
	_hud.meter_mark = -1.0
	_hud.show_swing(true)
	_aim_deg = 0.0
	_spin = 0.0
	_curve = 0.0
	_suggest_club()
	_update_aim()


func _leave_stance() -> void:
	if _mode == Mode.WALK:
		return
	_set_mode(Mode.WALK)
	_hud.show_swing(false)
	_view.hide_aim()
	_body(_me).addressing = false
	_body(_me).swing = 0.0
	_yaw = _heading()


## How far the club goes from this lie at full power.
func _full() -> float:
	var lie := _course().surface(_ball().x, _ball().y)
	return float(_match.rules.chart(_match.runner.state)[_club]["total"]) * GolfPhysics.lie_power(_club, lie)


func _suggest_club() -> void:
	var d := _to_cup()
	_club = "putter"
	if _course().surface(_ball().x, _ball().y) != "green":
		_club = "driver"
		for c in GolfPhysics.CLUB_NAMES:
			var was := _club
			_club = c
			if c == "putter" or _full() < d:
				_club = was
	_reach = clampf(d, 0.3, _full())


func _heading() -> float:
	return (_course().cup - _ball()).angle() + deg_to_rad(_aim_deg)


func _update_aim() -> void:
	_reach = clampf(_reach, 0.3, _full())
	_view.show_aim([_ball().x, _ball().y], _heading(), _reach, _full())
	var b := _body(_me)
	b.club = _club
	b.address(_ball(), _heading())
	var up := _course().height(_course().cup.x, _course().cup.y) - _course().height(_ball().x, _ball().y)
	var text := "%s  %s      flag %s, %.1f m %s" % [_club.replace("wood3", "3-wood").replace("iron5", "5-iron").replace("iron8", "8-iron").capitalize(), _metres(_reach), _metres(_to_cup()), absf(up), "up" if up >= 0 else "down"]
	if _spin != 0.0:
		text += "\n%s %d%%" % ["Backspin" if _spin > 0.0 else "Topspin", roundi(absf(_spin) * 100.0)]
	if _curve != 0.0:
		text += "%sbends %s %d%%" % ["\n" if _spin == 0.0 else "      ", "right" if _curve > 0.0 else "left", roundi(absf(_curve) * 100.0)]
	_hud.club.text = text + _slope_text()


## Slope between ball and cup, near the green. Birdie is told the same.
func _slope_text() -> String:
	if _to_cup() > 25.0 or _to_cup() < 0.1:
		return ""
	var mid := _ball().lerp(_course().cup, 0.5)
	var slope := _course().slope(mid.x, mid.y).rotated(-(_course().cup - _ball()).angle()) * 100.0
	if slope.length() < 0.5:
		return "\nLevel"
	return "\n%s %.0f%%, falls %.0f%% to the %s" % ["Uphill" if slope.x > 0 else "Downhill", absf(slope.x), absf(slope.y), "left" if slope.y > 0 else "right"]


func _swing_step(delta: float) -> void:
	var b := _body(_me)
	var size := GolfSwing.length_of(_club, _reach / _full())
	match _mode:
		Mode.AIM:
			if _hud.chat.visible:
				return
			var turn := _axis(KEY_A, KEY_D) + _axis(KEY_LEFT, KEY_RIGHT)
			var further := _axis(KEY_S, KEY_W) + _axis(KEY_DOWN, KEY_UP)
			if turn != 0.0 or further != 0.0:
				var fine := 0.25 if Input.is_key_pressed(KEY_SHIFT) else 1.0
				_aim_deg = wrapf(_aim_deg + turn * delta * 16.0 * fine, -180.0, 180.0)
				_reach += further * delta * maxf(_reach, 2.0) * 0.45 * fine
				_update_aim()
		Mode.POWER:
			_hud.meter_at += delta / METER_S
			b.swing = -minf(1.0, _hud.meter_at) * size
			if _hud.meter_at >= METER_TOP:  # held too long: full bar, and the way back starts
				_mark_power()
		Mode.TIMING:
			_hud.meter_at -= delta / METER_S * 1.1
			if _hud.meter_at <= -0.16:
				_hit()
		Mode.DOWN:
			b.swing = -size * (1.0 - pow(minf(1.0, _t / GolfBody.SWING_S["down"]), 2.0))
			if _t >= GolfBody.SWING_S["down"]:
				var why := _match.act("swing", {"club": _club, "aim_deg": _aim_deg, "power": clampf(_power, 0.005, 1.0), "slip_deg": _slip, "spin": _spin, "curve": _curve})
				if why != "":
					_hud.tell(why.capitalize() + ".")
				_set_mode(Mode.THROUGH)
		Mode.THROUGH:
			b.swing = size * smoothstep(0.0, GolfBody.SWING_S["through"], _t)
			if _t > 1.7:
				_leave_stance()


func _press() -> void:
	match _mode:
		Mode.AIM:
			_set_mode(Mode.POWER)
			_hud.meter_on = true
			_hud.meter_at = 0.0
			_hud.meter_mark = -1.0
		Mode.POWER:
			if _hud.meter_at > 0.12:  # ignore a double tap
				_mark_power()
		Mode.TIMING:
			if _hud.meter_at < 0.35:
				_hit()


func _mark_power() -> void:
	_power = _reach / _full() * _hud.meter_at
	_hud.meter_mark = _hud.meter_at
	_set_mode(Mode.TIMING)


func _hit() -> void:
	_slip = _hud.meter_at * SLIP_DEG  # early is right, late is left
	_hud.meter_on = false
	_hud.show_swing(false)
	_view.hide_aim()
	_sound.play("whoosh", Vector3.INF, -10.0)
	_set_mode(Mode.DOWN)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_yaw += (event as InputEventMouseMotion).relative.x * 0.004
		_pitch = clampf(_pitch + (event as InputEventMouseMotion).relative.y * 0.003, -0.1, 1.2)
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and _demo == "" and _show == null and not _hud.is_asking_to_leave():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		_key((event as InputEventKey).physical_keycode)


func _on_leave_chosen(leave: bool) -> void:
	if leave:
		_match.runner.event_log.close()
		get_tree().quit()
		return
	_hud.ask_to_leave(false)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _key(k: Key) -> void:
	if k == KEY_ESCAPE:
		if _hud.chat.visible:
			_hud.close_chat()
		elif _s().is_empty() or _s()["over"]:
			_on_leave_chosen(true)  # nothing to lose
		elif _hud.is_asking_to_leave():
			_on_leave_chosen(false)
		else:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			_hud.ask_to_leave(true)
		return
	if _show or _hud.is_asking_to_leave() or _hud.chat.visible or _s().is_empty() or _s()["over"]:
		return
	match k:
		KEY_SPACE:
			if _hud.has_card():
				_hud.dismiss()
			elif _mode != Mode.WALK:
				_press()
			else:
				_jump()
		KEY_X:
			if _mode == Mode.WALK:
				_swing_freely()
		KEY_C when _mode == Mode.WALK:
			_kick()
		KEY_Z, KEY_C, KEY_R, KEY_B:
			if _mode == Mode.AIM:
				if k in [KEY_Z, KEY_C]:
					_curve = clampf(snappedf(_curve + (0.25 if k == KEY_C else -0.25), 0.25), -1.0, 1.0)
				else:
					_spin = clampf(snappedf(_spin + (0.25 if k == KEY_B else -0.25), 0.25), -1.0, 1.0)
				if float(GolfPhysics.CLUBS[_club]["bend"]) == 0.0:
					_curve = 0.0
					_spin = 0.0
				_update_aim()
		KEY_V:
			_hud.show_picture(_eyes[_rival].get_texture() if _eyes.has(_rival) and _seen_file != "" and not _hud.has_picture() else null)
		KEY_F:
			if _mode == Mode.WALK:
				_go()
			elif _mode == Mode.AIM:
				_leave_stance()
		KEY_Q, KEY_E:
			if _mode == Mode.AIM:
				var i := GolfPhysics.CLUB_NAMES.find(_club) + (-1 if k == KEY_Q else 1)
				_club = GolfPhysics.CLUB_NAMES[posmod(i, GolfPhysics.CLUB_NAMES.size())]
				_reach = minf(_to_cup(), _full())
				_update_aim()
		KEY_T, KEY_ENTER:
			if _mode in [Mode.WALK, Mode.AIM]:
				_hud.open_chat()
				get_viewport().set_input_as_handled()
		KEY_G:
			if _match.rules.can_concede_to(_match.runner.state, _me) != "":
				_match.act("concede")
		KEY_M:
			_sound.voices_on = not _sound.voices_on
			_sound.hush()
			_hud.tell("Voices on." if _sound.voices_on else "Voices off.")
		KEY_K:
			for g: WaiGuardedController in _match.guards.values():
				g.release()
		_:
			if k >= KEY_1 and k <= KEY_7 and _mode == Mode.WALK:
				var why := _match.act("gesture", {"gesture": GolfRules.GESTURES[k - KEY_1]})
				if why != "":
					_hud.tell(why.capitalize() + ".")


# --- self-check ---------------------------------------------------------------------

var _demo_map := false
var _demo_done: Dictionary = {}


## Plays the person's part through the same keys, using the script's choice of shot.
func _demo_play(delta: float) -> void:
	_demo_wait -= delta
	if _demo_wait > 0.0:
		return
	_demo_wait = 0.3
	if _hud.has_card() and _twist_card != "":
		_key(KEY_SPACE)
	match _mode:
		Mode.WALK:
			var close := _body(_me).at().distance_to(_body(_rival).at()) < 12.0
			if close and not _demo_done.has("wave"):
				_demo_done["wave"] = true
				_key(KEY_1)
				_match.act("talk", {}, "Good luck, Birdie! Show me a jump when you get to the green.")
				_later("greeting", 1.2)
				_demo_wait = 6.0
			elif _s()["phase"] == "play" and not _demo_done.has("map") and _demo_done.has("wave"):
				_demo_done["map"] = true
				_demo_map = true
				_demo_wait = 2.0
				await get_tree().create_timer(1.6).timeout
				await _capture("map")
				_demo_map = false
			elif (_match.runner.actors[_me] as WaiActor).behaviors.current == null and not _view.is_flying(_me):
				if _s()["phase"] == "break" and _body(_me).at().distance_to(_course().tee) < 5.0:
					return
				if _s()["phase"] == "play" and not _match.rules.owes_shot(_match.runner.state, _me):
					return
				if _near_ball() and not _my_turn():
					return
				_key(KEY_F)
				_later("walking", 1.5)
		Mode.AIM:
			if _t < 1.0:
				return
			var plan := GolfScriptPolicy.choose_swing(_match.rules, _me, _match.runner.state)
			_club = plan["club"]
			_aim_deg = plan["aim_deg"]
			_reach = float(plan["power"]) * _full()
			_update_aim()
			_demo_wait = 60.0
			await get_tree().create_timer(0.8).timeout
			await _capture("aim_%s" % _club)
			_press()
			while _hud.meter_at < 0.98:
				await get_tree().process_frame
			await _capture("top")
			_press()
			while _mode == Mode.TIMING and _hud.meter_at > 0.02:
				await get_tree().process_frame
			_press()
			_later("follow_through", 0.75)
			_demo_wait = 2.0


## Take a picture a little later.
func _later(what: String, seconds: float) -> void:
	if _demo == "":
		return
	await get_tree().create_timer(seconds).timeout
	await _capture(what)


## Drawing is off between pictures, so that a check does not need a fast machine.
func _capture(what: String) -> void:
	if _demo == "" or int(_demo_done.get(what, 0)) >= 2:
		return
	_demo_done[what] = int(_demo_done.get(what, 0)) + 1
	get_viewport().disable_3d = false
	await get_tree().process_frame
	RenderingServer.force_draw(false)  # also when the window is covered
	_demo_shots += 1
	get_viewport().get_texture().get_image().save_png("%s/%02d_%s.png" % [_demo, _demo_shots, what])
	get_viewport().disable_3d = true
