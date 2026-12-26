class_name GolfCreatureFigure
extends Node3D
## Draws one GolfCreature. Built at size 1 (about 2 m long, facing +X) and scaled.

const PARTS := {  # [shape, [forward, up, right], [length, height, width], colour]
	"ufo": [["ball", [0, 0.9, 0], [2.2, 0.5, 2.2], "#9aa4b2"], ["ball", [0, 1.15, 0], [1.0, 0.8, 1.0], "#7fe3d0"], ["cylinder", [0, 0.78, 0], [2.5, 0.08, 2.5], "#5b6472"],
		["ball", [0.95, 0.8, 0], [0.16, 0.16, 0.16], "#ffe066"], ["ball", [-0.95, 0.8, 0], [0.16, 0.16, 0.16], "#ffe066"], ["ball", [0, 0.8, 0.95], [0.16, 0.16, 0.16], "#ff7b7b"], ["ball", [0, 0.8, -0.95], [0.16, 0.16, 0.16], "#ff7b7b"]],
	"ghost": [["ball", [0, 1.35, 0], [0.95, 1.0, 0.95], "#f2f4ff"], ["cylinder", [0, 0.8, 0], [0.95, 1.1, 0.95], "#e6e9fb"], ["ball", [0.42, 1.45, 0.17], [0.12, 0.22, 0.14], "#20222e"], ["ball", [0.42, 1.45, -0.17], [0.12, 0.22, 0.14], "#20222e"],
		["ball", [0.45, 1.15, 0], [0.1, 0.2, 0.16], "#20222e"], ["ball", [0.25, 1.0, 0.55], [0.5, 0.2, 0.2], "#f2f4ff"], ["ball", [0.25, 1.0, -0.55], [0.5, 0.2, 0.2], "#f2f4ff"]],
	"robot": [["box", [0, 0.95, 0], [0.6, 0.8, 0.8], "#8d99ae"], ["box", [0.05, 1.6, 0], [0.5, 0.42, 0.55], "#cbd3e0"], ["ball", [0.3, 1.64, 0.13], [0.1, 0.14, 0.14], "#ff4d4d"], ["ball", [0.3, 1.64, -0.13], [0.1, 0.14, 0.14], "#ff4d4d"],
		["cylinder", [0, 0.3, 0.22], [0.2, 0.6, 0.2], "#5c6678"], ["cylinder", [0, 0.3, -0.22], [0.2, 0.6, 0.2], "#5c6678"], ["box", [0.2, 1.0, 0.52], [0.7, 0.16, 0.16], "#5c6678"], ["box", [0.2, 1.0, -0.52], [0.7, 0.16, 0.16], "#5c6678"],
		["cylinder", [0, 1.95, 0], [0.04, 0.3, 0.04], "#5c6678"], ["ball", [0, 2.12, 0], [0.12, 0.12, 0.12], "#ffcc33"]],
	"duck": [["ball", [-0.1, 0.62, 0], [1.6, 0.95, 1.05], "#ffd23f"], ["ball", [0.6, 1.3, 0], [0.75, 0.7, 0.7], "#ffd23f"], ["box", [1.05, 1.24, 0], [0.36, 0.1, 0.34], "#f3722c"], ["ball", [0.85, 1.42, 0.24], [0.12, 0.14, 0.1], "#1b1b1b"],
		["ball", [0.85, 1.42, -0.24], [0.12, 0.14, 0.1], "#1b1b1b"], ["cone", [-0.95, 0.85, 0], [0.4, 0.5, 0.4], "#f5bd1f"], ["ball", [-0.15, 0.7, 0.5], [0.95, 0.5, 0.25], "#f5bd1f"], ["ball", [-0.15, 0.7, -0.5], [0.95, 0.5, 0.25], "#f5bd1f"]],
}

var creature: GolfCreature
var _model := Node3D.new()
var _wings: Array[Node3D] = []
var _neck: Array[Node3D] = []
var _legs: Array[Node3D] = []
var _tail: Array[Node3D] = []
var _materials: Array[StandardMaterial3D] = []
var _own: Array[Color] = []
var _shown_tint := ""
var _t := 0.0
var _fire := CPUParticles3D.new()
var _glow := OmniLight3D.new()
var _fire_left := 0.0


static func make(p_creature: GolfCreature) -> GolfCreatureFigure:
	var f := GolfCreatureFigure.new()
	f.creature = p_creature
	f.add_child(f._model)
	match p_creature.spec["look"]:
		"dragon": f._dragon()
		"none": pass
		"parts":
			for p: Dictionary in p_creature.spec["parts"]:
				f._part(f._model, p["shape"], p["at"], p["size"], Color(p["colour"]))
		_:
			for p: Array in PARTS[p_creature.spec["look"]]:
				f._part(f._model, p[0], p[1], p[2], Color(p[3]))
	f._light_fire()
	f.follow(1.0)
	return f


func _part(parent: Node3D, shape: String, at: Array, size: Array, colour: Color, tilt: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	match shape:
		"box": n.mesh = BoxMesh.new()
		"ball":
			n.mesh = SphereMesh.new()
			(n.mesh as SphereMesh).radial_segments = 20
			(n.mesh as SphereMesh).rings = 10
		_:
			var c := CylinderMesh.new()
			c.height = 1.0
			c.bottom_radius = 0.5
			c.top_radius = 0.0 if shape == "cone" else 0.5
			c.radial_segments = 18
			n.mesh = c
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.roughness = 0.65
	n.material_override = m
	_materials.append(m)
	_own.append(colour)
	n.transform = Transform3D(Basis.from_euler(tilt) * Basis.from_scale(Vector3(size[0], size[1], size[2])), Vector3(at[0], at[1], at[2]))
	parent.add_child(n)
	return n


func _joint(parent: Node3D, at: Vector3) -> Node3D:
	var j := Node3D.new()
	j.position = at
	parent.add_child(j)
	return j


func _dragon() -> void:
	var skin := Color("#4f9d4a")
	var belly := Color("#d8c778")
	var dark := Color("#2f6b35")
	_part(_model, "ball", [-0.05, 0.85, 0], [1.25, 0.75, 0.7], skin)
	_part(_model, "ball", [0.05, 0.74, 0], [1.0, 0.6, 0.55], belly)
	# Neck and head: a chain of joints that sways.
	var at: Node3D = _joint(_model, Vector3(0.48, 1.0, 0))
	for i in 4:
		_part(at, "ball", [0.08, 0.1, 0], [0.38 - i * 0.03, 0.40 - i * 0.03, 0.34 - i * 0.03], skin)
		_part(at, "cone", [-0.08, 0.27, 0], [0.12, 0.2, 0.05], dark)
		_neck.append(at)
		at = _joint(at, Vector3(0.15, 0.2, 0))
	_part(at, "ball", [0.12, 0.05, 0], [0.5, 0.34, 0.36], skin)
	_part(at, "ball", [0.38, 0.0, 0], [0.4, 0.2, 0.26], skin)
	_part(at, "box", [0.36, -0.1, 0], [0.36, 0.05, 0.2], belly)
	for side: float in [-1.0, 1.0]:
		_part(at, "ball", [0.22, 0.16, 0.13 * side], [0.12, 0.12, 0.07], Color("#ffd23f"))
		_part(at, "ball", [0.27, 0.16, 0.155 * side], [0.05, 0.09, 0.04], Color("#1b1b1b"))
		_part(at, "cone", [-0.1, 0.27, 0.11 * side], [0.08, 0.3, 0.08], Color("#efe6c8"), Vector3(0, 0, 0.6))
		_part(at, "ball", [0.55, 0.06, 0.06 * side], [0.05, 0.05, 0.05], dark)
		for k in 3:
			_part(at, "cone", [0.3 + k * 0.1, -0.09, 0.09 * side], [0.04, 0.08, 0.04], Color("#fbfbf3"), Vector3(PI, 0, 0))
		# Wings: an arm and three webs, hinged at the shoulder.
		var wing := _joint(_model, Vector3(0.1, 1.1, 0.25 * side))
		_part(wing, "box", [0.05, 0, 0.55 * side], [0.07, 0.07, 1.1], dark)
		var web := MeshInstance3D.new()
		var im := ImmediateMesh.new()
		im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		var tips := [Vector3(0.05, 0, 0), Vector3(0.05, 0, 1.1 * side), Vector3(-0.35, 0, 1.75 * side), Vector3(-0.5, 0, 1.15 * side), Vector3(-0.85, 0, 1.0 * side), Vector3(-0.6, 0, 0.55 * side), Vector3(-0.8, 0, 0.1 * side)]
		for k in range(1, tips.size() - 1):
			for v: Vector3 in [tips[0], tips[k], tips[k + 1]]:
				im.surface_set_normal(Vector3.UP)
				im.surface_add_vertex(v)
		im.surface_end()
		web.mesh = im
		var m := StandardMaterial3D.new()
		m.albedo_color = Color("#c9702f")
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		web.material_override = m
		_materials.append(m)
		_own.append(m.albedo_color)
		wing.add_child(web)
		_wings.append(wing)
		for front: float in [0.32, -0.38]:
			var leg := _joint(_model, Vector3(front, 0.62, 0.28 * side))
			_part(leg, "ball", [0, -0.05, 0], [0.32, 0.42, 0.22], skin)
			_part(leg, "cylinder", [0.02, -0.35, 0], [0.14, 0.4, 0.14], skin)
			_part(leg, "ball", [0.1, -0.56, 0], [0.32, 0.12, 0.2], dark)
			_legs.append(leg)
	at = _joint(_model, Vector3(-0.55, 0.85, 0))
	for i in 5:
		_part(at, "ball", [-0.12, 0, 0], [0.42, 0.36 - i * 0.055, 0.32 - i * 0.05], skin)
		_part(at, "cone", [-0.1, 0.2 - i * 0.02, 0], [0.12, 0.18, 0.05], dark)
		_tail.append(at)
		at = _joint(at, Vector3(-0.27, -0.02, 0))
	_part(at, "cone", [-0.12, 0, 0], [0.24, 0.32, 0.06], Color("#c9702f"), Vector3(0, 0, PI / 2.0))


func _light_fire() -> void:
	_fire.emitting = false
	_fire.amount = 220
	_fire.lifetime = 0.7
	_fire.direction = Vector3(1, -0.12, 0)
	_fire.spread = 13.0
	_fire.gravity = Vector3(0, 2.0, 0)
	_fire.scale_amount_min = 0.5
	_fire.scale_amount_max = 1.1
	_fire.local_coords = false
	var puff := SphereMesh.new()
	puff.radius = 0.3
	puff.height = 0.6
	puff.radial_segments = 8
	puff.rings = 4
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	puff.material = m
	_fire.mesh = puff
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1.0, 0.95, 0.6, 0.95), Color(1.0, 0.6, 0.12, 0.85), Color(0.9, 0.2, 0.05, 0.6), Color(0.25, 0.2, 0.2, 0.0)])
	g.offsets = PackedFloat32Array([0.0, 0.3, 0.65, 1.0])
	_fire.color_ramp = g
	var grow := Curve.new()
	grow.add_point(Vector2(0, 0.3))
	grow.add_point(Vector2(1, 1.0))
	_fire.scale_amount_curve = grow
	add_child(_fire)
	_glow.light_color = Color(1.0, 0.6, 0.2)
	_glow.light_energy = 0.0
	add_child(_glow)


func breathe(reach: float) -> void:
	_fire_left = 1.0
	_fire.initial_velocity_min = reach / 0.7 * 0.8
	_fire.initial_velocity_max = reach / 0.7
	_glow.omni_range = reach
	_fire.emitting = true


func _process(delta: float) -> void:
	follow(1.0 - exp(-14.0 * delta))
	_t += delta * (0.5 + 0.12 * creature.speed_now)
	_fire_left -= delta
	if _fire_left < 0.0:
		_fire.emitting = false
	_glow.light_energy = 5.0 if _fire_left > 0.0 else 0.0
	var beat := sin(_t * TAU * 1.3)
	var up := creature.height > 0.4
	for i in _wings.size():
		var side := -1.0 if i == 0 else 1.0
		_wings[i].rotation.x = -side * (0.15 + 0.7 * beat if up else 0.95 + 0.06 * beat)
	for i in _neck.size():
		_neck[i].rotation.z = 0.05 * sin(_t * 3.0 + i * 0.6) - (0.22 if _fire_left > 0.0 else 0.0)
		_neck[i].rotation.y = 0.07 * sin(_t * 2.1 + i * 0.5)
	for i in _tail.size():
		_tail[i].rotation.y = 0.16 * sin(_t * 2.6 - i * 0.7)
	for i in _legs.size():
		_legs[i].rotation.z = 0.55 * sin(_t * TAU * 1.6 + (PI if i in [0, 3] else 0.0)) * minf(1.0, creature.speed_now * 0.4) if not up else -0.5
	if _shown_tint != creature.tint:
		_shown_tint = creature.tint
		for i in _materials.size():
			_materials[i].albedo_color = _own[i] if _shown_tint == "" else _own[i].lerp(Color(_shown_tint), 0.65)


func follow(share: float) -> void:
	visible = creature.is_there()
	var m := creature.middle()
	var want := GolfCourse.to_3d(m.x, m.y - creature.size * 0.8, m.z)
	position = want if position.distance_to(want) > 15.0 else position.lerp(want, share)
	var way := Vector2.from_angle(creature.yaw)
	rotation.y = lerp_angle(rotation.y, atan2(way.x, way.y), share)  # local +X points along yaw
	_model.scale = _model.scale.lerp(Vector3.ONE * creature.size, share)
	if creature.spec["look"] in ["ufo", "ghost"]:
		_model.position.y = 0.15 * sin(_t * 4.0) * creature.size
	_fire.position = Vector3(1.9, 1.75, 0) * creature.size if creature.spec["look"] == "dragon" else Vector3(0.9, 1.0, 0) * creature.size
	_glow.position = _fire.position + Vector3(1.5, 0, 0)
