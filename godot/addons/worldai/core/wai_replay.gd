class_name WaiReplay
extends RefCounted
## Rebuild state from a log by running events through the ruleset's reducer.


static func rebuild(ruleset: WaiRuleset, events: Array[WaiEvent], upto_seq: int = -1) -> WaiWorldState:
	var state := WaiWorldState.new()
	for e in events:
		if upto_seq >= 0 and e.seq > upto_seq:
			break
		ruleset.apply(state, e)
	return state
