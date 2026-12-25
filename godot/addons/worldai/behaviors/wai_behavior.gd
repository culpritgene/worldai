class_name WaiBehavior
extends RefCounted
## "System 1": in-engine code that acts every physics tick with no model call
## (pathfinding, an approach-and-use routine, later a trained policy). A mind
## starts, adjusts and stops it with directives and hears back through reports.
##
## Subclasses override spec(), check(), begin(), tick() and call finish() or
## fail(). They touch the world only by driving host.body and by host.submit(),
## which runs the same role and rule checks as the mind's own intents.

enum Status { RUNNING, FINISHED, FAILED }

var host: WaiBehaviorHost
var args: Dictionary = {}
var status: Status = Status.RUNNING
## finish(): the result. fail(): {reason, ...detail}.
var outcome: Dictionary = {}


## {name, description, args (JSON Schema)}: offered to the mind as-is.
func spec() -> Dictionary:
	return {"name": "", "description": "", "args": {"type": "object", "properties": {}}}


## "" when these start arguments are usable right now, else a reason. Must not change anything.
func check(_args: Dictionary) -> String:
	return ""


## How long it may run when the mind sets no timeout_s.
func default_timeout_s() -> float:
	return WaiBehaviorHost.DEFAULT_TIMEOUT_S


func begin() -> void:
	pass


func tick(_delta: float) -> void:
	pass


## "" when these parameter changes are acceptable, else a reason.
func check_adjust(_changes: Dictionary) -> String:
	return "this behaviour has no adjustable parameters"


func adjust(_changes: Dictionary) -> void:
	pass


## Called once when the behaviour ends for any reason. Leave the body at rest.
func end() -> void:
	pass


## Small JSON-safe dict for throttled progress reports.
func progress() -> Dictionary:
	return {}


func finish(result: Dictionary = {}) -> void:
	status = Status.FINISHED
	outcome = result


func fail(reason: String, detail: Dictionary = {}) -> void:
	status = Status.FAILED
	outcome = detail.merged({"reason": reason}, true)
