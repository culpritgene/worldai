extends Node3D
## Watchable pilot: one character in two rooms, steered by a mind.
##
## With WAI_MIND_URL and WAI_MIND_TOKEN set (tools/run_pilot.sh does this) the
## mind service decides, using the mind named by WAI_MIND (default "llm").
## Without them a scripted mind plays, so the scene runs with no setup.
## WAI_DEMO_QUIT=1 exits when the match ends (for smoke tests).

const FEED_LINES := 14

var _match: PilotRoomMatch
var _feed: Array[String] = []
var _feed_label: Label
var _status: Label
var _bubble: Label3D
var _bubble_until := 0.0


func _ready() -> void:
	_build_stage()
	var controller := _controller()
	_match = PilotRoomMatch.build(self, controller)
	var runner := _match.runner
	runner.time_mode = WaiMatchRunner.TimeMode.LIVE
	runner.budget.decision_deadline_ms = 60000
	runner.budget.max_match_seconds = 300.0
	runner.event_committed.connect(_on_event)
	var log_path := "user://runs/pilot_room_%d.jsonl" % int(Time.get_unix_time_from_system())
	runner.event_log.open(ProjectSettings.globalize_path(log_path))
	_bubble = Label3D.new()
	_bubble.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_bubble.position = Vector3(0, 2.7, 0)
	_bubble.font_size = 48
	_bubble.outline_size = 12
	_bubble.no_depth_test = true
	_match.body.add_child(_bubble)
	_status.text = "Mind: %s    Goal: %s" % [controller.kind(), PilotRoomRules.GOAL]
	await _match.ready()
	var waited_from := Time.get_ticks_msec()  # give the mind service a moment to finish its handshake
	while not controller.is_reachable() and Time.get_ticks_msec() - waited_from < 5000:
		await get_tree().process_frame
	var result: Dictionary = await runner.run_match()
	_say("Done." if result.get("success", false) else "Out of time.")
	print("match ended: %s  log: %s" % [result, ProjectSettings.globalize_path(log_path)])
	if OS.get_environment("WAI_DEMO_QUIT") != "":
		get_tree().quit(0 if result.get("success", false) else 1)


func _process(_delta: float) -> void:
	if _bubble and _bubble.text != "" and Time.get_ticks_msec() / 1000.0 > _bubble_until:
		_bubble.text = ""


func _controller() -> WaiController:
	var url := OS.get_environment("WAI_MIND_URL")
	if url == "":
		return PilotRoomScriptPolicy.controller()
	var client := WaiMindClient.new()
	add_child(client)
	client.connect_to_service(url, OS.get_environment("WAI_MIND_TOKEN"), "pilot_room")
	var mind := OS.get_environment("WAI_MIND")
	return WaiLLMController.make(client, mind if mind != "" else "llm")


func _on_event(e: WaiEvent) -> void:
	var p := e.payload
	match e.type:
		"decision.requested":
			_line("[mind] thinking…")
		"actor.unreachable":
			_line("[mind] unreachable")
		"actor.reachable":
			_line("[mind] reachable again")
		"decision.timed_out":
			_line("[mind] no answer in time")
		"intent.submitted":
			if p["source"] == "controller":
				_line("[mind] %s" % _describe(p["intent"]))
			else:
				_line("[body] does %s" % _describe(p["intent"]))
		"intent.rejected":
			_line("[rules] rejected %s: %s" % [_describe(p["intent"]), p["reason"]])
		"actor.said":
			_say(p["text"])
			_line("[%s] “%s”" % [e.actor, p["text"]])
		"behavior.started":
			_line("[body] starts %s" % p["behavior"])
		"behavior.finished":
			_line("[body] %s finished after %.1f s" % [p["behavior"], p["elapsed_s"]])
		"behavior.failed":
			_line("[body] %s failed: %s%s" % [p["behavior"], p["reason"], " by " + str(p["by"]) if p.has("by") else ""])
		"behavior.interrupted":
			_line("[body] %s interrupted by %s" % [p["behavior"], p["by"]])
		"pilot_room.picked_up":
			_line("[world] %s picks up the %s" % [e.actor, p["item"]])
		"pilot_room.dropped":
			_line("[world] %s drops the %s" % [e.actor, p["item"]])
		"pilot_room.door_opened":
			_line("[world] the door opens")
		"pilot_room.gem_placed":
			_line("[world] the gem is on the pedestal")
		"match.ended":
			_line("[match] ended (%s): %s" % [p["reason"], p["result"]])


func _describe(intent: Dictionary) -> String:
	var args: Dictionary = intent.get("args", {})
	var text := str(intent.get("action", ""))
	if intent.get("kind", "") == "directive":
		text = "%s %s" % [intent.get("op", ""), text]
	return (text + " " + JSON.stringify(args)).strip_edges() if not args.is_empty() else text.strip_edges()


func _line(text: String) -> void:
	_feed.append("%6.1fs  %s" % [_match.runner.sim_time, text])
	if _feed.size() > FEED_LINES:
		_feed.pop_front()
	_feed_label.text = "\n".join(_feed)


func _say(text: String) -> void:
	_bubble.text = text
	_bubble_until = Time.get_ticks_msec() / 1000.0 + 4.0


func _build_stage() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.09, 0.1, 0.13)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.65, 0.75)
	env.environment.ambient_light_energy = 0.6
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -35, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var camera := Camera3D.new()
	camera.fov = 50
	add_child(camera)
	camera.look_at_from_position(Vector3(0, 13.5, 9.5), Vector3(0, 0, 0.6))

	var hud := CanvasLayer.new()
	add_child(hud)
	_status = _label(hud, 16)
	_status.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE, 12)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_feed_label = _label(hud, 14)
	_feed_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)
	_feed_label.grow_vertical = Control.GROW_DIRECTION_BEGIN


func _label(parent: Node, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	parent.add_child(l)
	return l
