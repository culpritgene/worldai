class_name PilotRoomMatch
extends RefCounted
## Wires one pilot match together: scene, rules, runner, and one embodied actor
## ("hero") with its behaviours. The demo scene and the tests both start here.

const HERO := "hero"
const HERO_START := Vector3(-4.0, 0.0, 2.0)

var world: PilotRoomWorld
var runner: WaiMatchRunner
var hero: WaiActor
var body: WaiBody3D


## Adds the scene and the runner under `parent`. Await ready() before run_match().
static func build(parent: Node, controller: WaiController) -> PilotRoomMatch:
	var m := PilotRoomMatch.new()
	m.world = PilotRoomWorld.new()
	parent.add_child(m.world)
	m.body = m.world.spawn_body(HERO, HERO_START, Color(0.9, 0.35, 0.3))

	var rules := PilotRoomRules.new()
	rules.world = m.world.query()
	m.runner = WaiMatchRunner.new()
	m.runner.ruleset = rules
	m.runner.event_committed.connect(m.world.on_event)
	parent.add_child(m.runner)

	var host := WaiBehaviorHost.make(HERO, m.body, rules.world)
	host.register(func() -> WaiBehavior: return WaiGoTo3D.new())
	host.register(func() -> WaiBehavior: return WaiInteract3D.make(["pick_up", "use"], PilotRoomRules.REACH_M - 0.3))
	var role := WaiRole.make("creature", ["wait", "pick_up", "drop", "use", "go_to", "interact"])
	m.hero = WaiActor.make(HERO, role, controller)
	m.hero.behaviors = host
	m.runner.add_actor(m.hero)
	return m


## The navigation map and the body's floor contact need a couple of physics frames.
func ready() -> void:
	for i in 3:
		await runner.get_tree().physics_frame
		body.drive(Vector3.ZERO, 0.0)


func dispose() -> void:
	runner.queue_free()
	world.queue_free()
