class_name WaiActor
extends Node
## A participant: id + role + one swappable controller. Who or what controls it
## is invisible to the rules. Bodies (meshes, physics) attach as children later.

@export var actor_id: String = ""
@export var role: WaiRole
var controller: WaiController
## Events this actor perceived, in order. Script controllers read this; LLM
## minds keep their own memory in the mind service.
var seen: Array[WaiEvent] = []
var decisions_made: int = 0
## Set for actors with a body: runs the in-engine behaviours the mind directs.
var behaviors: WaiBehaviorHost
## Set for actors who see the world as a picture as well as facts. Must be in the tree.
var eyes: WaiEyes


static func make(p_id: String, p_role: WaiRole, p_controller: WaiController) -> WaiActor:
	var a := WaiActor.new()
	a.actor_id = p_id
	a.name = p_id
	a.role = p_role
	a.set_controller(p_controller)
	return a


func set_controller(c: WaiController) -> void:
	controller = c
	if c:
		c.actor = self


func perceive(event: WaiEvent) -> void:
	seen.append(event)
	if controller:
		controller.on_perceive(event)
