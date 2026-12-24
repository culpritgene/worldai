class_name WaiBudget
extends Resource
## Limits the runtime enforces. Token and cost limits are enforced by the mind
## service ledger; time and decision counts are enforced here.

## Live mode: wall-clock ms per decision when the step sets none. 0 = no limit.
@export var decision_deadline_ms: int = 0
## Lockstep mode: safety limit so a dead controller cannot hang a headless run.
@export var lockstep_timeout_ms: int = 120000
## Decisions an actor may make per match before it is switched to fallbacks. 0 = no limit.
@export var max_decisions_per_actor: int = 0
## Real-time matches: end the match after this much simulated time. 0 = no limit.
@export var max_match_seconds: float = 0.0
