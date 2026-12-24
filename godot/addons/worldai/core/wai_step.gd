class_name WaiStep
extends RefCounted
## What the ruleset wants next: which actors decide now, resolved together.
## One actor = sequential turn; several = simultaneous turn.

var actor_ids: PackedStringArray = []
## Wall-clock deadline per decision in live mode, ms. 0 = no deadline.
var deadline_ms: int = 0


static func make(p_actor_ids: PackedStringArray, p_deadline_ms: int = 0) -> WaiStep:
	var s := WaiStep.new()
	s.actor_ids = p_actor_ids
	s.deadline_ms = p_deadline_ms
	return s
