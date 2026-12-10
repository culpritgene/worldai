extends Node3D
## A cat: wanders the floor, hops onto favourite spots (sofa, cat trees, desk, fridge...) to nap,
## and sits for petting. Spots are the CatSpot* empties authored in Blender.

const Interactable := preload("res://scripts/interactable.gd")
const REST_POSES := ["Loaf", "Sleep", "Sprawl", "Sit", "Loaf", "Sleep"]

var world: Node
var cat_name := "Cat"
var model: Node3D
var anim: AnimationPlayer
var state := "idle"
var timer := 2.0
var target := Vector3.ZERO
var after_walk := ""
var spot: Node3D = null
var on_spot := false
var hop_tween: Tween
var heart_timer := 0.0
var speed := 0.45
var fixed := false   # kittens in their enclosure stay put
var fixed_pose := "Sleep"


func setup(w: Node, d: Dictionary) -> void:
	world = w
	cat_name = d.name
	name = cat_name.replace(" ", "")
	model = load("res://assets/cat.glb").instantiate()
	model.scale = Vector3.ONE * d.get("scale", 1.15)
	add_child(model)
	anim = model.find_child("AnimationPlayer", true, false)
	for n in anim.get_animation_list():
		anim.get_animation(n).loop_mode = Animation.LOOP_LINEAR
	_colorize(d)
	global_position = Vector3(d.pos[0], 0, d.pos[1])
	rotation.y = randf() * TAU
	anim.play("Idle")
	speed = randf_range(0.38, 0.55)
	timer = randf_range(1.0, 4.0)
	if d.has("pose"):
		fixed = true
		fixed_pose = d.pose
		rotation.y = deg_to_rad(d.get("rot", 0.0))
		global_position.y = d.get("y", 0.0)
		state = "fixed"
		anim.play(fixed_pose)
		anim.seek(randf() * 2.0)
	var it := Interactable.new()
	add_child(it)
	it.setup(w, "cat", self, {"title": cat_name})


func _colorize(d: Dictionary) -> void:
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var src: Material = mi.mesh.surface_get_material(i)
			if src == null:
				continue
			var m: Material = null
			match src.resource_name:
				"Fur":
					if d.fur == "tabby":
						m = ShaderMaterial.new()
						m.shader = preload("res://shaders/tabby.gdshader")
					else:
						m = _flat(Color(d.fur), 0.75)
				"FurWhite":
					m = _flat(Color(d.white), 0.8)
				"Collar":
					m = _flat(Color(d.collar), 0.4)
			if m:
				mi.set_surface_override_material(i, m)


func _flat(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m


func _process(delta: float) -> void:
	match state:
		"idle":
			timer -= delta
			if timer <= 0.0:
				_decide()
		"rest":
			timer -= delta
			if timer <= 0.0:
				_leave_spot()
		"walk":
			var to := target - global_position
			to.y = 0
			if to.length() < 0.05:
				_arrived()
			else:
				global_position += to.normalized() * min(speed * delta, to.length())
				rotation.y = lerp_angle(rotation.y, atan2(to.x, to.z), 8.0 * delta)
		"petted":
			heart_timer -= delta
			if heart_timer <= 0.0:
				heart_timer = 0.8
				_heart()


func _decide() -> void:
	if on_spot:
		_leave_spot()
		return
	var r := randf()
	if r < 0.45 and _go_to_spot():
		return
	if r < 0.88 and _wander():
		return
	anim.play("Sit" if randf() < 0.5 else "Loaf", 0.4)
	state = "idle"
	timer = randf_range(5.0, 12.0)


func _wander() -> bool:
	for _i in 8:
		var p: Vector3 = world.random_floor_point()
		if p.distance_to(global_position) > 0.8 and world.line_clear(global_position, p):
			_walk_to(p, "")
			return true
	return false


func _go_to_spot() -> bool:
	var spots: Array = world.cat_spots.duplicate()
	spots.shuffle()
	for s in spots:
		if _spot_taken(s):
			continue
		var a = _approach_for(s)
		if a != null and world.line_clear(global_position, a):
			spot = s
			_walk_to(a, "hop_up")
			return true
	return false


func _spot_taken(s: Node3D) -> bool:
	for c in world.cats:
		if c != self and c.spot == s:
			return true
	return false


## A free floor point next to a spot, preferring the side facing the middle of the room.
func _approach_for(s: Node3D):
	var sp := s.global_position
	var base := Vector3(sp.x, 0, sp.z)
	var centre := Vector3(1.8, 0, 3.8)
	var best = null
	for k in [0.4, 0.6, 0.8]:
		for i in 12:
			var ang := TAU * i / 12.0
			var p: Vector3 = base + Vector3(cos(ang), 0, sin(ang)) * k
			if world.is_floor_free(p, 0.14) and (best == null or p.distance_to(centre) < best.distance_to(centre)):
				best = p
		if best != null:
			return best
	return null


func _walk_to(p: Vector3, then: String) -> void:
	target = p
	after_walk = then
	state = "walk"
	anim.play("Walk", 0.2)


func _arrived() -> void:
	if after_walk == "hop_up" and spot:
		var s := spot
		_hop(s.global_position, func():
			on_spot = true
			state = "rest"
			timer = randf_range(15.0, 40.0)
			rotation.y = s.global_rotation.y + randf_range(-0.8, 0.8)
			anim.play(REST_POSES[randi() % REST_POSES.size()], 0.4))
	else:
		state = "idle"
		timer = randf_range(2.0, 7.0)
		anim.play(["Idle", "Sit", "Idle", "Loaf"][randi() % 4], 0.3)


func _hop(to: Vector3, done: Callable) -> void:
	state = "hop"
	anim.play("Idle", 0.1)
	var from := global_position
	var flat := to - from
	flat.y = 0
	if flat.length() > 0.01:
		rotation.y = atan2(flat.x, flat.z)
	var lift: float = 0.2 + abs(to.y - from.y) * 0.35
	hop_tween = create_tween()
	hop_tween.tween_method(func(t: float):
		global_position = from.lerp(to, t) + Vector3(0, sin(t * PI) * lift, 0), 0.0, 1.0, 0.5)
	hop_tween.tween_callback(done)


func _leave_spot() -> void:
	if not on_spot:
		state = "idle"
		return
	var a = _approach_for(spot) if spot else null
	if a == null:
		a = world.random_floor_point()
	on_spot = false
	spot = null
	_hop(a, func():
		state = "idle"
		timer = randf_range(1.0, 3.0)
		anim.play("Idle", 0.3))


## Park the cat on a named spot right away (used by the screenshot tour).
func rest_at(spot_name: String, pose: String) -> void:
	for s in world.cat_spots:
		if s.name == spot_name:
			spot = s
			on_spot = true
			global_position = s.global_position
			rotation.y = s.global_rotation.y
			state = "rest"
			timer = 999.0
			anim.play(pose)
			return


func start_petting(p: Node3D) -> void:
	if hop_tween and hop_tween.is_running():
		hop_tween.custom_step(10.0)
	state = "petted"
	var d := p.global_position - global_position
	d.y = 0
	if d.length() > 0.01:
		rotation.y = atan2(d.x, d.z)
	anim.play("Petted", 0.3)
	heart_timer = 0.2


func stop_petting() -> void:
	if fixed:
		state = "fixed"
		anim.play(fixed_pose, 0.5)
	elif on_spot:
		state = "rest"
		timer = randf_range(6.0, 15.0)
		anim.play("Loaf", 0.4)
	else:
		state = "idle"
		timer = randf_range(1.0, 3.0)
		anim.play("Idle", 0.3)


func _heart() -> void:
	var l := Label3D.new()
	l.text = "♥" if randf() < 0.7 else "prrr"
	l.font_size = 64
	l.pixel_size = 0.003
	l.modulate = Color(1.0, 0.45, 0.65)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	get_parent().add_child(l)
	l.global_position = global_position + Vector3(randf_range(-0.08, 0.08), 0.45, 0)
	var tw := l.create_tween().set_parallel()
	tw.tween_property(l, "global_position:y", l.global_position.y + 0.45, 1.4)
	tw.tween_property(l, "modulate:a", 0.0, 1.4)
	tw.chain().tween_callback(l.queue_free)
