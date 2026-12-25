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
## Height of the feet above the ground, while jumping.
var air := 0.0
## A direction on the map the golfer chose to look in, until it moves. NAN: none.
var look := NAN
var _rise := 0.0
var _leap := Vector2.ZERO
var _take_off := Vector2.ZERO


func _init() -> void:
	max_speed = 6.5
	turn_rate = 9.0
	gravity = 9.81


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
		look = NAN
		_turn_to(atan2(horizontal.x, horizontal.z), delta)


func halt() -> void:
	speed_now = 0.0
	if air > 0.0:  # interrupted in mid-air
		_land()


## A leap may cross water, but not trees, walls or the edge of the course.
func jump(up: float, along: Vector3) -> void:
	addressing = false
	_take_off = at()
	_rise = up
	_leap = GolfCourse.to_map(along)
	air = 0.001
	speed_now = 0.0
	if _leap.length() > 0.05:
		rotation.y = atan2(along.x, along.z)


func glide(delta: float) -> void:
	_rise -= gravity * delta
	air += _rise * delta
	var to := at() + _leap * delta
	if course.walkable(to) or course.surface(to.x, to.y) == "water":
		position = course.on_ground(to)
	else:
		position = course.on_ground(at())
	if air <= 0.0:
		_land()
	else:
		position.y += air


func _land() -> void:
	air = 0.0
	_rise = 0.0
	position = course.on_ground(at() if course.walkable(at()) else _take_off)  # no landing in a pond


func airborne() -> bool:
	return air > 0.0


## The figure's front is +Z.
func facing() -> Vector3:
	return Vector3(sin(rotation.y), 0, cos(rotation.y))


func turn_to(way: Vector3, delta: float) -> void:
	addressing = false
	look = GolfCourse.to_map(way).angle()
	_turn_to(atan2(way.x, way.z), delta)


## Where the golfer's eyes point.
func gaze() -> Vector3:
	if is_nan(look):
		return facing()
	var way := Vector2.from_angle(look)
	return GolfCourse.to_3d(way.x, 0, way.y)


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


## The same stance with no ball in front.
func address_air(heading: float) -> void:
	aim = heading
	var front := Vector2.from_angle(heading + PI / 2.0)
	rotation.y = atan2(front.y, -front.x)
	addressing = true
	speed_now = 0.0


func _physics_process(delta: float) -> void:
	gesture_left = maxf(0.0, gesture_left - delta)
	if gesture_left == 0.0:
		gesture = ""
