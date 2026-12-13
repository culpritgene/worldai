extends Node3D
## Builds floors, walls (with door/window openings), ceiling and the balcony view from layout.json.

var wall_mat: StandardMaterial3D
var railing_mat: StandardMaterial3D
var skirting_mat: StandardMaterial3D


func build(layout: Dictionary) -> void:
	wall_mat = StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.93, 0.92, 0.89)
	wall_mat.roughness = 0.9
	railing_mat = StandardMaterial3D.new()
	railing_mat.albedo_color = Color(0.95, 0.95, 0.95)
	skirting_mat = StandardMaterial3D.new()
	skirting_mat.albedo_color = Color(0.05, 0.05, 0.05)
	var h: float = layout.get("ceiling", 2.8)
	var t: float = layout.get("wall_thickness", 0.12)
	for f in layout.floors:
		_floor(f)
		if f.get("ceiling", true) and f.mat != "terrazzo":
			_ceiling(f.rect, f.get("ceiling_h", h))
	for w in layout.walls:
		_wall(w, h, t)
	_city_view()


func _floor(f: Dictionary) -> void:
	var r: Array = f.rect
	var size := Vector2(r[2] - r[0], r[3] - r[1])
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = size
	mi.mesh = pm
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/floor.gdshader")
	mat.set_shader_parameter("kind", {"oak": 0, "terrazzo": 1, "tile": 2, "bath": 3}.get(f.mat, 0))
	mi.material_override = mat
	mi.position = Vector3(r[0] + size.x / 2, f.get("y", 0.0), r[1] + size.y / 2)
	add_child(mi)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(size.x, 0.2, size.y)
	cs.shape = box
	cs.position = mi.position - Vector3(0, 0.1, 0)
	body.add_child(cs)
	add_child(body)


func _ceiling(r: Array, h: float) -> void:
	var size := Vector2(r[2] - r[0], r[3] - r[1])
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = size
	pm.flip_faces = true
	mi.mesh = pm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.95, 0.95, 0.94)
	mi.material_override = m
	mi.position = Vector3(r[0] + size.x / 2, h, r[1] + size.y / 2)
	mi.add_to_group("ceiling")
	add_child(mi)


func _wall(w: Dictionary, ceiling_h: float, default_t: float) -> void:
	var a := Vector2(w.a[0], w.a[1])
	var b := Vector2(w.b[0], w.b[1])
	var h: float = w.get("height", ceiling_h)
	var t: float = w.get("thickness", default_t)
	var length := a.distance_to(b)
	var dir := (b - a).normalized()
	var mat: Material = railing_mat if w.get("mat", "") == "railing" else wall_mat
	# split the wall into solid pieces around the openings
	var openings: Array = w.get("openings", [])
	openings.sort_custom(func(p, q): return p.from < q.from)
	var cursor := 0.0
	for o in openings:
		if o.from > cursor:
			_wall_piece(a, dir, cursor, o.from, 0.0, h, t, mat)
		var bottom: float = o.get("bottom", 0.0)
		var top: float = o.get("top", 2.1)
		if bottom > 0.0:
			_wall_piece(a, dir, o.from, o.to, 0.0, bottom, t, mat)
		if top < h:
			# the header over an open walkthrough is hidden in the top-down plan, so it does not read as a wall
			_wall_piece(a, dir, o.from, o.to, top, h, t, mat, true, o.get("walkthrough", false))
		cursor = o.to
	if cursor < length:
		_wall_piece(a, dir, cursor, length, 0.0, h, t, mat)
	# black skirting boards along full-height walls, both sides
	if h >= ceiling_h - 0.01:
		cursor = 0.0
		for o in openings:
			if o.from > cursor:
				_wall_piece(a, dir, cursor, o.from, 0.0, 0.08, t + 0.03, skirting_mat, false)
			cursor = o.to
		if cursor < length:
			_wall_piece(a, dir, cursor, length, 0.0, 0.08, t + 0.03, skirting_mat, false)


func _wall_piece(a: Vector2, dir: Vector2, s0: float, s1: float, y0: float, y1: float, t: float,
		mat: Material, collide := true, hide_from_above := false) -> void:
	var mid := a + dir * (s0 + s1) / 2.0
	var size := Vector3(s1 - s0 + (t if collide else 0.0), y1 - y0, t)
	var basis := Basis(Vector3.UP, -atan2(dir.y, dir.x))
	var xf := Transform3D(basis, Vector3(mid.x, (y0 + y1) / 2.0, mid.y))
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.transform = xf
	if hide_from_above:
		mi.add_to_group("ceiling")
	add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		body.transform = xf
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = size
		cs.shape = box
		body.add_child(cs)
		add_child(body)


func _city_view() -> void:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(90, 30)
	mi.mesh = q
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/city.gdshader")
	mi.material_override = m
	mi.position = Vector3(1.8, 4.0, -30.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
