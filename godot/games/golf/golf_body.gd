class_name GolfBody
extends WaiBody3D
## A golfer on the course. Feet follow the ground, and water, trees and walls
## stop it, all read from GolfCourse, so it needs no colliders and works headless.
## It also holds what the character should look like it is doing; GolferFigure
## draws that.

const FALL_S := 2.5      # on the ground after a fall
const SAFE_S := 12.0     # and then left alone for so long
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
var _side := 1.0             # which way it last went round something
var speed_now := 0.0
## Height of the feet above the ground, while jumping.
var air := 0.0
## A direction on the map the golfer chose to look in, until it moves. NAN: none.
var look := NAN
## On the ground, or inside something: seconds left.
var down_left := 0.0
var swallowed: GolfCreature
## Velocity somebody else gave this body, on the map. Wears off.
var shove := Vector2.ZERO
## Balls at rest that feet should not touch, on the map. Whoever steers by hand sets careful = false.
var balls: Callable
var careful := true
var _safe_left := 0.0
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


func is_down() -> bool:
	return down_left > 0.0


func can_be_felled() -> bool:
	return down_left <= 0.0 and _safe_left <= 0.0


## Fall over, or vanish inside a creature for a while.
func fall(seconds: float, velocity: Vector2, inside: GolfCreature = null) -> void:
	halt()
	addressing = false
	swing = 0.0
	gesture_left = 0.0
	down_left = seconds
	swallowed = inside
	shove = velocity.limit_length(12.0)


## Match time, which stands still while minds think in lockstep. True when the
## golfer got back up just now.
func pass_time(dt: float) -> bool:
	_safe_left = maxf(0.0, _safe_left - dt)
	if shove.length() > 0.2 and swallowed == null:
		_slide(at(), shove * dt)
		shove *= exp(-3.0 * dt)
	else:
		shove = Vector2.ZERO
	if swallowed:
		position = GolfCourse.to_3d(swallowed.at.x, course.height(swallowed.at.x, swallowed.at.y) + swallowed.height, swallowed.at.y)
	if down_left <= 0.0:
		return false
	down_left -= dt
	if down_left > 0.0:
		return false
	if swallowed:  # spat out beside it
		for i in 24:
			var p := swallowed.at + Vector2.from_angle(swallowed.yaw + i * 0.7) * (swallowed.radius() + 1.5 + i * 0.5)
			if course.walkable(p):
				stand_at(p)
				break
		swallowed = null
	_safe_left = SAFE_S
	return true



## Along whatever is in the way, rather than into it.
func _slide(from: Vector2, step: Vector2) -> void:
	var free := not course.walkable(from)
	for turn: float in [0.0, 0.4, 0.8, 1.2, 1.6]:
		for side: float in [_side, -_side]:
			var way := step.rotated(turn * side) * maxf(0.3, cos(turn))
			if free or course.walkable(from + way):
				if turn > 0.0:
					_side = side  # keep going round the same way
				position = course.on_ground(from + way)
				position.y += air
				return


func drive(horizontal: Vector3, delta: float) -> void:
	if is_down():
		speed_now = 0.0
		return
	horizontal.y = 0.0
	horizontal = horizontal.limit_length(max_speed)
	var from := at()
	var step := GolfCourse.to_map(horizontal * delta)
	if careful and balls:
		for b: Vector2 in balls.call():  # step around a ball, never on it
			var gap := from - b
			if gap.length() < 0.7 and gap.length() > 0.01 and step.dot(gap) < 0.0:
				var side := gap.normalized().rotated(PI / 2.0)
				step = (side * (1.0 if side.dot(step) >= 0.0 else -1.0) + gap.normalized() * 0.3).normalized() * step.length()
	_slide(from, step)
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
	if is_down():
		return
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
	if course.walkable(to) or GolfCourse.swallows_ball(course.surface(to.x, to.y)):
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
	gesture_left = {"dance": 4.0, "bow": 1.8, "high_five": 1.4, "kick": 0.9}.get(what, 2.4)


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
