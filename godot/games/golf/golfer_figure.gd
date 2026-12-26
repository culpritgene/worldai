class_name GolferFigure
extends Node3D
## Draws one GolfBody: a person who walks, runs, addresses the ball, swings and
## makes gestures. Walking comes from the model's animations; golf poses are
## computed, so the club head really passes through the ball.

const MODEL := preload("res://games/golf/assets/golfer.glb")
const WALK_MPS := 1.5   # speeds at which the animations look right
const RUN_MPS := 4.6

var body: GolfBody
var other: GolferFigure  # who to look at while idle
var looking := false
var step := 0.0          # grows with distance; each whole number is a footfall
var _player: AnimationPlayer
var _skeleton: Skeleton3D
var _pose: GolferPose
var _tag := Label3D.new()
var _model: Node3D
var _lying := 0.0


## look: colours for shirt and cap, and optionally Hair and Skin to replace the model's own.
static func make(p_body: GolfBody, look: Dictionary) -> GolferFigure:
	var f := GolferFigure.new()
	f.body = p_body
	f._dress(look)
	return f


func _dress(look: Dictionary) -> void:
	var shirt: Color = look["shirt"]
	var cap: Color = look["cap"]
	var model: Node3D = MODEL.instantiate()
	_model = model
	add_child(model)
	_player = model.find_children("*", "AnimationPlayer")[0]
	_skeleton = model.find_children("*", "Skeleton3D")[0]
	for a: String in ["Idle", "Walk", "Run", "Dance", "Wave", "Think"]:
		_player.get_animation(a).loop_mode = Animation.LOOP_LINEAR
	var mesh: MeshInstance3D = _skeleton.find_children("*", "MeshInstance3D")[0]
	for i in mesh.mesh.get_surface_count():
		var m := mesh.mesh.surface_get_material(i) as StandardMaterial3D
		if m.resource_name in ["Shirt", "Pants"]:
			var own := m.duplicate() as StandardMaterial3D
			own.albedo_texture = null
			own.albedo_color = shirt if m.resource_name == "Shirt" else shirt.lerp(Color(0.92, 0.9, 0.84), 0.85)
			mesh.set_surface_override_material(i, own)
		elif look.has(m.resource_name):
			var own := m.duplicate() as StandardMaterial3D
			own.albedo_color = look[m.resource_name]
			mesh.set_surface_override_material(i, own)
	var head := BoneAttachment3D.new()
	head.bone_name = "head"
	_skeleton.add_child(head)
	var dome := SphereMesh.new()
	dome.radius = 0.135
	dome.height = 0.17
	dome.is_hemisphere = false
	_cap_part(head, dome, Vector3(0, 0.245, -0.005), cap)
	var brim := CylinderMesh.new()
	brim.top_radius = 0.105
	brim.bottom_radius = 0.105
	brim.height = 0.014
	_cap_part(head, brim, Vector3(0, 0.215, 0.105), cap.darkened(0.15))
	_pose = GolferPose.new()
	_pose.figure = self
	_skeleton.add_child(_pose)
	_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_tag.position.y = 2.15
	_tag.pixel_size = 0.0035
	_tag.font_size = 64
	_tag.outline_size = 16
	_tag.layers = 1 << (GolfView.PERSON_LAYER - 1)
	add_child(_tag)
	_player.play("Idle")


func _cap_part(parent: Node3D, mesh: PrimitiveMesh, at: Vector3, colour: Color) -> void:
	var n := MeshInstance3D.new()
	n.mesh = mesh
	n.position = at
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	n.material_override = m
	parent.add_child(n)


## A word over the head: a name from afar, "…" while its mind is thinking.
func tag(text: String) -> void:
	_tag.text = text


func head_position() -> Vector3:
	return global_position + Vector3(0, 1.65, 0)


func _process(delta: float) -> void:
	# The body moves in physics steps and may take its stance in one; ease after it.
	var gap := position.distance_to(body.position)
	if gap > 12.0:
		position = body.position
	else:
		position = position.lerp(body.position, 1.0 - exp(-14.0 * delta))
	rotation.y = lerp_angle(rotation.y, body.rotation.y, 1.0 - exp(-14.0 * delta))
	visible = body.swallowed == null
	# Felled: flat on the back, up again in the last moments.
	_lying = move_toward(_lying, 1.0 if body.down_left > 0.6 and body.swallowed == null else 0.0, delta * (4.0 if body.down_left > 0.6 else 1.8))
	var flat := smoothstep(0.0, 1.0, _lying)
	_model.rotation.x = -PI / 2.0 * flat
	_model.position = Vector3(0, 0.16 * flat, 0.8 * flat)
	var speed := body.speed_now if not body.addressing else (2.0 if gap > 0.25 else 0.0)
	step += speed * delta / (0.78 if speed < 3.0 else 1.25)
	var want := "Idle"
	var pace := 1.0
	if speed > 3.0:
		want = "Run"
		pace = speed / RUN_MPS
	elif speed > 0.2:
		want = "Walk"
		pace = speed / WALK_MPS
	elif body.gesture == "dance":
		want = "Dance"
	elif body.gesture == "wave":
		want = "Wave"
	if _player.current_animation != want:
		_player.play(want, 0.2)
	_player.speed_scale = pace


## Runs after the animation and bends the skeleton into golf poses and gestures.
class GolferPose:
	extends SkeletonModifier3D

	const REACH := 0.60           # shoulders to hands along the swing plane
	const CLUB_LENGTH := {"driver": 1.12, "wood3": 1.06, "sand_wedge": 0.88, "iron5": 0.98, "iron8": 0.94, "wedge": 0.9, "putter": 0.88}

	var figure: GolferFigure
	var _golf := 0.0              # 0 = as animated, 1 = golf pose
	var _swing := 0.0
	var _act := 0.0
	var _last_act := ""
	var _t := 0.0
	var _club := Node3D.new()
	var _shaft := MeshInstance3D.new()
	var _head := MeshInstance3D.new()

	func _ready() -> void:
		var steel := StandardMaterial3D.new()
		steel.albedo_color = Color(0.75, 0.77, 0.8)
		steel.metallic = 0.6
		steel.roughness = 0.35
		var shaft := CylinderMesh.new()
		shaft.top_radius = 0.011
		shaft.bottom_radius = 0.007
		shaft.height = 1.0
		_shaft.mesh = shaft
		_shaft.material_override = steel
		_club.add_child(_shaft)
		_head.material_override = steel
		_head.mesh = BoxMesh.new()
		_club.add_child(_head)
		get_skeleton().add_child.call_deferred(_club)

	func _process_modification_with_delta(delta: float) -> void:
		var b := figure.body
		_t += delta
		_golf = move_toward(_golf, 1.0 if b.addressing else 0.0, delta * 3.5)
		_swing = lerpf(_swing, b.swing, 1.0 - exp(-45.0 * delta))
		var acting := b.gesture in ["cheer", "laugh", "shrug", "bow", "high_five", "kick"] and not b.addressing
		if acting:
			_last_act = b.gesture
		_act = move_toward(_act, 1.0 if acting else 0.0, delta * 5.0)
		if figure.looking and figure.other and _golf < 0.01:
			_look_at(figure.other.head_position())
		if b.air > 0.0:
			_airborne(smoothstep(0.0, 0.25, b.air))
		if _golf > 0.0:
			_golf_pose(smoothstep(0.0, 1.0, _golf))
		else:
			_carry()
		if _act > 0.0:
			_gesture(smoothstep(0.0, 1.0, _act))

	func _bone(n: String) -> int:
		return get_skeleton().find_bone(n)

	func _turn(n: String, by: Quaternion, weight: float) -> void:
		var s := get_skeleton()
		var i := _bone(n)
		s.set_bone_pose_rotation(i, s.get_bone_pose_rotation(i).slerp(by, weight))

	func _golf_pose(w: float) -> void:
		var s := get_skeleton()
		var sw := _swing
		var bend := deg_to_rad(20.0)
		var lift := maxf(sw, 0.0)  # the finish stands up tall
		s.set_bone_pose_position(1, s.get_bone_pose_position(1).lerp(Vector3(0.05 * sw, 0.92, -0.10), w))
		_turn("hips", Quaternion(Vector3.UP, sw * 0.55) * Quaternion(Vector3.RIGHT, bend * (0.8 - 0.5 * lift)), w)
		_turn("spine", Quaternion(Vector3.UP, sw * 0.35) * Quaternion(Vector3.RIGHT, bend * (0.6 - 0.5 * lift)), w)
		_turn("chest", Quaternion(Vector3.UP, sw * 0.45) * Quaternion(Vector3.RIGHT, bend * 0.4), w)
		_turn("neck", Quaternion(Vector3.UP, -sw * (0.9 if sw < 0.0 else 0.2)), w)
		_turn("head", Quaternion(Vector3.RIGHT, 0.45 * (1.0 - lift)), w)
		_leg("L", Vector3(0.20, 0.08, 0.0), w)
		_leg("R", Vector3(-0.20, 0.08 + 0.10 * lift, 0.0), w)
		var length: float = CLUB_LENGTH[figure.body.club]
		var ball := Vector3(0, 0.03, 0.85)
		# Hands and club move in a tilted plane through the shoulders and the ball.
		var centre := (s.get_bone_global_pose(_bone("upperarm_L")).origin + s.get_bone_global_pose(_bone("upperarm_R")).origin) * 0.5
		centre = Vector3(0, centre.y, centre.z).lerp(centre, 0.35)
		var down := (ball - centre).normalized()
		var side := Vector3(1, 0, 0)
		var a := sw * deg_to_rad(125.0)
		var hinge := sw * deg_to_rad(95.0)
		var reach := centre.distance_to(ball) - length  # so that the head meets the ball at swing 0
		reach = lerpf(reach, REACH * 0.85, absf(sw))
		var hands := centre + (down * cos(a) + side * sin(a)) * reach + Vector3(0, 0, 0.12 * absf(sin(a)))
		var along := (down * cos(a + hinge) + side * sin(a + hinge)).normalized()
		_arm("L", hands, w)
		_arm("R", hands + along * 0.09, w)
		var free := s.get_bone_global_pose(_bone("hand_R")).origin
		_hold(free.lerp(hands, w), along, length)

	func _airborne(w: float) -> void:
		_leg("L", Vector3(0.12, 0.30, 0.10), w)
		_leg("R", Vector3(-0.12, 0.22, -0.16), w)
		_arm("L", Vector3(0.52, 1.45, 0.12), w)
		_arm("R", Vector3(-0.52, 1.45, 0.12), w)

	## Walking: the club hangs from one hand, the one that is not waving.
	func _carry() -> void:
		var s := get_skeleton()
		var busy := figure.body.gesture in ["wave", "cheer", "high_five"]
		var hand := s.get_bone_global_pose(_bone("hand_L" if busy else "hand_R"))
		var along := Vector3(0.12 if busy else -0.12, -0.8, 0.5).normalized()
		_hold(hand.origin + hand.basis * Vector3(0, -0.06, 0) - along * 0.25, along, CLUB_LENGTH[figure.body.club])

	func _hold(hands: Vector3, along: Vector3, length: float) -> void:
		var x := along.cross(Vector3(0, 0, 1) if absf(along.z) < 0.9 else Vector3.UP).normalized()
		_club.transform = Transform3D(Basis(x, -along, x.cross(-along)), hands)
		_shaft.position.y = -length * 0.5
		_shaft.scale.y = length
		_head.position.y = -length
		var wood: bool = figure.body.club in ["driver", "wood3"]
		(_head.mesh as BoxMesh).size = Vector3(0.06, 0.05, 0.11) if wood else Vector3(0.025, 0.05, 0.10)

	func _arm(side: String, target: Vector3, w: float) -> void:
		_limb("upperarm_" + side, "forearm_" + side, "hand_" + side, target, Vector3(0.5 if side == "L" else -0.5, -0.6, -0.4), w)

	func _leg(side: String, foot: Vector3, w: float) -> void:
		_limb("thigh_" + side, "shin_" + side, "foot_" + side, foot, Vector3(0.1 if side == "L" else -0.1, 0, 1), w)
		var s := get_skeleton()
		var i := _bone("foot_" + side)
		var pose := s.get_bone_global_pose(i)
		s.set_bone_global_pose(i, Transform3D(pose.basis.slerp(Basis.IDENTITY, w), pose.origin))

	## Two bones reach for a target; the joint bends towards pole.
	func _limb(upper: String, lower: String, tip: String, target: Vector3, pole: Vector3, w: float) -> void:
		var s := get_skeleton()
		var iu := _bone(upper)
		var il := _bone(lower)
		var it := _bone(tip)
		var root := s.get_bone_global_pose(iu).origin
		var tip_now := s.get_bone_global_pose(it).origin
		var u := s.get_bone_rest(il).origin.length()
		var l := s.get_bone_rest(it).origin.length()
		var goal := tip_now.lerp(target, w)
		var d := clampf(root.distance_to(goal), absf(u - l) + 0.01, u + l - 0.003)
		var dir := (goal - root).normalized()
		var out := (pole - dir * pole.dot(dir)).normalized()
		var x := (u * u - l * l + d * d) / (2.0 * d)
		var joint := root + dir * x + out * sqrt(maxf(0.0, u * u - x * x))
		if w < 1.0:  # start from where the animation has the joint
			joint = root + (s.get_bone_global_pose(il).origin.lerp(joint, w) - root).normalized() * u
		s.set_bone_global_pose(iu, Transform3D(Basis(Quaternion(Vector3.DOWN, (joint - root).normalized())), root))
		s.set_bone_global_pose(il, Transform3D(Basis(Quaternion(Vector3.DOWN, (root + dir * d - joint).normalized())), joint))

	func _look_at(where: Vector3) -> void:
		var s := get_skeleton()
		var d := (s.global_transform.affine_inverse() * where) - s.get_bone_global_pose(_bone("head")).origin
		var yaw := clampf(atan2(d.x, d.z), -1.1, 1.1)
		_turn("neck", Quaternion(Vector3.UP, yaw * 0.5), 1.0)
		_turn("head", Quaternion(Vector3.UP, yaw * 0.5), 1.0)

	func _gesture(w: float) -> void:
		var beat := sin(_t * 11.0)
		match _last_act:
			"cheer":
				_arm("L", Vector3(0.38, 1.95 + 0.07 * beat, 0.12), w)
				_arm("R", Vector3(-0.38, 1.95 + 0.07 * beat, 0.12), w)
			"kick":
				var k := clampf(1.0 - figure.body.gesture_left / 0.9, 0.0, 1.0)
				_leg("R", Vector3(-0.08, 0.12 + 0.35 * maxf(0.0, k - 0.5), lerpf(-0.45, 0.75, smoothstep(0.25, 0.6, k))), w)
				_leg("L", Vector3(0.10, 0.08, 0.0), w)
			"high_five":
				_arm("R", Vector3(-0.22, 1.72, 0.48), w)
			"shrug":
				_arm("L", Vector3(0.50, 1.20 + 0.03 * beat, 0.30), w)
				_arm("R", Vector3(-0.50, 1.20 + 0.03 * beat, 0.30), w)
				_turn("head", Quaternion(Vector3.BACK, 0.25), w)
			"bow":
				_turn("spine", Quaternion(Vector3.RIGHT, 0.75), w)
				_turn("chest", Quaternion(Vector3.RIGHT, 0.35), w)
			"laugh":
				_turn("chest", Quaternion(Vector3.RIGHT, 0.12 + 0.10 * beat), w)
				_turn("head", Quaternion(Vector3.RIGHT, -0.30), w)
				_arm("L", Vector3(0.08, 1.12, 0.24), w)
