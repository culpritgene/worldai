class_name GolfView
extends Node3D
## Draws the course, the balls and what the World let loose. Knows nothing about
## turns or rules: the game tells it what to show, and balls in motion are drawn
## where they are at that moment.

const BALL_SCALE := 0.0032  # balls never look smaller than this share of their distance

## Words floating in the world belong to whoever reads them: the person's on one
## render layer, the AI golfer's on another, so neither sees the other's.
const PERSON_LAYER := 2
const EYES_LAYER := 3   # the first AI golfer with eyes; the next one has the next layer

signal ball_hit(what: String, speed: float, at: Vector3)

var course: GolfCourse
var camera := Camera3D.new()
var eyes: Array[Camera3D] = []  # of the AI golfers; balls are drawn once more for each, sized for it
var flights: Dictionary = {}    # golfer -> GolfFlight, shared with GolfDirector
var clock := func() -> float: return 0.0  # match time, for whatever turns
var colours: Dictionary = {}   # golfer -> Color
var _land: Node3D
var _balls: Dictionary = {}    # golfer -> MeshInstance3D
var _resting: Dictionary = {}  # golfer -> point on or above the ground
var _trails: Dictionary = {}   # golfer -> MeshInstance3D
var _marks: Dictionary = {}    # name -> Label3D
var _heard: Dictionary = {}    # golfer -> [flight, how many of its hits were reported]
var _figures: Dictionary = {}  # GolfCreature -> GolfCreatureFigure
var _turning: Array = []       # [node, kind]
var _aim := MeshInstance3D.new()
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
	sky.sky_horizon_color = Color(0.62, 0.78, 0.92)
	sky.sky_curve = 0.25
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
	sun.directional_shadow_max_distance = 130.0
	add_child(sun)
	camera.fov = 60
	camera.far = 900.0
	for i in 4:
		camera.set_cull_mask_value(EYES_LAYER + i, false)
	add_child(camera)
	_aim.layers = 1 << (PERSON_LAYER - 1)
	_aim.material_override = _flat_material(Color(1, 1, 1, 0.85))
	add_child(_aim)


func _process(delta: float) -> void:
	camera.global_transform = camera.global_transform.interpolate_with(_want, 1.0 - exp(-_speed * delta))
	for g: String in flights:
		_follow(g)
	for g: String in _balls:
		_size_ball(_balls[g], _resting[g], camera)
		for i in eyes.size():
			_size_ball((_balls[g] as Node3D).get_child(i), _resting[g], eyes[i])
	var now: float = clock.call()
	for t: Array in _turning:
		match t[1]:
			"windmill": (t[0] as Node3D).rotation.x = -GolfCourse.blade_angle(now)
			"fan": (t[0] as Node3D).rotation.y = now * 14.0
			"wind": (t[0] as Node3D).position.y = fmod(now * 6.0 + float(t[2]), GolfCourse.FAN_TOP * 0.35)
			"portal": (t[0] as Node3D).rotation.y = now * 1.5


func _size_ball(b: Node3D, at: Vector3, seen_from: Camera3D) -> void:
	var size := maxf(0.035, seen_from.global_position.distance_to(at) * BALL_SCALE)
	b.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * size), at + Vector3(0, size, 0))


## A ball in motion: where it is between two physics ticks, its trail, what it hit.
func _follow(g: String) -> void:
	var f: GolfFlight = flights[g]
	_resting[g] = _drawn(f)
	(_balls[g] as Node3D).visible = f.held_by == null or not f.held_by.hidden
	if not _heard.has(g) or _heard[g][0] != f:
		_heard[g] = [f, 0]
	_draw_trail(g, f)
	while int(_heard[g][1]) < f.hits.size():
		var h: Array = f.hits[_heard[g][1]]
		_heard[g][1] += 1
		ball_hit.emit(h[1], h[2], _resting[g])


static func _drawn(f: GolfFlight) -> Vector3:
	var a := GolfCourse.to_3d(f.before.x, f.before.y, f.before.z)
	var b := GolfCourse.to_3d(f.pos.x, f.pos.y, f.pos.z)
	return b if a.distance_to(b) > 5.0 else a.lerp(b, Engine.get_physics_interpolation_fraction())


func look(from: Vector3, at: Vector3, speed: float = 4.0, cut: bool = false) -> void:
	if from.distance_to(at) < 0.1:
		return
	if course:
		from.y = maxf(from.y, course.height(-from.z, from.x) + 0.5)
	_want = Transform3D(Basis.IDENTITY, from).looking_at(at, Vector3.UP)
	_speed = speed
	if cut:
		camera.global_transform = _want


func spot(at: Array) -> Vector3:
	return GolfCourse.to_3d(at[0], course.height(at[0], at[1]), at[1])


func show_course(p_course: GolfCourse, hole: int, cup_radius: float) -> void:
	course = p_course
	if _land:
		_land.queue_free()
	_turning.clear()
	_land = Node3D.new()
	add_child(_land)
	_land.add_child(_ground())
	_land.add_child(_trees())
	for f in course.paints:
		if GolfCourse.swallows_ball(f["surface"]):
			_land.add_child(_pond(f))
	for o in course.objects:
		if o["object"] != "tree":
			_land.add_child(_object(o))
			if o["object"] == "portal":
				_land.add_child(_portal_end([o["exit_along"], o["exit_right"]], o["size"], Color(1.0, 0.55, 0.15)))
	for i in course.layout["holes"].size():
		_land.add_child(_cup(i, i == hole, cup_radius if i == hole else 0.2))


func place_ball(golfer: String, at: Array, shown: bool) -> void:
	if not _balls.has(golfer):
		var colour: Color = colours[golfer]
		var b := MeshInstance3D.new()
		b.mesh = _sphere(1.0)
		var m := StandardMaterial3D.new()
		m.albedo_color = colour.lerp(Color.WHITE, 0.45)
		m.emission_enabled = true
		m.emission = colour * 0.3
		b.material_override = m
		b.layers = 1 << (PERSON_LAYER - 1)
		var plain := b.duplicate() as MeshInstance3D
		plain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for i in eyes.size():
			var twin := plain.duplicate() as MeshInstance3D
			twin.layers = 1 << (EYES_LAYER + i - 1)
			b.add_child(twin)
		plain.free()
		add_child(b)
		_balls[golfer] = b
		var t := MeshInstance3D.new()
		t.material_override = _flat_material(Color(colour, 0.7))
		add_child(t)
		_trails[golfer] = t
	if not flights.has(golfer):
		_resting[golfer] = spot(at)
		(_balls[golfer] as Node3D).visible = shown


func is_flying(golfer: String) -> bool:
	return flights.has(golfer)


func has_ball(golfer: String) -> bool:
	return _resting.has(golfer)


func ball(golfer: String) -> Vector3:
	return _resting[golfer]


## A word floating over a place, the same size at any distance. "" hides it.
func mark(id: String, at: Vector3, text: String, colour: Color = Color.WHITE, up: float = 0.0, layer: int = PERSON_LAYER) -> void:
	if not _marks.has(id):
		var l := Label3D.new()
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.fixed_size = true
		l.no_depth_test = true
		l.pixel_size = 0.0009
		l.font_size = 40
		l.outline_size = 14
		l.outline_modulate = Color(0.04, 0.07, 0.06)
		l.offset.y = up
		l.layers = 1 << (layer - 1)
		add_child(l)
		_marks[id] = l
	var l: Label3D = _marks[id]
	l.visible = text != ""
	l.text = text
	l.modulate = colour
	l.position = at


func clear_trails() -> void:
	for g: String in _trails:
		if not flights.has(g):
			(_trails[g] as MeshInstance3D).mesh = null


## Drop the words about something that is gone.
func forget_marks(about: String) -> void:
	for id: String in _marks.keys():
		if id.ends_with(about):
			(_marks[id] as Node).queue_free()
			_marks.erase(id)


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


## Fly the camera behind a ball in motion.
func chase(golfer: String, speed: float = 5.0) -> void:
	if not flights.has(golfer):
		return
	var f: GolfFlight = flights[golfer]
	var p: Vector3 = _resting[golfer]
	var way := p - GolfCourse.to_3d(f.from.x, p.y, f.from.y)
	if way.length() < 4.0:
		way = GolfCourse.to_3d(f.vel.x, 0, f.vel.z)
	way = way.normalized() if way.length() > 0.1 else Vector3.FORWARD
	var back := clampf(2.5 + f.vel.length() * 0.22, 3.0, 12.0)
	look(p - way * back + Vector3(0, back * 0.42, 0), p + way * back * 0.4, speed)


func _draw_trail(g: String, f: GolfFlight) -> void:
	if f.track.size() < 2 or f.held_by:
		return
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var last := Vector3.INF
	for i in f.track.size() + 1:
		var p: Vector3 = _resting[g] if i == f.track.size() else GolfCourse.to_3d(f.track[i][0], f.track[i][1], f.track[i][2])
		if last != Vector3.INF and p.distance_to(last) > 12.0:  # through a portal: start afresh
			im.surface_end()
			im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		last = p
		var w := 0.008 + camera.global_position.distance_to(p) * 0.0013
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
	mat.set_shader_parameter("paint_count", mini(64, paints.size()))
	paints.resize(64)
	mat.set_shader_parameter("paints", paints)
	var toward: Array[float] = []
	for f in course.paints:
		toward.append(deg_to_rad(float(f.get("toward_deg", 0.0))))
	toward.resize(64)
	mat.set_shader_parameter("paint_toward", toward)
	var lines: Array[Vector2] = []
	var greens: Array[Vector4] = []
	var tees: Array[Vector2] = []
	var areas: Array[Vector3] = []
	for h: Dictionary in course.layout["holes"]:
		for a: Array in h["fairway"]:
			lines.append(Vector2(a[0], a[1]))
		greens.append(Vector4(h["green"][0], h["green"][1], h["green_radius"], h["fairway_half_width"]))
		tees.append(Vector2(h["tee"][0], h["tee"][1]))
		var middle := (tees[-1] + Vector2(greens[-1].x, greens[-1].y)) * 0.5
		areas.append(Vector3(middle.x, middle.y, middle.distance_to(tees[-1]) + 45.0))
	mat.set_shader_parameter("hole_count", tees.size())
	lines.resize(36)
	greens.resize(9)
	tees.resize(9)
	areas.resize(9)
	mat.set_shader_parameter("fairways", lines)
	mat.set_shader_parameter("greens", greens)
	mat.set_shader_parameter("tees", tees)
	mat.set_shader_parameter("areas", areas)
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
	if f["surface"] == "lava":
		var hot := _solid(Color(0.85, 0.22, 0.04), 0.6)
		var seams := FastNoiseLite.new()
		seams.frequency = 0.02
		seams.fractal_type = FastNoiseLite.FRACTAL_RIDGED
		var pattern := NoiseTexture2D.new()
		pattern.noise = seams
		pattern.seamless = true
		hot.albedo_texture = pattern
		hot.emission_enabled = true
		hot.emission = Color(1.0, 0.35, 0.05)
		hot.emission_texture = pattern
		hot.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
		hot.emission_energy_multiplier = 1.6
		hot.uv1_scale = Vector3(2, 2, 2)
		node.material_override = hot
		node.position = spot([f["along"], f["right"]]) + Vector3(0, 0.12, 0)
		return node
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
		"log":
			var trunk := _part(n, _cylinder(0.45, 0.45, size), Vector3(0, 0.45, 0), _solid(Color(0.42, 0.29, 0.19)))
			trunk.rotation.z = PI / 2.0
			var cut := _part(n, _cylinder(0.38, 0.38, size + 0.02), Vector3(0, 0.45, 0), _solid(Color(0.78, 0.62, 0.42)))
			cut.rotation.z = PI / 2.0
			n.rotation.y = -deg_to_rad(float(o.get("angle_deg", 0.0)))
		"ramp":
			var wedge := PrismMesh.new()
			wedge.left_to_right = 1.0
			wedge.size = Vector3(size, size * GolfCourse.RAMP_RISE, size * 0.8)
			_part(n, wedge, Vector3(0, size * GolfCourse.RAMP_RISE * 0.5, 0), _solid(Color(0.86, 0.63, 0.22), 0.5))
			_face(n, o)
		"fan":
			_part(n, _cylinder(0.9, 1.0, 0.5), Vector3(0, 0.25, 0), _solid(Color(0.30, 0.34, 0.40), 0.5))
			var blades := Node3D.new()
			blades.position.y = 0.55
			n.add_child(blades)
			for k in 3:
				var box := BoxMesh.new()
				box.size = Vector3(1.6, 0.05, 0.26)
				var blade := _part(blades, box, Vector3.ZERO, _solid(Color(0.85, 0.88, 0.92), 0.4))
				blade.rotation.y = k * PI / 3.0
			_turning.append([blades, "fan"])
			var air := _flat_material(Color(0.85, 0.95, 1.0, 0.13))
			for k in 4:  # rings of air that rise and lean the way it blows
				var ring := TorusMesh.new()
				ring.inner_radius = size * 0.93
				ring.outer_radius = size
				ring.rings = 32
				ring.ring_segments = 5
				var hoop := _part(n, ring, Vector3.ZERO, air)
				_turning.append([hoop, "wind", k * GolfCourse.FAN_TOP * 0.35 / 4.0])
			var arrow := PrismMesh.new()
			arrow.size = Vector3(1.4, 1.6, 0.12)
			var sign := _part(n, arrow, Vector3(1.9, 1.2, 0), _flat_material(Color(0.95, 0.98, 1.0, 0.85)))
			sign.rotation = Vector3(0, 0, -PI / 2.0)
			_face(n, o)
		"windmill":
			_part(n, _cylinder(size * 0.055, size * 0.09, size * 0.8), Vector3(0, size * 0.4, 0), _solid(Color(0.93, 0.90, 0.84)))
			var cone := _cylinder(0.0, size * 0.08, size * 0.14)
			_part(n, cone, Vector3(0, size * 0.86, 0), _solid(Color(0.66, 0.24, 0.20)))
			var hub := Node3D.new()
			hub.position = Vector3(-size * 0.16, size * GolfCourse.HUB, 0)
			n.add_child(hub)
			var axle := _part(n, _cylinder(size * 0.02, size * 0.02, size * 0.16), Vector3(-size * 0.08, size * GolfCourse.HUB, 0), _solid(Color(0.4, 0.3, 0.22)))
			axle.rotation.z = PI / 2.0
			for k in 4:
				var arm := Node3D.new()
				arm.rotation.x = k * PI / 2.0
				hub.add_child(arm)
				var sail := BoxMesh.new()
				sail.size = Vector3(0.12, size * 0.60, size * 0.17)
				_part(arm, sail, Vector3(0, size * 0.39, 0), _solid(Color(0.97, 0.97, 0.94) if k % 2 == 0 else Color(0.86, 0.28, 0.24)))
			_turning.append([hub, "windmill"])
			_face(n, o)
		"portal":
			n.free()
			return _portal_end([o["along"], o["right"]], size, Color(0.25, 0.6, 1.0))
	return n


## Local +X points the way it works.
func _face(n: Node3D, o: Dictionary) -> void:
	n.rotation.y = PI / 2.0 - deg_to_rad(float(o.get("toward_deg", 0.0)))


func _portal_end(at: Array, size: float, colour: Color) -> Node3D:
	var n := Node3D.new()
	n.position = spot(at)
	var glow := _solid(colour, 0.4)
	glow.emission_enabled = true
	glow.emission = colour
	glow.emission_energy_multiplier = 1.6
	var ring := TorusMesh.new()
	ring.inner_radius = size * 0.86
	ring.outer_radius = size * 1.02
	_part(n, ring, Vector3(0, 0.12, 0), glow)
	var veil := _part(n, _cylinder(size * 0.9, size * 0.9, 0.03), Vector3(0, 0.1, 0), _flat_material(Color(colour, 0.45)))
	veil.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var spin := Node3D.new()
	n.add_child(spin)
	for k in 3:
		var bead := _part(spin, _sphere(size * 0.09), Vector3.ZERO, glow)
		bead.position = Vector3(cos(k * TAU / 3.0), 0.5 + 0.35 * k, sin(k * TAU / 3.0)) * size * 0.85
	_turning.append([spin, "portal"])
	return n


## The figures of what the World let loose, one for each creature with a body.
func show_creatures(creatures: Array[GolfCreature]) -> void:
	for c: GolfCreature in _figures.keys():
		if not c in creatures:
			forget_marks(c.name)
			(_figures[c] as Node).queue_free()
			_figures.erase(c)
	for c in creatures:
		if not _figures.has(c) and not c.bodiless():
			_figures[c] = GolfCreatureFigure.make(c)
			add_child(_figures[c])


func creature_figure(name_: String) -> GolfCreatureFigure:
	for c: GolfCreature in _figures:
		if c.name == name_:
			return _figures[c]
	return null


## All trees in one draw call per part.
func _trees() -> Node3D:
	var trees := course.objects.filter(func(o: Dictionary) -> bool: return o["object"] == "tree")
	var out := Node3D.new()
	var bark := Color(0.46, 0.33, 0.23)
	var leaf := Color(0.30, 0.56, 0.24)
	for part: Array in [  # mesh for a tree 1 m tall, where, colour
		[_cylinder(0.03, 0.05, 0.55), Vector3(0, 0.22, 0), bark], [_sphere(0.27), Vector3(0, 0.60, 0), leaf],
		[_sphere(0.21), Vector3(0.10, 0.80, 0.05), leaf], [_sphere(0.19), Vector3(-0.13, 0.74, -0.06), leaf], [_sphere(0.17), Vector3(0.02, 0.62, 0.20), leaf],
	]:
		var mesh: PrimitiveMesh = part[0]
		if mesh is SphereMesh:
			(mesh as SphereMesh).radial_segments = 12
			(mesh as SphereMesh).rings = 7
		else:
			(mesh as CylinderMesh).radial_segments = 8
		var mat := _solid(Color.WHITE)
		mat.vertex_color_use_as_albedo = true
		mesh.material = mat
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
		mm.instance_count = trees.size()
		for i in trees.size():
			var o: Dictionary = trees[i]
			var turn := float(o["along"]) * 7.7
			var size: float = o["size"]
			var place := Transform3D(Basis(Vector3.UP, turn).scaled(Vector3.ONE * size), spot([o["along"], o["right"]]))
			mm.set_instance_transform(i, place * Transform3D(Basis.IDENTITY, part[1]))
			mm.set_instance_color(i, (part[2] as Color).srgb_to_linear() * (0.8 + 0.4 * absf(sin(float(o["along"]) * 12.9))))
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		out.add_child(node)
	return out


func _cup(index: int, current: bool, radius: float) -> Node3D:
	var h: Dictionary = course.layout["holes"][index]
	var n := Node3D.new()
	n.position = spot(h["cup"])
	_part(n, _cylinder(radius + 0.03, radius + 0.03, 0.02), Vector3(0, 0.02, 0), _flat_material(Color(0.95, 0.95, 0.95)))
	_part(n, _cylinder(radius, radius, 0.02), Vector3(0, 0.03, 0), _flat_material(Color(0.03, 0.03, 0.03)))
	var tall := 4.2 if current else 2.4
	_part(n, _cylinder(0.02, 0.02, tall), Vector3(0, tall * 0.5, 0), _solid(Color(0.95, 0.95, 0.95)))
	var cloth := BoxMesh.new()
	cloth.size = Vector3(1.1, 0.7, 0.03) if current else Vector3(0.6, 0.4, 0.03)
	_part(n, cloth, Vector3(cloth.size.x * 0.5, tall - cloth.size.y * 0.5, 0), _flat_material(Color(0.93, 0.2, 0.2) if current else Color(0.95, 0.95, 0.92)))
	# A sign at the tee.
	var sign := Label3D.new()
	sign.text = str(index + 1)
	sign.pixel_size = 0.006
	sign.font_size = 96
	sign.outline_size = 20
	sign.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	var tee := Vector2(h["tee"][0], h["tee"][1])
	var side := (Vector2(h["green"][0], h["green"][1]) - tee).normalized().orthogonal() * 3.0
	sign.position = course.on_ground(tee + side) + Vector3(0, 0.75, 0) - n.position
	n.add_child(sign)
	var post := BoxMesh.new()
	post.size = Vector3(0.12, 0.45, 0.12)
	_part(n, post, sign.position - Vector3(0, 0.52, 0), _solid(Color(0.45, 0.32, 0.2)))
	return n
