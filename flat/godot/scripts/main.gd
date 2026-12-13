extends Node3D
## Entry point: reads layout.json, builds the flat, spawns Denis and the cats.

const Interactable := preload("res://scripts/interactable.gd")
const Player := preload("res://scripts/player.gd")
const Cat := preload("res://scripts/cat.gd")
const Mirror := preload("res://scripts/mirror.gd")
const Hud := preload("res://scripts/hud.gd")

const FURNITURE_LAYER := 4

## Asset types that have no collision (decor on walls/ceiling, flat on the floor).
const NO_COLLISION := ["molding_frame", "chandelier", "pendant", "rug", "panel", "cat_bowl", "water_bowl", "ledge_items", "roomba", "cat_pillow", "laptop"]

var layout: Dictionary
var player: Node3D
var hud: CanvasLayer
var cats: Array = []
var cat_spots: Array[Node3D] = []
var chairs: Array[Node3D] = []
var objects_by_type := {}
var floor_rects: Array = []
var desk_lamp: OmniLight3D


func _ready() -> void:
	_setup_input()
	layout = JSON.parse_string(FileAccess.get_file_as_string("res://layout.json"))
	_setup_environment()
	var builder := preload("res://scripts/world_builder.gd").new()
	builder.name = "Building"
	add_child(builder)
	builder.build(layout)
	for f in layout.floors:
		if f.get("ceiling", true) and f.mat != "terrazzo":
			floor_rects.append(f.rect)
	for o in layout.objects:
		_spawn_object(o)
	hud = Hud.new()
	add_child(hud)
	player = Player.new()
	player.name = "Denis"
	add_child(player)
	var sp: Dictionary = layout.spawn
	player.setup(self, hud, Vector3(sp.pos[0], 0, sp.pos[1]), deg_to_rad(sp.rot))
	for c in layout.cats:
		var cat := Cat.new()
		add_child(cat)
		cat.setup(self, c)
		cats.append(cat)
	if OS.get_cmdline_user_args().has("--tour"):
		var tour := preload("res://scripts/tour.gd").new()
		add_child(tour)


func _setup_input() -> void:
	var keys := {
		"move_forward": [KEY_W, KEY_UP], "move_back": [KEY_S, KEY_DOWN],
		"move_left": [KEY_A, KEY_LEFT], "move_right": [KEY_D, KEY_RIGHT],
		"run": [KEY_SHIFT], "action_1": [KEY_E], "action_2": [KEY_R], "action_3": [KEY_F],
		"toggle_view": [KEY_V], "toggle_help": [KEY_H],
		"pose_1": [KEY_1], "pose_2": [KEY_2], "pose_3": [KEY_3], "pose_4": [KEY_4], "pose_5": [KEY_5],
	}
	for action in keys:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for k in keys[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)


func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.025, 0.05)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.95, 0.88, 0.8)
	env.ambient_light_energy = 0.22
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 0.9
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.glow_hdr_threshold = 1.2
	env.ssao_enabled = true
	env.ssao_radius = 0.6
	env.ssao_intensity = 1.5
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var moon := DirectionalLight3D.new()
	moon.light_color = Color(0.55, 0.62, 0.9)
	moon.light_energy = 0.12
	moon.rotation_degrees = Vector3(-35, 160, 0)
	add_child(moon)


func _load_asset(type: String) -> Node3D:
	var path := "res://assets/%s.glb" % type
	if not ResourceLoader.exists(path):
		push_warning("missing asset " + path)
		return Node3D.new()
	return load(path).instantiate()


func _spawn_object(o: Dictionary) -> void:
	var type: String = o.type
	var root := Node3D.new()
	root.name = type
	root.position = Vector3(o.pos[0], o.get("y", 0.0), o.pos[1])
	root.rotation.y = deg_to_rad(o.get("rot", 0.0))
	var sc = o.get("scale", 1.0)  # a number, or [x, y, z] in the object's own axes
	root.scale = Vector3(sc[0], sc[1], sc[2]) if sc is Array else Vector3.ONE * float(sc)
	add_child(root)
	if type == "box":
		# plain coloured block: wall protrusions, ceiling beams, simple stand-in furniture
		var bmi := MeshInstance3D.new()
		var bmesh := BoxMesh.new()
		bmesh.size = Vector3(o.size[0], o.size[1], o.size[2])
		bmi.mesh = bmesh
		var bmat := StandardMaterial3D.new()
		bmat.albedo_color = Color(o.get("color", "#edebe3"))
		bmat.roughness = 0.85
		bmi.material_override = bmat
		if o.has("alpha"):
			bmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			bmat.albedo_color.a = float(o.alpha)
			bmat.roughness = 0.1
		if o.get("shader", "") == "marble":
			var sm := ShaderMaterial.new()
			sm.shader = preload("res://shaders/marble.gdshader")
			bmi.material_override = sm
		bmi.position.y = o.size[1] / 2.0
		root.add_child(bmi)
		if o.get("hide_from_above", false):
			bmi.add_to_group("ceiling")
		if o.get("cat_spot", false):
			var spot := Node3D.new()
			spot.name = "CatSpot_" + str(o.get("note", "box")).replace(" ", "")
			spot.position.y = o.size[1] + 0.01
			root.add_child(spot)
			cat_spots.append(spot)
		if o.get("collide", true):
			var bbody := StaticBody3D.new()
			bbody.collision_layer = 1 if o.get("wall", false) else FURNITURE_LAYER
			var bcs := CollisionShape3D.new()
			var bshape := BoxShape3D.new()
			bshape.size = bmesh.size
			bcs.shape = bshape
			bcs.position.y = o.size[1] / 2.0
			bbody.add_child(bcs)
			root.add_child(bbody)
		return
	if type == "light":
		var lamp := _light(root, Vector3.ZERO, Color(o.get("color", "#ffe2b0")), o.get("energy", 0.6), o.get("range", 4.0), false)
		lamp.name = "Light"
		return
	if type == "panel":
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(o.size[0], o.size[1], 0.01)
		mi.mesh = bm
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(o.color)
		m.roughness = 0.9
		mi.material_override = m
		mi.position.y = o.size[1] / 2.0
		root.add_child(mi)
		return
	var asset := _load_asset(type)
	root.add_child(asset)
	objects_by_type.get_or_add(type, []).append(root)
	if not type in NO_COLLISION:
		_add_collision(root, asset, type)
	for spot in asset.find_children("CatSpot*", "", true, false):
		cat_spots.append(spot)
	match type:
		"cat_pillow":
			_recolour(asset, {"PillowFur": o.get("fur", "#0b0b0d"), "PillowMuzzle": o.get("muzzle", o.get("fur", "#0b0b0d")),
				"PillowStripe": o.get("stripe", o.get("fur", "#0b0b0d"))})
		"sofa":
			_apply_sofa_material(root, 0)
		"sofa_short":
			_apply_sofa_material(root, 1)
		"chandelier":
			_light(root, Vector3(0, -0.75, 0), Color(1.0, 0.86, 0.66), 0.6, 6.5, true)
			_no_shadows(asset)
		"pendant":
			_light(root, Vector3(0, -0.85, 0), Color(1.0, 0.85, 0.65), 0.7, 4.5, true)
			_no_shadows(asset)
		"desk":
			var lamp: Node3D = asset.find_child("LampLight", true, false)
			desk_lamp = _light(root, root.to_local(lamp.global_position), Color(1.0, 0.6, 0.3), 0.5, 2.2, false)
			_replace_screen(asset.find_child("MonitorScreen", true, false), "forest")
			_replace_screen(asset.find_child("Laptop2Screen", true, false), "forest")
		"kitchen":
			_light(root, Vector3(0, 1.4, 0.1), Color(1.0, 0.95, 0.85), 0.35, 2.2, false)
		"dresser_mirror":
			var surf: Node3D = asset.find_child("MirrorSurface", true, false)
			var mirror := Mirror.new()
			add_child(mirror)
			mirror.global_transform = surf.global_transform.orthonormalized()
			mirror.size = Vector2(0.95, 0.62)
			surf.visible = false
		"chair", "office_chair", "armchair":
			chairs.append(root)
		"vanity":
			var glass: Node3D = asset.find_child("Mirror", true, false)
			var vm := Mirror.new()
			vm.size = Vector2(0.9, 0.8)
			add_child(vm)
			vm.global_transform = glass.global_transform.orthonormalized()
			glass.visible = false
	var kind := Interactable.kind_for(type)
	if kind == "door" and o.get("opens", false):
		kind = "door_open"
	if kind != "":
		var it := Interactable.new()
		root.add_child(it)
		it.setup(self, kind, asset, o)


func _no_shadows(node: Node) -> void:
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _light(parent: Node3D, pos: Vector3, color: Color, energy: float, range_m: float, shadow: bool) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = color
	l.light_energy = energy
	l.omni_range = range_m
	l.shadow_enabled = shadow
	parent.add_child(l)
	return l


func _add_collision(root: Node3D, asset: Node3D, type: String) -> void:
	var aabb := _local_aabb(asset, root)
	if aabb.size == Vector3.ZERO:
		return
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = FURNITURE_LAYER  # the camera spring arm ignores furniture, only walls stop it
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = aabb.size
	cs.shape = box
	cs.position = aabb.get_center()
	body.add_child(cs)
	root.add_child(body)


## Bounding box of every mesh under `node`, in `space`'s local coordinates.
func _local_aabb(node: Node, space: Node3D) -> AABB:
	var result := AABB()
	var first := true
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var xf: Transform3D = space.global_transform.affine_inverse() * mi.global_transform
		var box: AABB = xf * mi.get_aabb()
		if first:
			result = box
			first = false
		else:
			result = result.merge(box)
	return result


## Give surfaces new flat colours by the name of their Blender material.
func _recolour(node: Node3D, colours: Dictionary) -> void:
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var src: Material = mi.mesh.surface_get_material(i)
			if src and colours.has(src.resource_name):
				var m: StandardMaterial3D = src.duplicate()
				m.albedo_color = Color(colours[src.resource_name])
				mi.set_surface_override_material(i, m)


func _apply_sofa_material(root: Node3D, style: int) -> void:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/sofa.gdshader")
	m.set_shader_parameter("style", style)
	m.set_shader_parameter("sofa_origin", root.global_position)
	m.set_shader_parameter("sofa_axis", root.global_transform.basis.x.normalized())
	m.set_shader_parameter("sofa_front", root.global_transform.basis.z.normalized())
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var sm: Material = mi.mesh.surface_get_material(i)
			if sm and sm.resource_name == "SofaFabric":
				mi.set_surface_override_material(i, m)


## Swap a flat screen box (no UVs) for a quad with a shader on it.
func _replace_screen(node: Node3D, kind: String) -> MeshInstance3D:
	if node == null:
		return null
	var mi: MeshInstance3D = node as MeshInstance3D
	var aabb := mi.get_aabb()
	var q := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(aabb.size.x, aabb.size.y)
	q.mesh = qm
	var m := ShaderMaterial.new()
	if kind == "forest":
		m.shader = preload("res://shaders/forest.gdshader")
	else:
		m.shader = preload("res://shaders/screen.gdshader")
	q.material_override = m
	node.get_parent().add_child(q)
	q.transform = mi.transform
	q.position += mi.transform.basis.z.normalized() * (aabb.size.z * 0.5 + 0.002)
	mi.visible = false
	return q


# ---------------------------------------------------------------- queries used by cats/player

func random_floor_point() -> Vector3:
	for _i in 30:
		var r: Array = floor_rects[randi() % floor_rects.size()]
		var p := Vector3(randf_range(r[0] + 0.3, r[2] - 0.3), 0.0, randf_range(r[1] + 0.3, r[3] - 0.3))
		if is_floor_free(p):
			return p
	return Vector3(1.4, 0, 2.0)


func is_floor_free(p: Vector3, radius := 0.18) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	var s := SphereShape3D.new()
	s.radius = radius
	q.shape = s
	q.transform = Transform3D(Basis(), p + Vector3(0, 0.25, 0))
	return get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()


## Cats napping near `pos` get up and leave (Denis is sitting/lying there).
func disturb_cats(pos: Vector3, radius := 0.7) -> void:
	for c in cats:
		var d := Vector2(c.global_position.x - pos.x, c.global_position.z - pos.z).length()
		if c.on_spot and c.state == "rest" and d < radius:
			c._leave_spot()


func line_clear(a: Vector3, b: Vector3, height := 0.15) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a + Vector3(0, height, 0), b + Vector3(0, height, 0))
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()
