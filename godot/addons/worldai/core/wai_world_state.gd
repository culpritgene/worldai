class_name WaiWorldState
extends RefCounted
## Game state as JSON-safe data. Only a ruleset's apply() may change it, and only
## in response to a committed event.

var data: Dictionary = {}


func snapshot() -> Dictionary:
	return data.duplicate(true)


func restore(snap: Dictionary) -> void:
	data = snap.duplicate(true)


## Canonical text form, used to compare states (JSON round trip erases int/float
## differences that come from reading a log back).
func fingerprint() -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(data)), "", true)
