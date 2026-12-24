class_name GolfHumanController
extends WaiController
## The person at the keyboard. The screen calls swing() when they hit the ball.
## Only finished swings reach the match, so nothing they press while aiming is logged.

signal turn_started

var request: WaiDecisionRequest


func decide(p_request: WaiDecisionRequest) -> void:
	request = p_request
	turn_started.emit()


func is_my_turn() -> bool:
	return request != null and not request.closed


## slip_deg is how far the person's timing pushed the ball off their aim.
func swing(club: String, aim_deg: float, power: float, slip_deg: float, speech: String = "") -> void:
	if is_my_turn():
		request.fulfill(WaiIntent.make("swing", {"club": club, "aim_deg": aim_deg, "power": power, "slip_deg": slip_deg}, speech))


func kind() -> String:
	return "human"
