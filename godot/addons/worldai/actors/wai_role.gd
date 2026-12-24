class_name WaiRole
extends Resource
## A capability set. The runner rejects any intent whose action is not listed
## here, or whose power is above the role's, before the ruleset sees it,
## whatever a model says.

## How far an action reaches. An action spec may carry "power": "rules" or
## "code"; a spec without one is a plain in-world action.
enum Power {
	NONE,   ## Act inside the rules only (creatures, players).
	RULES,  ## Also change rules as data: tunables, phases, spawns (rules-as-data patches).
	CODE,   ## Also submit code patches (sandboxed behaviour code). World AIs only.
}

const POWER_NAMES := {"none": Power.NONE, "rules": Power.RULES, "code": Power.CODE}

@export var role_name: String = ""
## Action names this role may ever submit. Empty = none.
@export var allowed_actions: PackedStringArray = []
@export var power: Power = Power.NONE
## Perceives every event, private ones included (an omniscient game master).
## False = sees only what is public or addressed to it, like a player.
@export var sees_all: bool = false


static func make(p_name: String, p_actions: PackedStringArray, p_power: Power = Power.NONE, p_sees_all: bool = false) -> WaiRole:
	var r := WaiRole.new()
	r.role_name = p_name
	r.allowed_actions = p_actions
	r.power = p_power
	r.sees_all = p_sees_all
	return r


static func from_config(p_name: String, d: Dictionary) -> WaiRole:
	return make(p_name, PackedStringArray(d.get("actions", [])),
		POWER_NAMES.get(str(d.get("power", "none")), Power.NONE), bool(d.get("sees_all", false)))


func allows(action: String) -> bool:
	return action in allowed_actions


static func power_of(spec: Dictionary) -> Power:
	return POWER_NAMES.get(str(spec.get("power", "none")), Power.NONE)
