class_name GolfWalk
extends WaiGoTo3D
## go_to on the course: walks up to a ball, never onto it, since feet move balls.

const BESIDE_BALL_M := 0.85


func _init() -> void:
	timeout_s = 120.0  # it is a large course


func adjust(a: Dictionary) -> void:
	super(a)
	var body := host.body as GolfBody
	if body.careful and body.balls:
		for b: Vector2 in body.balls.call():
			if b.distance_to(GolfCourse.to_map(_goal())) < BESIDE_BALL_M:
				_arrive = maxf(_arrive, BESIDE_BALL_M)
