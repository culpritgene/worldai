extends Node3D
## Something Denis can interact with. Child of an object root, so its transform is the object's.
## `kind` picks the behaviour; every action is either a pose (Denis moves to an anchor and holds an
## animation until he moves away) or a toggle (doors, lids, taps, lamps).

var world: Node
var kind := ""
var asset: Node3D
var data := {}
var title := ""
var state := {}


static func kind_for(type: String) -> String:
	match type:
		"sofa", "sofa_short": return "sofa"
		"armchair", "chair", "office_chair": return "seat"
		"dining_table": return "table"
		"laptop": return "laptop"
		"fridge": return "fridge"
		"kitchen": return "tap"
		"dresser_mirror": return "mirror"
		"balcony_door": return "balcony"
		"interior_door", "interior_door_tape": return "door"
		"treadmill": return "treadmill"
		"bed": return "bed"
	return ""


func setup(w: Node, k: String, a: Node3D, d: Dictionary) -> void:
	world = w
	kind = k
	asset = a
	data = d
	add_to_group("interactable")
	var titles := {"sofa": "sofa", "table": "table", "laptop": "laptop", "fridge": "fridge", "tap": "kitchen tap",
		"mirror": "mirror", "balcony": "balcony door", "treadmill": "treadmill"}
	title = d.get("title", titles.get(k, d.get("type", k).replace("_", " ")))
	match kind:
		"laptop":
			state.open = false
			_make_laptop_screen()
		"fridge":
			state.open = false
			var l := OmniLight3D.new()
			l.light_color = Color(0.85, 0.92, 1.0)
			l.light_energy = 0.0
			l.omni_range = 1.4
			add_child(l)
			l.global_position = asset.find_child("FridgeLight", true, false).global_position
			state.light = l
		"tap":
			state.on = false
			var origin: Node3D = asset.find_child("WaterOrigin", true, false)
			var water := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.007
			cyl.bottom_radius = 0.01
			cyl.height = 0.28
			water.mesh = cyl
			var m := ShaderMaterial.new()
			m.shader = preload("res://shaders/water.gdshader")
			water.material_override = m
			add_child(water)
			water.global_position = origin.global_position - Vector3(0, 0.14, 0)
			water.visible = false
			state.water = water
		"seat":
			state.pose = "SitRelaxed" if d.get("type") == "armchair" else "Sit"
		"door_open":
			state.open = false


## Where Denis must be standing for this to be offered, and how close.
func focus() -> Dictionary:
	match kind:
		"cat":
			return {"pos": asset.global_position, "radius": 1.1, "bias": -0.35}
		"sofa":
			return {"pos": to_global(Vector3(0, 0, 0.35)), "radius": 1.5}
		"seat":
			return {"pos": to_global(Vector3(0, 0, 0.25)), "radius": 0.85}
		"table":
			return {"pos": global_position, "radius": 1.25}
		"laptop":
			return {"pos": to_global(Vector3(0, -0.74, 0.5)), "radius": 1.0, "bias": -0.1}
		"fridge":
			return {"pos": to_global(Vector3(0, 0, 0.8)), "radius": 1.1}
		"tap":
			return {"pos": to_global(Vector3(-0.85, 0, 0.6)), "radius": 1.0}
		"mirror":
			return {"pos": to_global(Vector3(0, 0, 0.8)), "radius": 1.0}
		"balcony":
			return {"pos": to_global(Vector3(0, 0, 0.6)), "radius": 1.2}
		"door":
			return {"pos": to_global(Vector3(0, 0, 0.45)), "radius": 0.9}
		"door_open":
			return {"pos": global_position, "radius": 1.1}
		"bed":
			return {"pos": global_position, "radius": 1.7}
		"treadmill":
			return {"pos": global_position, "radius": 1.1}
	return {"pos": global_position, "radius": 1.0}


func actions(player: Node3D) -> Array:
	match kind:
		"cat":
			return [{"label": "Pet the " + asset.cat_name.to_lower(), "id": "pet"}]
		"sofa":
			return [{"label": "Sit", "id": "sit"}, {"label": "Lie down", "id": "lie"}, {"label": "Slouch", "id": "slouch"}]
		"seat":
			return [{"label": "Sit", "id": "sit"}]
		"table":
			return [{"label": "Sit at the table", "id": "sit"}, {"label": "Lean on the table", "id": "lean"}]
		"laptop":
			return [{"label": "Use laptop", "id": "use"},
				{"label": "Close laptop" if state.open else "Open laptop", "id": "toggle"},
				{"label": "Lamp off" if world.desk_lamp.visible else "Lamp on", "id": "lamp"}]
		"fridge":
			return [{"label": "Close fridge" if state.open else "Open fridge", "id": "toggle"},
				{"label": "Look inside", "id": "look"}]
		"tap":
			return [{"label": "Turn tap off" if state.on else "Turn tap on", "id": "toggle"},
				{"label": "Wash hands", "id": "wash"}]
		"mirror":
			return [{"label": "Look in the mirror", "id": "look"}, {"label": "Wave at yourself", "id": "wave"}]
		"balcony":
			# the balcony door stays shut: 8th floor, and the cats must not get out there
			return [{"label": "Look outside", "id": "look"}]
		"door":
			return [{"label": "Knock", "id": "knock"}]
		"door_open":
			return [{"label": "Close the door" if state.open else "Open the door", "id": "toggle"}]
		"bed":
			return [{"label": "Lie down", "id": "lie"}, {"label": "Sit on the edge", "id": "sit"},
				{"label": "Curl up on your side", "id": "side"}]
		"treadmill":
			return [{"label": "Walk on the treadmill", "id": "walk"}]
	return []


func perform(id: String, player: Node3D) -> void:
	var face := global_rotation.y + PI  # yaw that faces the object's front
	match kind + ":" + id:
		"cat:pet":
			var cat: Node3D = asset
			var cp := cat.global_position
			var d := player.global_position - Vector3(cp.x, 0, cp.z)
			d.y = 0
			d = d.normalized() if d.length() > 0.01 else Vector3.FORWARD
			var high := cp.y > 0.3
			var dist := 0.62 if high else 0.5
			var pos := Vector3(cp.x, 0, cp.z) + d * dist
			if high and not world.is_floor_free(pos, 0.12):
				pos = player.global_position
			cat.start_petting(player)
			player.enter_pose("Reach" if high else "Pet", pos, atan2(-d.x, -d.z), func(): cat.stop_petting())
		"sofa:sit", "sofa:slouch":
			var sx := 0.33 if data.get("type") == "sofa_short" else 0.5
			var seats := [Vector3(-sx, 0, -0.05), Vector3(sx, 0, -0.05)]
			var best: Vector3 = seats[0]
			if to_global(seats[1]).distance_to(player.global_position) < to_global(seats[0]).distance_to(player.global_position):
				best = seats[1]
			player.enter_pose("Sit" if id == "sit" else "SitRelaxed", to_global(best), global_rotation.y)
		"sofa:lie":
			player.enter_pose("Lie", to_global(Vector3(-0.1, 0, 0.02)), global_rotation.y + PI / 2)
		"seat:sit":
			player.enter_pose(state.pose, to_global(Vector3(0, 0, -0.04)), global_rotation.y)
		"table:sit":
			var best: Node3D = null
			for c in world.objects_by_type.get("chair", []):
				if best == null or c.global_position.distance_to(player.global_position) < best.global_position.distance_to(player.global_position):
					best = c
			if best:
				player.enter_pose("Sit", best.to_global(Vector3(0, 0, -0.04)), best.global_rotation.y)
		"table:lean":
			var lp := to_local(player.global_position)
			var side := 1.0 if lp.z >= 0 else -1.0
			var anchor := Vector3(clamp(lp.x, -0.6, 0.6), 0, side * 0.72)
			player.enter_pose("Lean", to_global(anchor), global_rotation.y + (PI if side > 0 else 0.0))
		"laptop:use":
			_set_laptop(true)
			var pos := to_global(Vector3(0, 0, 0.55))
			pos.y = 0
			player.enter_pose("SitType", pos, face)
		"laptop:toggle":
			_set_laptop(not state.open)
			player.play_once("Open")
		"laptop:lamp":
			world.desk_lamp.visible = not world.desk_lamp.visible
		"fridge:toggle":
			_set_fridge(not state.open)
			player.play_once("Open")
		"fridge:look":
			_set_fridge(true)
			player.enter_pose("Reach", to_global(Vector3(0.2, 0, 0.78)), face)
		"tap:toggle":
			_set_tap(not state.on)
			player.play_once("Reach")
		"tap:wash":
			_set_tap(true)
			player.enter_pose("Wash", to_global(Vector3(-0.85, 0, 0.62)), face, func(): _set_tap(false))
		"mirror:look":
			player.enter_pose("Mirror", to_global(Vector3(0, 0, 0.78)), face)
		"mirror:wave":
			player.enter_pose("Wave", to_global(Vector3(0, 0, 0.85)), face)
		"balcony:look":
			player.enter_pose("Lean", to_global(Vector3(float(data.get("look_x", -0.38)), 0, float(data.get("look_z", 0.5)))), face)  # beside the small scratching stool
		"door_open:toggle":
			state.open = not state.open
			_tween_rot(asset.find_child("Leaf", true, false), "y", float(data.get("open_angle", 100.0)) if state.open else 0.0, 0.7)
			var body: StaticBody3D = get_parent().get_node_or_null("Collision")
			if body:
				for cs in body.get_children():
					cs.set_deferred("disabled", state.open)
			player.play_once("Open")
		"bed:lie":
			player.enter_pose("Lie", to_global(Vector3(0.4, 0, -0.05)), global_rotation.y)
		"bed:side":
			player.enter_pose("LieSide", to_global(Vector3(0.4, 0.08, -0.05)), global_rotation.y)
		"bed:sit":
			var side := 1.0 if to_local(player.global_position).x >= 0 else -1.0
			player.enter_pose("Sit", to_global(Vector3(side * 0.72, 0, 0.35)), global_rotation.y + side * PI / 2)
		"door:knock":
			player.play_once("Open")
			world.hud.message("%s: %s" % [title, data.get("message", "Nobody answers.")])
		"treadmill:walk":
			player.enter_pose("Walk", to_global(Vector3(0, 0.1, 0.05)), global_rotation.y)


# ---------------------------------------------------------------- toggles

func _tween_rot(node: Node3D, axis: String, deg: float, t := 0.6) -> void:
	if node:
		create_tween().set_trans(Tween.TRANS_SINE).tween_property(node, "rotation:" + axis, deg_to_rad(deg), t)


func _make_laptop_screen() -> void:
	var lid: Node3D = asset.find_child("Lid", true, false)
	var scr: MeshInstance3D = asset.find_child("Screen", true, false)
	var q := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.33, 0.21)
	q.mesh = qm
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/screen.gdshader")
	q.material_override = m
	lid.add_child(q)
	q.position = scr.position - Vector3(0, 0.0015, 0)
	q.rotation.x = PI / 2
	q.visible = false
	state.screen = q
	var glow := OmniLight3D.new()
	glow.light_color = Color(0.6, 0.75, 1.0)
	glow.light_energy = 0.25
	glow.omni_range = 1.0
	q.add_child(glow)
	glow.position = Vector3(0, 0, 0.1)


func _set_laptop(open: bool) -> void:
	state.open = open
	_tween_rot(asset.find_child("Lid", true, false), "x", -105.0 if open else 0.0)
	state.screen.visible = open


func _set_fridge(open: bool) -> void:
	state.open = open
	_tween_rot(asset.find_child("DoorL", true, false), "y", -100.0 if open else 0.0, 0.8)
	_tween_rot(asset.find_child("DoorR", true, false), "y", 100.0 if open else 0.0, 0.8)
	create_tween().tween_property(state.light, "light_energy", 1.2 if open else 0.0, 0.4)


func _set_tap(on: bool) -> void:
	state.on = on
	state.water.visible = on

