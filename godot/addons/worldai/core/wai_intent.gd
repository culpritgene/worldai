class_name WaiIntent
extends RefCounted
## What an actor proposes to do. Never trusted: the runner checks the actor's
## role, then the ruleset validates it, before anything happens.

var action: String = ""
var args: Dictionary = {}
var speech: String = ""
## Private note the mind wants to remember. Committed as a mind.note event that
## only this actor perceives, so its memory can be rebuilt from the log.
var note: String = ""


static func make(p_action: String, p_args: Dictionary = {}, p_speech: String = "") -> WaiIntent:
	var i := WaiIntent.new()
	i.action = p_action
	i.args = p_args
	i.speech = p_speech
	return i


func to_dict() -> Dictionary:
	var d := {"action": action, "args": args}
	if speech != "":
		d["speech"] = speech
	if note != "":
		d["note"] = note
	return d


static func from_dict(d: Dictionary) -> WaiIntent:
	var i := make(str(d.get("action", "")), d.get("args", {}), str(d.get("speech", "")))
	i.note = str(d.get("note", ""))
	return i
