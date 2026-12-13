extends Node
## Scripted screenshot tour, for checking the scene without playing it:
##   godot --path flat/godot --resolution 1280x720 -- --tour --out=/tmp/shots
## Saves a top-down plan view, overviews, character close-ups and one PNG per interaction, then
## quits. Positions come from the layout, so the tour keeps working when layout.json changes.

var main: Node
var player: Node3D
var out_dir := "user://tour"
var cam: Camera3D


func _ready() -> void:
	main = get_parent()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_dir = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out_dir)
	player = main.player
	player.input_enabled = false
	main.hud.help.visible = false
	_run.call_deferred()


func _run() -> void:
	var cats: Array = main.cats
	cats[0].rest_at("CatSpot_SofaL", "Sprawl")
	cats[1].rest_at("CatSpot_TreeTop", "Loaf")
	cats[2].rest_at("CatSpot_Desk", "Loaf")
	await _wait(1.0)
	cam = Camera3D.new()
	main.add_child(cam)
	cam.current = true
	main.hud.visible = false  # camera-only shots: no prompt

	# plan: straight down, ceilings hidden
	get_tree().call_group("ceiling", "hide")
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 12.6
	cam.global_position = Vector3(-0.8, 12.0, 4.5)
	cam.rotation_degrees = Vector3(-90, 90, 0)
	await _shot("00_plan_top_down")
	get_tree().call_group("ceiling", "show")
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	if OS.get_cmdline_user_args().has("--plan-only"):
		get_tree().quit()
		return

	cam.fov = 80
	await _view("01_from_balcony", Vector3(2.2, 1.6, 0.35), Vector3(1.9, 1.1, 6.0))
	await _view("02_from_hallway", Vector3(1.0, 1.6, 9.6), Vector3(2.3, 1.0, 2.0))
	await _view("03_fridge_wall", Vector3(0.9, 1.5, 4.3), Vector3(4.5, 1.0, 4.6))
	await _view("04_kitchen", Vector3(1.3, 1.5, 7.0), Vector3(4.5, 1.0, 7.2))
	await _view("05_desk_and_short_sofa", Vector3(1.2, 1.6, 2.4), Vector3(4.5, 0.8, 2.0))
	await _view("06_side_corridor", Vector3(1.6, 1.5, 6.4), Vector3(-2.8, 1.0, 6.2))
	await _view("07_bedroom_from_entry", Vector3(-3.5, 1.6, 4.3), Vector3(-4.6, 0.9, 0.5))
	await _view("08_bedroom_bed", Vector3(-3.1, 1.6, 1.8), Vector3(-6.0, 0.7, 2.8))
	await _view("09_second_bathroom", Vector3(-4.72, 1.65, 6.32), Vector3(-4.85, 0.5, 8.4))
	await _view("09b_bathroom_one", Vector3(-2.98, 1.6, 6.6), Vector3(-3.9, 0.9, 8.4))
	await _view("09c_scratchers", Vector3(2.3, 1.45, 1.45), Vector3(2.35, 0.45, 0.1))
	await _view("09d_desk_ledge", Vector3(2.9, 1.5, 2.1), Vector3(4.4, 0.7, 0.6))
	await _view("09e_kitchen_protrusion", Vector3(0.9, 1.5, 6.0), Vector3(2.6, 0.7, 8.2))
	await _view("09f_short_sofa", Vector3(2.5, 1.3, 2.5), Vector3(4.2, 0.5, 3.3))
	await _view("09h_bedroom_entry", Vector3(-3.0, 1.6, 5.0), Vector3(-5.6, 0.5, 5.7))
	await _view("09i_sasha_room", Vector3(-2.5, 1.65, 4.25), Vector3(-1.2, 0.6, 0.5))
	await _view("09j_sasha_room_from_bed", Vector3(-2.0, 1.25, 1.9), Vector3(-1.5, 1.0, 4.5))
	await _view("09k_balcony", Vector3(4.45, 1.6, -0.85), Vector3(-5.5, 0.9, -0.7))
	await _view("09l_partition_and_table", Vector3(1.0, 1.6, 3.9), Vector3(3.5, 0.8, 5.6))
	await _view("09m_hall_scratcher", Vector3(1.3, 1.5, 8.6), Vector3(0.4, 0.5, 10.3))
	await _view("09q_corridor_litter_boxes", Vector3(-1.9, 1.5, 7.0), Vector3(-0.9, 0.2, 4.9))
	await _view("09r_small_litter_box", Vector3(1.8, 1.1, 4.25), Vector3(0.1, 0.15, 4.4))
	await _view("09n_armchair_roomba", Vector3(2.0, 1.2, 5.2), Vector3(0.2, 0.3, 4.9))
	await _view("09o_long_sofa_pillow", Vector3(2.0, 1.3, 2.2), Vector3(0.3, 0.5, 3.0))
	await _view("09p_lego_felicia", Vector3(-1.25, 1.25, 2.05), Vector3(-0.3, 0.9, 2.42))
	await _view("09g_bedroom_desk", Vector3(-3.3, 1.6, 2.6), Vector3(-4.8, 0.7, 0.3))

	# character close-ups
	cam.fov = 35
	_place(Vector3(1.4, 0, 1.8), 0.0)
	await _view("10_denis_face", Vector3(1.65, 1.68, 2.85), Vector3(1.4, 1.6, 1.8))
	for i in 3:
		var cp: Vector3 = cats[i].global_position
		var f: Vector3 = cats[i].global_transform.basis.z
		var side: Vector3 = cats[i].global_transform.basis.x
		await _view("11_cat_%d" % i, cp + f * 0.75 + side * 0.45 + Vector3(0, 0.3, 0), cp + Vector3(0, 0.12, 0))
	var kp: Vector3 = cats[3].global_position
	await _view("12_kittens", kp + Vector3(0.25, 1.25, -0.72), kp + Vector3(0.1, 0.1, 0.05))
	player.camera.current = true
	main.hud.visible = true

	_place(Vector3(1.4, 0, 1.8), 0.0)
	player.cam_yaw = PI + 0.25
	player.cam_pitch = -0.25
	await _shot("20_third_person")

	await _act("sofa", "sit", "21_sit_on_long_sofa", 2.4)
	await _act("sofa", "lie", "22_lie_on_long_sofa", 2.2)
	await _act("sofa_short", "sit", "23_sit_on_short_sofa", 2.5)
	await _act("dresser_mirror", "look", "24_mirror", 0.3, 1.5)
	await _act("fridge", "look", "25_fridge", 0.7)
	await _act("kitchen", "wash", "26_wash_hands", 0.7)
	await _act("laptop", "use", "27_laptop", -0.7)
	await _act("balcony_door", "look", "28_look_outside", 0.3)
	await _act("bed", "lie", "29_lie_in_bed", 1.9, 2.2)
	await _act("bed", "sit", "30_sit_on_bed", 2.6, 2.2)

	var cat: Node3D = cats[2]
	cat.on_spot = false
	cat.spot = null
	cat.global_position = Vector3(1.3, 0, 4.6)
	cat.state = "idle"
	cat.timer = 999.0
	_place(Vector3(1.3, 0, 3.8), 0.0)
	for c in cat.get_children():
		if c.has_method("perform"):
			c.perform("pet", player)
	player.cam_yaw = player.pose_yaw + PI + 2.2
	player.cam_pitch = -0.35
	player.zoom = 2.0
	await _wait(1.2)
	await _shot("31_pet_cat")
	player.exit_pose()
	get_tree().quit()


func _view(name: String, from: Vector3, to: Vector3) -> void:
	cam.global_position = from
	cam.look_at(to)
	await _shot(name)


func _place(pos: Vector3, yaw: float) -> void:
	player.exit_pose(false)
	player.global_position = pos
	player.facing = yaw
	player.model.rotation.y = yaw


## Stand at an object's focus point, run one of its actions, and shoot from behind at an angle.
func _act(type: String, action: String, shot: String, yaw_offset: float, zoom := 2.4) -> void:
	var root: Node3D = main.objects_by_type[type][0]
	for c in root.get_children():
		if c.has_method("perform"):
			var p: Vector3 = c.focus().pos
			_place(Vector3(p.x, 0, p.z), 0.0)
			c.perform(action, player)
			break
	player.cam_yaw = player.pose_yaw + PI + yaw_offset
	player.cam_pitch = -0.28
	player.zoom = zoom
	await _wait(1.1)
	await _shot(shot)
	player.exit_pose()


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _shot(name: String) -> void:
	await _wait(0.3)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name + ".png"))
	print("shot ", name)
