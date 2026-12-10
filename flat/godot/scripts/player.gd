extends CharacterBody3D
## Denis: third/first-person controller, interaction prompt, and pose state.

const WALK := 1.5
const RUN := 3.6
const PLAYER_LAYER := 2  # render layer bit for Denis's body (hidden from the camera in first person)
const FREE_POSES := {"pose_1": "Wave", "pose_2": "Stretch", "pose_3": "Think", "pose_4": "Dance", "pose_5": "SitFloor"}

var world: Node
var hud: CanvasLayer
var model: Node3D
var anim: AnimationPlayer
var yaw_pivot: Node3D
var pitch_pivot: Node3D
var arm: SpringArm3D
var camera: Camera3D
var collider: CollisionShape3D

var facing := 0.0          # model yaw
var cam_yaw := 0.0
var cam_pitch := -0.25
var zoom := 2.6
var first_person := false
var posing := false
var pose_exit: Callable
var pose_return := Vector3.ZERO
var pose_yaw := 0.0
var one_shot := 0.0
var focus_target: Node = null
var input_enabled := true


func setup(w: Node, h: CanvasLayer, pos: Vector3, yaw: float) -> void:
	world = w
	hud = h
	global_position = pos
	facing = yaw
	cam_yaw = yaw + PI
	collider = CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.24
	cap.height = 1.75
	collider.shape = cap
	collider.position.y = 0.875
	add_child(collider)
	collision_mask = 1 | 4
	model = load("res://assets/denis.glb").instantiate()
	add_child(model)
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		mi.layers = PLAYER_LAYER
	anim = model.find_child("AnimationPlayer", true, false)
	for name in anim.get_animation_list():
		anim.get_animation(name).loop_mode = Animation.LOOP_LINEAR
	anim.play("Idle")
	# camera rig: yaw pivot follows Denis's head height, spring arm keeps the camera out of walls
	yaw_pivot = Node3D.new()
	yaw_pivot.top_level = true
	add_child(yaw_pivot)
	pitch_pivot = Node3D.new()
	yaw_pivot.add_child(pitch_pivot)
	arm = SpringArm3D.new()
	arm.spring_length = zoom
	arm.margin = 0.15
	arm.collision_mask = 1  # walls only
	arm.add_excluded_object(get_rid())
	var probe := SphereShape3D.new()
	probe.radius = 0.12
	arm.shape = probe
	pitch_pivot.add_child(arm)
	camera = Camera3D.new()
	camera.fov = 70
	camera.near = 0.05
	arm.add_child(camera)
	camera.current = true
	_update_camera(0.0)


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom = max(0.8, zoom - 0.25)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom = min(5.0, zoom + 0.25)
	elif event is InputEventMouseMotion:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			cam_yaw -= event.relative.x * 0.004
			cam_pitch = clamp(cam_pitch - event.relative.y * 0.004, -1.3, 1.0)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("toggle_view"):
		first_person = not first_person
	elif event.is_action_pressed("toggle_help"):
		hud.toggle_help()
	else:
		for i in 3:
			if event.is_action_pressed("action_%d" % (i + 1)):
				_do_action(i)
				return
		for p in FREE_POSES:
			if event.is_action_pressed(p):
				if posing and anim.current_animation == FREE_POSES[p]:
					exit_pose()
				else:
					enter_pose(FREE_POSES[p], global_position, facing)
				return


func _physics_process(delta: float) -> void:
	var input := Vector2.ZERO
	if input_enabled:
		input = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if posing:
		if input.length() > 0.3:
			exit_pose()
		_update_camera(delta)
		_update_focus()
		return
	var dir := Vector3(input.x, 0, input.y).rotated(Vector3.UP, cam_yaw)
	var speed := RUN if Input.is_action_pressed("run") else WALK
	var target_v := dir * speed
	velocity.x = move_toward(velocity.x, target_v.x, 12.0 * delta)
	velocity.z = move_toward(velocity.z, target_v.z, 12.0 * delta)
	velocity.y = 0.0 if is_on_floor() else velocity.y - 9.8 * delta
	move_and_slide()
	var flat := Vector2(velocity.x, velocity.z)
	if first_person:
		facing = cam_yaw - PI
	elif flat.length() > 0.2:
		facing = lerp_angle(facing, atan2(velocity.x, velocity.z), 10.0 * delta)
	model.rotation.y = facing
	one_shot = max(0.0, one_shot - delta)
	if one_shot <= 0.0:
		var a := "Idle"
		if flat.length() > 2.2:
			a = "Run"
		elif flat.length() > 0.15:
			a = "Walk"
		if anim.current_animation != a:
			anim.play(a, 0.25)
		anim.speed_scale = clamp(flat.length() / (WALK if a == "Walk" else RUN), 0.6, 1.4) if a != "Idle" else 1.0
	_update_camera(delta)
	_update_focus()


func _update_camera(delta: float) -> void:
	var head_h := 1.62
	if posing:
		var hip_drop := {"Sit": 0.45, "SitRelaxed": 0.5, "SitType": 0.42, "Lie": 1.0, "Pet": 0.6, "SitFloor": 0.85}
		head_h -= hip_drop.get(anim.current_animation, 0.0)
	yaw_pivot.global_position = global_position + Vector3(0, head_h, 0)
	yaw_pivot.rotation.y = cam_yaw
	pitch_pivot.rotation.x = cam_pitch
	if first_person:
		arm.spring_length = 0.0
		camera.position = Vector3.ZERO
		camera.cull_mask = 0xFFFFF & ~PLAYER_LAYER
	else:
		arm.spring_length = lerp(arm.spring_length, zoom, 1.0 if delta == 0.0 else min(1.0, 8.0 * delta))
		# hide Denis when a wall pushes the camera into his head
		camera.cull_mask = 0xFFFFF if arm.get_hit_length() > 0.6 else 0xFFFFF & ~PLAYER_LAYER


func _update_focus() -> void:
	var best: Node = null
	var best_score := INF
	for it in get_tree().get_nodes_in_group("interactable"):
		var f: Dictionary = it.focus()
		var p: Vector3 = f.pos
		var d := Vector2(p.x - global_position.x, p.z - global_position.z).length()
		if d > f.radius:
			continue
		var score: float = d + f.get("bias", 0.0)
		if score < best_score:
			best_score = score
			best = it
	focus_target = best
	if best == null:
		hud.set_prompt("", [])
	else:
		var acts: Array = best.actions(self)
		if posing:
			acts = [{"label": "Stand up (or move)", "id": "__stand"}] + acts
		hud.set_prompt(best.title.capitalize(), acts)
	if best == null and posing:
		hud.set_prompt("", [{"label": "Stand up (or move)", "id": "__stand"}])


func _do_action(i: int) -> void:
	var acts: Array = []
	if focus_target:
		acts = focus_target.actions(self)
	if posing:
		acts = [{"id": "__stand"}] + acts
	if i >= acts.size():
		return
	if acts[i].id == "__stand":
		exit_pose()
		return
	if posing:
		exit_pose(false)
	focus_target.perform(acts[i].id, self)


## Move Denis onto an anchor and hold an animation until he moves (or presses E).
func enter_pose(anim_name: String, pos: Vector3, yaw: float, on_exit: Callable = Callable()) -> void:
	if posing:
		exit_pose(false)
	posing = true
	pose_yaw = yaw
	pose_exit = on_exit
	world.disturb_cats(pos)
	pose_return = global_position
	velocity = Vector3.ZERO
	collider.set_deferred("disabled", true)
	var tw := create_tween().set_parallel().set_trans(Tween.TRANS_SINE)
	tw.tween_property(self, "global_position", pos, 0.35)
	tw.tween_method(func(v): facing = v; model.rotation.y = v, facing, facing + wrapf(yaw - facing, -PI, PI), 0.35)
	anim.speed_scale = 1.0
	anim.play(anim_name, 0.35)


func exit_pose(move_back := true) -> void:
	if not posing:
		return
	posing = false
	if pose_exit.is_valid():
		pose_exit.call()
	pose_exit = Callable()
	if move_back and pose_return.distance_to(global_position) > 0.05:
		var back := Vector3(pose_return.x, 0.0, pose_return.z)
		create_tween().set_trans(Tween.TRANS_SINE).tween_property(self, "global_position", back, 0.3)
	collider.set_deferred("disabled", false)
	anim.play("Idle", 0.3)


## Short gesture (opening a door) without entering a pose.
func play_once(anim_name: String, seconds := 0.8) -> void:
	if posing:
		return
	anim.play(anim_name, 0.2)
	one_shot = seconds
