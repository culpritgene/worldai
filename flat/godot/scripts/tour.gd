extends Node
## Scripted screenshot tour, for checking the scene without playing it:
##   godot --path flat/godot --resolution 1280x720 -- --tour --out=/tmp/shots
## Drives Denis through the main interactions and saves a PNG per step, then quits.

var main: Node
var player: Node3D
var out_dir := "user://tour"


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

	# overview from the balcony corner
	var cam := Camera3D.new()
	cam.fov = 75
	main.add_child(cam)
	cam.global_position = Vector3(3.35, 2.45, 0.3)
	cam.look_at(Vector3(1.5, 0.6, 5.2))
	cam.current = true
	await _shot("01_overview_from_balcony")
	cam.global_position = Vector3(0.9, 2.3, 7.4)
	cam.look_at(Vector3(2.3, 0.7, 2.0))
	await _shot("02_overview_from_hallway")
	cam.global_position = Vector3(1.8, 1.6, 4.2)
	cam.look_at(Vector3(4.1, 1.0, 5.4))
	await _shot("03_kitchen_and_fridge")
	# close-ups of the characters
	cam.fov = 35
	_place(Vector3(1.8, 0, 1.9), 0.0)
	cam.global_position = Vector3(2.5, 1.3, 5.2)
	cam.look_at(Vector3(1.8, 0.92, 1.9))
	await _shot("00a_denis_front")
	cam.global_position = Vector3(2.1, 1.68, 2.9)
	cam.look_at(Vector3(1.8, 1.6, 1.9))
	await _shot("00b_denis_face")
	for i in 3:
		var cp: Vector3 = cats[i].global_position
		var f: Vector3 = cats[i].global_transform.basis.z
		var side: Vector3 = cats[i].global_transform.basis.x
		cam.global_position = cp + f * 0.75 + side * 0.45 + Vector3(0, 0.3, 0)
		cam.look_at(cp + Vector3(0, 0.12, 0))
		await _shot("00c_cat_%d" % i)
	cam.fov = 75
	player.camera.current = true

	_place(Vector3(1.8, 0, 2.0), 0.0)
	player.cam_yaw = -(PI - 0.3)
	await _shot("04_denis_third_person")

	_do("sofa", "sit", Vector3(1.3, 0, 3.4))
	player.cam_yaw = deg_to_rad(110)
	player.cam_pitch = -0.2
	await _wait(0.8)
	await _shot("05_sit_on_sofa")
	_do("sofa", "lie", Vector3(1.3, 0, 3.0))
	await _wait(0.8)
	await _shot("06_lie_on_sofa")
	player.exit_pose()

	_place(Vector3(0.7, 0, 8.2), 0.0)
	_do("dresser_mirror", "look", Vector3(0.7, 0, 8.3))
	player.cam_yaw = -(PI + 0.25)
	player.cam_pitch = -0.1
	player.zoom = 1.5
	await _wait(0.9)
	await _shot("07_mirror")
	player.exit_pose()
	player.zoom = 2.6

	_do("fridge", "look", Vector3(2.0, 0, 5.2))
	player.cam_yaw = PI - 0.6
	player.cam_pitch = -0.3
	await _wait(1.2)
	await _shot("08_fridge_open")
	player.exit_pose()

	_do("kitchen", "wash", Vector3(3.2, 0, 5.8))
	player.cam_yaw = deg_to_rad(-90 - 35)
	await _wait(0.9)
	await _shot("09_wash_hands")
	player.exit_pose()

	_do("laptop", "use", Vector3(2.3, 0, 1.5))
	player.cam_yaw = deg_to_rad(-90 + 40)
	player.cam_pitch = -0.35
	await _wait(1.0)
	await _shot("10_use_laptop")
	player.exit_pose()

	var cat: Node3D = cats[2]
	cats[2].on_spot = false
	cats[2].spot = null
	cat.global_position = Vector3(1.7, 0, 4.8)
	cat.state = "idle"
	cat.timer = 999.0
	_place(Vector3(1.7, 0, 4.0), 0.0)
	_pet(cat)
	player.cam_yaw = deg_to_rad(-120)
	player.cam_pitch = -0.35
	player.zoom = 2.0
	await _wait(1.2)
	await _shot("11_pet_cat")
	player.exit_pose()

	_do("balcony_door", "look", Vector3(1.95, 0, 1.4))
	player.cam_yaw = deg_to_rad(-10)
	player.cam_pitch = -0.15
	player.zoom = 2.4
	await _wait(1.3)
	await _shot("12_balcony")
	player.exit_pose()

	_place(Vector3(1.8, 0, 4.9), PI)
	player.enter_pose("Dance", player.global_position, PI)
	player.cam_yaw = -0.2
	await _wait(0.7)
	await _shot("13_dance")
	player.enter_pose("SitFloor", player.global_position, PI)
	await _wait(0.8)
	await _shot("14_sit_on_floor")
	player.exit_pose()

	_place(Vector3(1.7, 0, 2.2), 0.0)
	player.first_person = true
	player.cam_yaw = -(PI - 0.35)
	player.cam_pitch = -0.1
	await _wait(0.4)
	await _shot("15_first_person")
	get_tree().quit()


func _pet(cat: Node3D) -> void:
	for c in cat.get_children():
		if c.has_method("perform"):
			c.perform("pet", player)


func _place(pos: Vector3, yaw: float) -> void:
	player.exit_pose(false)
	player.global_position = pos
	player.facing = yaw
	player.model.rotation.y = yaw


func _do(type: String, action: String, stand_at: Vector3) -> void:
	_place(stand_at, 0.0)
	var root: Node3D = main.objects_by_type[type][0]
	for c in root.get_children():
		if c.has_method("perform"):
			c.perform(action, player)
			return


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _shot(name: String) -> void:
	await _wait(0.3)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name + ".png"))
	print("shot ", name)
