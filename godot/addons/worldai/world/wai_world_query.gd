class_name WaiWorldQuery
extends RefCounted
## Read-only questions about the physical world. Rulesets use it to check
## legality (is the key in reach?) and behaviours use it to find their way.
## A game implements it over its scene; nothing here can change the world.


func has_entity(_id: String) -> bool:
	return false


func position_of(_id: String) -> Vector3:
	return Vector3.ZERO


## Horizontal distance between two entities, in metres. INF when either is unknown.
func distance(a: String, b: String) -> float:
	if not has_entity(a) or not has_entity(b):
		return INF
	var d := position_of(a) - position_of(b)
	d.y = 0.0
	return d.length()


## Entity id that owns this scene node (a collider, say), or "".
func entity_of(_node: Object) -> String:
	return ""


## Walkable path between two points, both ends included. Empty when there is none.
func path(_from: Vector3, _to: Vector3) -> PackedVector3Array:
	return PackedVector3Array()
