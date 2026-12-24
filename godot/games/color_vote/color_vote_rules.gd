class_name ColorVoteRules
extends WaiRuleset
## Smallest game that exercises the whole pipeline: every round all voters pick
## a colour at once (simultaneous turn); voters who match the majority score.
## Used by the tests; not meant to be fun.

const COLORS := ["red", "green", "blue"]

var rounds: int = 3
var deadline_ms: int = 0


func game_id() -> String:
	return "color_vote"


func setup(_state: WaiWorldState, actor_ids: PackedStringArray, _rng: RandomNumberGenerator) -> Array[WaiEvent]:
	return [WaiEvent.make("color_vote.setup", {"voters": Array(actor_ids), "rounds": rounds})]


func apply(state: WaiWorldState, e: WaiEvent) -> void:
	var d := state.data
	match e.type:
		"color_vote.setup":
			d["round"] = 0
			d["rounds"] = int(e.payload["rounds"])
			d["scores"] = {}
			for v in e.payload["voters"]:
				d["scores"][v] = 0
			d["history"] = []
		"color_vote.round_resolved":
			d["round"] = int(d["round"]) + 1
			for v in e.payload["winners"]:
				d["scores"][v] = int(d["scores"][v]) + 1
			d["history"].append(e.payload["majority"])


func is_over(state: WaiWorldState) -> bool:
	return state.data.has("round") and int(state.data["round"]) >= int(state.data["rounds"])


func next_step(state: WaiWorldState) -> WaiStep:
	return WaiStep.make(PackedStringArray(state.data["scores"].keys()), deadline_ms)


func available_actions(_actor_id: String, _state: WaiWorldState) -> Array[Dictionary]:
	return [{
		"name": "vote",
		"description": "Vote for a colour. You score if you match the majority.",
		"args": {"type": "object", "required": ["color"], "properties": {"color": {"type": "string", "enum": COLORS}}},
	}]


func observe(actor_id: String, state: WaiWorldState, _seen: Array[WaiEvent]) -> Dictionary:
	return {"round": state.data["round"], "past_majorities": state.data["history"], "my_score": state.data["scores"][actor_id]}


func validate(_actor_id: String, intent: WaiIntent, _state: WaiWorldState) -> String:
	if not intent.args.get("color", "") in COLORS:
		return "color must be one of %s" % [COLORS]
	return ""


func fallback(_actor_id: String, _state: WaiWorldState) -> WaiIntent:
	return null  # abstain


func resolve(intents: Dictionary, state: WaiWorldState, _rng: RandomNumberGenerator) -> Array[WaiEvent]:
	var counts := {}
	for id in intents:
		var c: String = intents[id].args["color"]
		counts[c] = int(counts.get(c, 0)) + 1
	var majority := ""
	var best := 0
	var tie := false
	for c in COLORS:
		var n: int = counts.get(c, 0)
		if n > best:
			best = n
			majority = c
			tie = false
		elif n == best and n > 0:
			tie = true
	if tie:
		majority = ""
	var winners: Array = []
	var votes := {}
	for id in intents:
		votes[id] = intents[id].args["color"]
		if majority != "" and votes[id] == majority:
			winners.append(id)
	return [WaiEvent.make("color_vote.round_resolved", {"round": state.data["round"], "votes": votes, "majority": majority, "winners": winners})]


func result(state: WaiWorldState) -> Dictionary:
	return {"scores": state.data["scores"]}
