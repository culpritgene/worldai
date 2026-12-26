class_name GolfMatch
extends RefCounted
## Wires a match from a config: rules, runner, actors, their bodies and their
## controllers. The game scene and the tests both start here.

const CONFIG_PATH := "res://games/golf/match_config.json"

var config: Dictionary
var rules := GolfRules.new()
var runner := WaiMatchRunner.new()
var places := GolfPlaces.new()
var director := GolfDirector.new()
var client: WaiMindClient
var human := ""              # actor played by the person, if any
var guards: Dictionary = {}  # actor_id -> WaiGuardedController
var minds: Dictionary = {}   # actor_id -> mind spec


static func load_config(path: String = CONFIG_PATH) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert(typeof(d) == TYPE_DICTIONARY, "bad golf config %s" % path)
	return d


## Without a mind service url, every llm actor is played by its stand-in script.
static func build(parent: Node, p_config: Dictionary, mind_url: String = "", token: String = "") -> GolfMatch:
	var m := GolfMatch.new()
	m.config = p_config
	var game: Dictionary = p_config["game"]
	var shared := WaiMatchConfig.from_dict(p_config)
	m.runner.ruleset = m.rules
	m.runner.configure(shared)
	m.rules.config = game
	m.rules.bodies = m.places
	m.rules.has_plan = m._has_plan
	m.rules.may_act_alone = func(id: String) -> bool: return m.director.initiative(id) > 0
	m.rules.may_answer_ai = func() -> bool: return m.director.banter < int(game.get("banter", 1))
	m.places.ball_of = func(id: String) -> Vector2: return m.director.ball_position(id)
	m.places.creature_of = func(id: String) -> GolfCreature:
		for c in m.director.creatures:
			if c.name.to_lower() == id.to_lower() and c.is_there():
				return c
		return null
	parent.add_child(m.runner)
	if mind_url != "":
		m.client = WaiMindClient.new()
		shared.apply_to_client(m.client)
		parent.add_child(m.client)
		m.client.connect_to_service(mind_url, token, "golf")
	for a: Dictionary in p_config["actors"]:
		m._add(a, shared.roles[a["role"]], game.get("actors", {}).get(a["id"], {}))
	m.director.runner = m.runner
	m.director.rules = m.rules
	m.director.places = m.places
	parent.add_child(m.director)
	m.director.start()
	return m


func _add(a: Dictionary, role: WaiRole, own: Dictionary) -> void:
	var id: String = a["id"]
	if own.has("persona"):
		rules.personas[id] = own["persona"]
	var actor := WaiActor.make(id, role, null)
	if a["role"] == GolfRules.WORLD:
		rules.world_id = id
		rules.world_power = role.power
	else:
		rules.golfers.append(id)
		var body := GolfBody.new()
		body.golfer_id = id
		body.name = "Body_" + id
		runner.add_child(body)
		places.bodies[id] = body
		actor.behaviors = WaiBehaviorHost.make(id, body, places)
		actor.behaviors.progress_interval_s = 0.0
		for b: Callable in [func() -> WaiBehavior: return GolfPlayShot.make(rules, runner.state), func() -> WaiBehavior: return GolfWalk.new(),
				func() -> WaiBehavior: return WaiLook3D.new(), func() -> WaiBehavior: return WaiJump3D.new(), func() -> WaiBehavior: return GolfSwing.make(rules, runner.state), func() -> WaiBehavior: return GolfKick.make(rules, runner.state)]:
			actor.behaviors.register(b)
		var steps := actor.behaviors.specs().duplicate()
		actor.behaviors.register(func() -> WaiBehavior: return WaiSequence.make(steps))
		if a["controller"] == "human":
			human = id
		else:
			rules.ai_golfers.append(id)
	if a["controller"] != "human":
		actor.set_controller(_controller(a, own))
	runner.add_actor(actor)


## Is this golfer's body already on its way to a stroke?
func _has_plan(id: String) -> bool:
	var host := (runner.actors[id] as WaiActor).behaviors
	match host.running():
		"play_shot", "swing":
			return true
		"do_steps":
			return host.current.args["steps"].any(func(s: Dictionary) -> bool: return s["do"] in ["play_shot", "swing"])
	return false


func _controller(a: Dictionary, own: Dictionary) -> WaiController:
	var script := GolfScriptPolicy.world(runner) if a["role"] == GolfRules.WORLD else GolfScriptPolicy.golfer(rules, runner)
	if a["controller"] != "llm" or client == null:
		return script
	var hold: bool = own.get("if_unreachable", "stand_in") == "hold"
	var guard := WaiGuardedController.make(runner.get_tree(), WaiLLMController.make(client, a["mind"]), script,
		WaiGuardedController.Policy.HOLD if hold else WaiGuardedController.Policy.STAND_IN, float(own.get("timeout_s", 90)))
	guard.availability_changed.connect(_on_availability)
	guards[a["id"]] = guard
	minds[a["id"]] = a["mind"]
	return guard


func _on_availability(id: String, state: String, reason: String) -> void:
	if state == WaiGuardedController.ONLINE:
		runner.commit(WaiEvent.make("actor.reachable", {"controller": "llm"}, id))
	else:
		runner.commit(WaiEvent.make("actor.unreachable", {"controller": "llm", "reason": reason, "meanwhile": state}, id))


## Something the person does. Returns "" or why it was refused.
func act(action: String, args: Dictionary = {}, speech: String = "") -> String:
	return runner.submit(WaiIntent.make(action, args, speech), human, "human")


func dispose() -> void:
	director.queue_free()
	if client:
		client.queue_free()
	runner.queue_free()
