class_name WaiBody3D
extends CharacterBody3D
## A walking body that behaviours drive. It only moves when drive() is called,
## so the runner can freeze the world while minds think (lockstep).

@export var max_speed: float = 3.5
@export var turn_rate: float = 10.0
@export var gravity: float = 20.0

var _in_air := false


## Move for one physics tick with the wanted horizontal velocity (clamped to max_speed).
func drive(horizontal: Vector3, delta: float) -> void:
	horizontal.y = 0.0
	velocity.x = horizontal.limit_length(max_speed).x
	velocity.z = horizontal.limit_length(max_speed).z
	velocity.y = 0.0 if is_on_floor() else velocity.y - gravity * delta
	if horizontal.length_squared() > 0.0001:
		rotation.y = lerp_angle(rotation.y, atan2(-horizontal.x, -horizontal.z), minf(1.0, turn_rate * delta))
	move_and_slide()


## Leave the ground with this upward speed and horizontal velocity; then call
## glide() every tick until airborne() is false.
func jump(up: float, along: Vector3) -> void:
	velocity = Vector3(along.x, up, along.z)
	_in_air = true
	if along.length_squared() > 0.0001:
		rotation.y = atan2(-along.x, -along.z)


func glide(delta: float) -> void:
	velocity.y -= gravity * delta
	move_and_slide()
	if velocity.y <= 0.0 and is_on_floor():
		_in_air = false


func airborne() -> bool:
	return _in_air


## The way the body faces, on the ground plane.
func facing() -> Vector3:
	return -global_basis.z


## Turn on the spot towards a direction on the ground plane.
func turn_to(way: Vector3, delta: float) -> void:
	rotation.y = lerp_angle(rotation.y, atan2(-way.x, -way.z), minf(1.0, turn_rate * delta))


## Which way this character looks. Games may let the eyes wander from the body.
func gaze() -> Vector3:
	return facing()


func halt() -> void:
	velocity = Vector3.ZERO


## The first non-floor thing the body ran into on its last move, or null.
func blocker() -> Object:
	for i in get_slide_collision_count():
		var c := get_slide_collision(i)
		if c.get_normal().y < 0.7:
			return c.get_collider()
	return null
