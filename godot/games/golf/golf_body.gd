class_name GolfBody
extends WaiBody3D
## A golfer on the course. Feet follow the ground, and water, trees and walls
## stop it, all read from GolfCourse, so it needs no colliders and works headless.
## It also holds what the character should look like it is doing; GolferFigure
## draws that.

const SWING_S := {"back": 0.9, "down": 0.22, "through": 0.7}

var golfer_id := ""
var course: GolfCourse
## Standing over the ball. swing runs from -1 (top of the backswing) over 0
## (address, impact) to 1 (finish).
var addressing := false
var swing := 0.0
var club := "driver"
## Direction of the shot being addressed, on the map.
var aim := 0.0
var gesture := ""
var gesture_left := 0.0
var speed_now := 0.0


func _init() -> void:
	max_speed = 6.5
	turn_rate = 9.0


func at() -> Vector2:
	return GolfCourse.to_map(position)


func stand_at(p: Vector2) -> void:
	position = course.on_ground(p)


func drive(horizontal: Vector3, delta: float) -> void:
	horizontal.y = 0.0
	horizontal = horizontal.limit_length(max_speed)
	var from := at()
	var step := GolfCourse.to_map(horizontal * delta)
	# Slide along whatever is in the way.
	for way: Vector2 in [step, Vector2(step.x, 0), Vector2(0, step.y)]:
		if course.walkable(from + way) or not course.walkable(from):
			position = course.on_ground(from + way)
			break
	speed_now = from.distance_to(at()) / maxf(delta, 0.0001)
	if horizontal.length_squared() > 0.01:
		addressing = false
		_turn_to(atan2(horizontal.x, horizontal.z), delta)


func halt() -> void:
	speed_now = 0.0


## The figure's front is +Z.
func face(p: Vector2, delta: float) -> void:
	var d := GolfCourse.to_3d(p.x, 0, p.y) - GolfCourse.to_3d(at().x, 0, at().y)
	if d.length() > 0.2:
		_turn_to(atan2(d.x, d.z), delta)


func _turn_to(yaw: float, delta: float) -> void:
	rotation.y = lerp_angle(rotation.y, yaw, minf(1.0, turn_rate * delta))


func do_gesture(what: String) -> void:
	gesture = what
	gesture_left = {"dance": 4.0, "bow": 1.8, "high_five": 1.4}.get(what, 2.4)


## Where to stand to hit a ball towards `heading`: right-handed, the ball in
## front of the feet and the target to the left.
static func stance(ball: Vector2, heading: float) -> Vector2:
	return ball + Vector2.from_angle(heading - PI / 2.0) * 0.85


func address(ball: Vector2, heading: float) -> void:
	aim = heading
	position = course.on_ground(stance(ball, heading))
	var front := GolfCourse.to_3d(ball.x, 0, ball.y) - GolfCourse.to_3d(at().x, 0, at().y)
	rotation.y = atan2(front.x, front.z)
	addressing = true
	speed_now = 0.0


func _physics_process(delta: float) -> void:
	gesture_left = maxf(0.0, gesture_left - delta)
	if gesture_left == 0.0:
		gesture = ""
