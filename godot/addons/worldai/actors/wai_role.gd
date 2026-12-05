class_name WaiRole
extends Resource
## A capability set. The runner rejects any intent whose action is not listed
## here before the ruleset even sees it, whatever a model says.

@export var role_name: String = ""
## Action names this role may ever submit. Empty = none.
@export var allowed_actions: PackedStringArray = []


static func make(p_name: String, p_actions: PackedStringArray) -> WaiRole:
	var r := WaiRole.new()
	r.role_name = p_name
	r.allowed_actions = p_actions
	return r


func allows(action: String) -> bool:
	return action in allowed_actions
