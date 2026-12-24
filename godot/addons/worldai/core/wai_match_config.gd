class_name WaiMatchConfig
extends RefCounted
## Every switch a match has, in one place, loaded from JSON. The list of
## switches, their defaults and how hard each is to change live in
## protocol/match_config.schema.json, which the switch board is drawn from.

## Wait for each answer (headless, video) or run on the wall clock with deadlines.
var time_mode: String = "lockstep"           # lockstep | live
var decision_deadline_ms: int = 0
var lockstep_timeout_ms: int = 120000
var max_decisions_per_actor: int = 0
var seed_value: int = 0
## full: every event. acted: drop requests nobody acted on (decision.requested,
## decision.timed_out). Events that change state are always kept.
var log_detail: String = "full"              # full | acted
var heartbeat_ms: int = 1000
var miss_limit: int = 3
## What happens while an actor's mind is unreachable: use the ruleset's fallback
## now, or hold the decision open until the mind is back (for a world AI that
## must not be replaced at a bad moment).
var on_unreachable: String = "fallback"      # fallback | pause
var roles: Dictionary = {}                   # name -> WaiRole


static func from_dict(d: Dictionary) -> WaiMatchConfig:
	var c := WaiMatchConfig.new()
	var t: Dictionary = d.get("time", {})
	c.time_mode = str(t.get("mode", c.time_mode))
	c.decision_deadline_ms = int(t.get("decision_deadline_ms", c.decision_deadline_ms))
	c.lockstep_timeout_ms = int(t.get("lockstep_timeout_ms", c.lockstep_timeout_ms))
	c.seed_value = int(d.get("seed", 0))
	var b: Dictionary = d.get("budget", {})
	c.max_decisions_per_actor = int(b.get("max_decisions_per_actor", 0))
	c.log_detail = str(d.get("log", {}).get("detail", c.log_detail))
	var r: Dictionary = d.get("reachability", {})
	c.heartbeat_ms = int(r.get("heartbeat_ms", c.heartbeat_ms))
	c.miss_limit = int(r.get("miss_limit", c.miss_limit))
	c.on_unreachable = str(r.get("on_unreachable", c.on_unreachable))
	var roles_d: Dictionary = d.get("roles", {})
	for name in roles_d:
		c.roles[name] = WaiRole.from_config(name, roles_d[name])
	return c


static func load_json(path: String) -> WaiMatchConfig:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) != TYPE_DICTIONARY:
		push_error("bad match config %s" % path)
		return WaiMatchConfig.new()
	return from_dict(d)


func apply_to(runner: WaiMatchRunner) -> void:
	runner.time_mode = WaiMatchRunner.TimeMode.LIVE if time_mode == "live" else WaiMatchRunner.TimeMode.LOCKSTEP
	runner.seed_value = seed_value
	runner.budget.decision_deadline_ms = decision_deadline_ms
	runner.budget.lockstep_timeout_ms = lockstep_timeout_ms
	runner.budget.max_decisions_per_actor = max_decisions_per_actor
	runner.event_log.detail = log_detail
	runner.pause_when_unreachable = on_unreachable == "pause"


func apply_to_client(client: WaiMindClient) -> void:
	client.heartbeat_ms = heartbeat_ms
	client.miss_limit = miss_limit
