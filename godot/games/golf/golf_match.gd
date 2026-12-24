class_name GolfMatch
extends RefCounted
## Wires a match from a config: rules, runner, actors and their controllers.
## The game scene and the tests both start here.

const CONFIG_PATH := "res://games/golf/match_config.json"

var config: Dictionary
var rules := GolfRules.new()
var runner := WaiMatchRunner.new()
var client: WaiMindClient
var human: GolfHumanController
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
	parent.add_child(m.runner)
	if mind_url != "":
		m.client = WaiMindClient.new()
		shared.apply_to_client(m.client)
		parent.add_child(m.client)
		m.client.connect_to_service(mind_url, token, "golf")
	for a: Dictionary in p_config["actors"]:
		var id: String = a["id"]
		var role: WaiRole = shared.roles[a["role"]]
		if a["role"] == GolfRules.WORLD:
			m.rules.world_id = id
			m.rules.world_power = role.power
		else:
			m.rules.golfers.append(id)
			if a["controller"] != "human":
				m.rules.ai_golfers.append(id)
		var own: Dictionary = game.get("actors", {}).get(id, {})
		if own.has("persona"):
			m.rules.personas[id] = own["persona"]
		m.runner.add_actor(WaiActor.make(id, role, m._controller(a, own)))
	return m


func _controller(a: Dictionary, own: Dictionary) -> WaiController:
	var script := GolfScriptPolicy.world(runner) if a["role"] == GolfRules.WORLD else GolfScriptPolicy.golfer(rules, runner)
	if a["controller"] == "human":
		human = GolfHumanController.new()
		return human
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


func dispose() -> void:
	if client:
		client.queue_free()
	runner.queue_free()
