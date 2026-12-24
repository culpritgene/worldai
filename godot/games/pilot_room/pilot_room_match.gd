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


## Wait until the navigation map is built and the body stands on the floor.
## The map is built asynchronously, so a fixed number of frames is not enough.
func ready() -> void:
	var frames := 0
	while frames < 3 or not world.nav_ready():
		await runner.get_tree().physics_frame
		body.drive(Vector3.ZERO, 0.0)
		frames += 1
		if frames > 1200:
			push_error("pilot room: navigation map was not built after %d physics frames" % frames)
			return


func dispose() -> void:
	runner.queue_free()
	world.queue_free()
