class_name GolfView
extends Node3D
## Draws a golf hole and its balls. Knows nothing about turns: the game tells it
## which course to show, where balls are, and which tracks to play.

const COLOURS: Array[Color] = [Color(1.0, 0.95, 0.35), Color(0.45, 0.8, 1.0), Color(1.0, 0.55, 0.8), Color(0.7, 1.0, 0.6)]
const BALL_SCALE := 0.013  # balls never look smaller than this share of their distance

var course: GolfCourse
var camera := Camera3D.new()
var second_view := SubViewport.new()
var _second_camera := Camera3D.new()
var _hole_node: Node3D
var _balls: Dictionary = {}   # golfer -> MeshInstance3D
var _resting: Dictionary = {}  # golfer -> point on or above the ground
var _trails: Dictionary = {}  # golfer -> MeshInstance3D
var _aim := MeshInstance3D.new()
var _flag: Node3D
var _want := Transform3D.IDENTITY
var _speed := 4.0


func _ready() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	var e := env.environment
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	var sky := ProceduralSkyMaterial.new()
	sky.sky_top_color = Color(0.25, 0.47, 0.78)
	sky.sky_horizon_color = Color(0.74, 0.84, 0.92)
	sky.ground_horizon_color = Color(0.60, 0.70, 0.66)
	sky.ground_bottom_color = Color(0.20, 0.32, 0.20)
	e.sky.sky_material = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.80, 0.82, 0.76)
	e.ambient_light_energy = 0.55
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.fog_enabled = true
	e.fog_light_color = Color(0.74, 0.84, 0.92)
	e.fog_density = 0.0009
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, -38, 0)
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 220.0
	add_child(sun)
	camera.fov = 55
	camera.far = 900.0
	add_child(camera)
	second_view.size = Vector2i(400, 240)
	second_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(second_view)
	_second_camera.fov = 50
	_second_camera.far = 900.0
	second_view.add_child(_second_camera)
	_aim.material_override = _flat_material(Color(1, 1, 1, 0.85))
	add_child(_aim)


func _process(delta: float) -> void:
	camera.global_transform = camera.global_transform.interpolate_with(_want, 1.0 - exp(-_speed * delta))
	for g: String in _balls:
		var b: MeshInstance3D = _balls[g]
		var size := maxf(0.06, camera.global_position.distance_to(b.global_position) * BALL_SCALE * 0.25)
		b.scale = Vector3.ONE * size
		b.position = _resting[g] + Vector3(0, size, 0)


func look(from: Vector3, at: Vector3, speed: float = 4.0, cut: bool = false) -> void:
	if from.distance_to(at) < 0.1:
		return
	if course:
		from.y = maxf(from.y, course.height(-from.z, from.x) + 1.2)
	_want = Transform3D(Basis.IDENTITY, from).looking_at(at, Vector3.UP)
	_speed = speed
	if cut:
		camera.global_transform = _want


func spot(at: Array) -> Vector3:
	return GolfCourse.to_3d(at[0], course.height(at[0], at[1]), at[1])


func show_course(p_course: GolfCourse, cup_radius: float) -> void:
	course = p_course
	if _hole_node:
		_hole_node.queue_free()
	_hole_node = Node3D.new()
	add_child(_hole_node)
	_hole_node.add_child(_ground())
	for f in course.paints:
		if f["surface"] == "water":
			_hole_node.add_child(_pond(f))
	for o in course.objects:
		_hole_node.add_child(_object(o))
	_flag = _cup(cup_radius)
	_hole_node.add_child(_flag)


func place_ball(golfer: String, index: int, at: Array, shown: bool) -> void:
	if not _balls.has(golfer):
		var b := MeshInstance3D.new()
		b.mesh = _sphere(1.0)
		b.material_override = StandardMaterial3D.new()
		(b.material_override as StandardMaterial3D).albedo_color = COLOURS[index % COLOURS.size()]
		(b.material_override as StandardMaterial3D).emission_enabled = true
		(b.material_override as StandardMaterial3D).emission = COLOURS[index % COLOURS.size()] * 0.35
		add_child(b)
		_balls[golfer] = b
		var t := MeshInstance3D.new()
		t.material_override = _flat_material(Color(COLOURS[index % COLOURS.size()], 0.8))
		add_child(t)
		_trails[golfer] = t
	_resting[golfer] = spot(at)
	(_balls[golfer] as Node3D).visible = shown


## Play tracks together. Follows `mine` with the main camera and `other` with the small view.
## Returns when every ball has stopped.
func play_shots(tracks: Dictionary, mine: String, other: String, pace: float = 1.0) -> void:
	hide_aim()
	second_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if tracks.has(other) and tracks.has(mine) else SubViewport.UPDATE_DISABLED
	var longest := 0.0
	for g: String in tracks:
		longest = maxf(longest, (tracks[g].size() - 1) / GolfPhysics.TRACK_HZ)
	var lead := mine if tracks.has(mine) else str(tracks.keys()[0])
	var t := 0.0
	while t < longest + 0.7:
		await get_tree().process_frame
		t += minf(get_process_delta_time(), 0.1) * pace
		for g: String in tracks:
			var track: Array = tracks[g]
			var p := _at(track, t)
			(_balls[g] as Node3D).visible = true
			_resting[g] = p
			_draw_trail(g, track, t)
		_follow(tracks[lead], t)
		if second_view.render_target_update_mode == SubViewport.UPDATE_ALWAYS:
			var o := _chase(tracks[other], t)
			_second_camera.global_transform = Transform3D(Basis.IDENTITY, o[0]).looking_at(o[1], Vector3.UP)
	second_view.render_target_update_mode = SubViewport.UPDATE_DISABLED


func clear_trails() -> void:
	for g: String in _trails:
		(_trails[g] as MeshInstance3D).mesh = null


## A line on the ground along the aim, with a ring where the planned shot would
## stop on flat ground in still air.
func show_aim(from: Array, heading: float, reach: float, full: float) -> void:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var start := Vector2(from[0], from[1])
	var dir := Vector2.from_angle(heading)
	var side := dir.orthogonal()
	var steps := clampi(int(reach / 2.0), 6, 120)
	for i in steps:
		if i % 2 == 1:
			continue
		var a := start + dir * reach * i / steps
		var b := start + dir * reach * (i + 1) / steps
		var w := 0.05 + 0.0035 * a.distance_to(start)
		_quad(im, a - side * w, a + side * w, b + side * w, b - side * w)
	var ring := maxf(0.25, reach * 0.022)
	for i in 24:
		var a0 := i * TAU / 24.0
		var a1 := (i + 1) * TAU / 24.0
		var c := start + dir * reach
		_quad(im, c + Vector2.from_angle(a0) * ring * 0.8, c + Vector2.from_angle(a0) * ring, c + Vector2.from_angle(a1) * ring, c + Vector2.from_angle(a1) * ring * 0.8)
	if full > reach:
		var c := start + dir * full
		_quad(im, c - side * ring - dir * 0.15, c + side * ring - dir * 0.15, c + side * ring + dir * 0.15, c - side * ring + dir * 0.15)
	im.surface_end()
	_aim.mesh = im
	_aim.visible = true


func hide_aim() -> void:
	_aim.visible = false


func _quad(im: ImmediateMesh, a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> void:
	for p: Vector2 in [a, b, c, a, c, d]:
		im.surface_add_vertex(GolfCourse.to_3d(p.x, course.height(p.x, p.y) + 0.12, p.y))


func _at(track: Array, t: float) -> Vector3:
	var x := clampf(t * GolfPhysics.TRACK_HZ, 0.0, track.size() - 1.0)
	var i := mini(int(x), track.size() - 1)
	var j := mini(i + 1, track.size() - 1)
	return _p(track[i]).lerp(_p(track[j]), x - i)


static func _p(a: Array) -> Vector3:
	return GolfCourse.to_3d(a[0], a[1], a[2])


func _chase(track: Array, t: float) -> Array[Vector3]:
	var p := _at(track, t)
	var goal := _p(track[-1])
	var way := (goal - _p(track[0])) * Vector3(1, 0, 1)
	way = way.normalized() if way.length() > 0.1 else Vector3.FORWARD
	var total := goal.distance_to(_p(track[0]))
	var back := clampf(total * 0.09, 3.0, 13.0)
	var from := p - way * back + Vector3(0, back * 0.42, 0)
	from.y = maxf(from.y, course.height(-from.z, from.x) + 1.0)
	return [from, p + way * back * 0.4]


func _follow(track: Array, t: float) -> void:
	var c := _chase(track, t)
	look(c[0], c[1], 5.0)


func _draw_trail(g: String, track: Array, t: float) -> void:
	var n := mini(int(t * GolfPhysics.TRACK_HZ), track.size() - 1)
	if n < 2:
		return
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in n + 1:
		var p := _p(track[i])
		var w := 0.03 + camera.global_position.distance_to(p) * 0.0016
		im.surface_add_vertex(p + Vector3(0, 0.12 + w, 0))
		im.surface_add_vertex(p + Vector3(0, 0.12 - w, 0))
	im.surface_end()
	(_trails[g] as MeshInstance3D).mesh = im


static func _flat_material(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _solid(c: Color, rough: float = 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m


func _ground() -> MeshInstance3D:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var index := PackedInt32Array()
	for i in course.rows:
		for j in course.columns:
			var p := course.cell_position(i, j)
			verts.append(GolfCourse.to_3d(p.x, course.cell_height(i, j), p.y))
			var da := course.cell_height(i + 1, j) - course.cell_height(i - 1, j)
			var dr := course.cell_height(i, j + 1) - course.cell_height(i, j - 1)
			normals.append(Vector3(-dr, 2.0 * GolfCourse.CELL, da).normalized())
	for i in course.rows - 1:
		for j in course.columns - 1:
			var k := i * course.columns + j
			index.append_array([k, k + course.columns, k + 1, k + 1, k + course.columns, k + course.columns + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://games/golf/golf_ground.gdshader")
	var paints: Array[Vector4] = []
	for f in course.paints:
		paints.append(Vector4(f["along"], f["right"], f["radius"], GolfCourse.SURFACES.find(f["surface"])))
	mat.set_shader_parameter("paint_count", paints.size())
	paints.resize(64)
	mat.set_shader_parameter("paints", paints)
	var line: Array[Vector2] = []
	for a: Array in course.hole["fairway"]:
		line.append(Vector2(a[0], a[1]))
	mat.set_shader_parameter("fairway_count", line.size())
	line.resize(8)
	mat.set_shader_parameter("fairway", line)
	mat.set_shader_parameter("fairway_half_width", course.hole["fairway_half_width"])
	mat.set_shader_parameter("green_centre", course.green_centre())
	mat.set_shader_parameter("green_radius", course.hole["green_radius"])
	mat.set_shader_parameter("tee_radius", GolfCourse.TEE_RADIUS)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	return node


func _pond(f: Dictionary) -> MeshInstance3D:
	var disc := CylinderMesh.new()
	disc.top_radius = f["radius"]
	disc.bottom_radius = f["radius"]
	disc.height = 0.05
	disc.radial_segments = 48
	var node := MeshInstance3D.new()
	node.mesh = disc
	var m := _solid(Color(0.13, 0.36, 0.52, 0.86), 0.06)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.metallic_specular = 0.8
	node.material_override = m
	node.position = spot([f["along"], f["right"]]) + Vector3(0, 0.12, 0)
	return node


func _part(parent: Node3D, mesh: PrimitiveMesh, at: Vector3, mat: Material) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.mesh = mesh
	n.position = at
	n.material_override = mat
	parent.add_child(n)
	return n


func _cylinder(top: float, bottom: float, height: float) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = height
	c.radial_segments = 40
	return c


func _sphere(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	return s


func _object(o: Dictionary) -> Node3D:
	var n := Node3D.new()
	n.position = spot([o["along"], o["right"]])
	var size: float = o["size"]
	match o["object"]:
		"tree":
			var shade := 0.85 + 0.3 * absf(sin(float(o["along"]) * 12.9))
			_part(n, _cylinder(size * 0.03, size * 0.05, size * 0.5), Vector3(0, size * 0.22, 0), _solid(Color(0.32, 0.22, 0.14)))
			var leaf := _solid(Color(0.12, 0.34, 0.12) * shade)
			_part(n, _sphere(size * 0.27), Vector3(0, size * 0.62, 0), leaf)
			_part(n, _sphere(size * 0.21), Vector3(size * 0.1, size * 0.8, size * 0.05), leaf)
			_part(n, _sphere(size * 0.19), Vector3(-size * 0.12, size * 0.74, -size * 0.06), leaf)
		"rock":
			_part(n, _sphere(size), Vector3.ZERO, _solid(Color(0.46, 0.45, 0.44)))
		"bumper":
			_part(n, _cylinder(size, size, 2.0), Vector3(0, 0.9, 0), _solid(Color(0.92, 0.22, 0.25), 0.4))
			_part(n, _cylinder(size * 1.06, size * 1.06, 0.4), Vector3(0, 1.4, 0), _solid(Color(0.97, 0.97, 0.95), 0.4))
		"wall":
			var box := BoxMesh.new()
			box.size = Vector3(size, 6.0, 0.8)
			_part(n, box, Vector3.ZERO, _solid(Color(0.66, 0.40, 0.30)))
			n.rotation.y = -deg_to_rad(float(o.get("angle_deg", 0.0)))
	return n


func _cup(radius: float) -> Node3D:
	var n := Node3D.new()
	n.position = spot([course.cup.x, course.cup.y])
	_part(n, _cylinder(radius + 0.06, radius + 0.06, 0.03), Vector3(0, 0.03, 0), _flat_material(Color(0.95, 0.95, 0.95)))
	_part(n, _cylinder(radius, radius, 0.03), Vector3(0, 0.05, 0), _flat_material(Color(0.03, 0.03, 0.03)))
	_part(n, _cylinder(0.03, 0.03, 5.0), Vector3(0, 2.5, 0), _solid(Color(0.95, 0.95, 0.95)))
	var cloth := BoxMesh.new()
	cloth.size = Vector3(1.7, 1.0, 0.05)
	_part(n, cloth, Vector3(0.85, 4.4, 0), _flat_material(Color(0.93, 0.2, 0.2)))
	return n
