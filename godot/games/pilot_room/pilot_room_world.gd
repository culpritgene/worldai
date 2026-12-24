class_name PilotRoomWorld
extends Node3D
## The pilot's scene, built in code from primitives so it needs no assets:
## two rooms, a wall with a doorway, a crate to walk around, a key, a gem, a
## door and a pedestal. It is a view: it changes only in response to committed
## events (on_event), and answers read-only questions through query().

const LAYER_STATIC := 1  # floor, walls, furniture: baked into the navigation map
const LAYER_DOOR := 2    # stops bodies but is not on the navigation map
const LAYER_BODY := 4
const HALF_X := 6.0
const HALF_Z := 4.0
const WALL_X := 1.0
const DOORWAY_HALF := 1.0
const CARRY_OFFSET := Vector3(0, 2.15, 0)

var entities: Dictionary = {}  # id -> Node3D
## This scene's own navigation map. Scenes that share the default map see each
## other's regions, and a freed scene's region lingers until the next map sync.
var nav_map: RID
var _nav: NavigationRegion3D
var _door_shape: CollisionShape3D


func _ready() -> void:
	nav_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_active(nav_map, true)
	_nav = NavigationRegion3D.new()
	add_child(_nav)
	_nav.set_navigation_map(nav_map)
	_box(_nav, "Floor", Vector3(0, -0.1, 0), Vector3(HALF_X * 2, 0.2, HALF_Z * 2), Color(0.34, 0.37, 0.42))
	var wall := Color(0.62, 0.6, 0.56)
	_box(_nav, "WallN", Vector3(0, 1, -HALF_Z - 0.15), Vector3(HALF_X * 2 + 0.6, 2, 0.3), wall)
	_box(_nav, "WallS", Vector3(0, 1, HALF_Z + 0.15), Vector3(HALF_X * 2 + 0.6, 2, 0.3), wall)
	_box(_nav, "WallW", Vector3(-HALF_X - 0.15, 1, 0), Vector3(0.3, 2, HALF_Z * 2), wall)
	_box(_nav, "WallE", Vector3(HALF_X + 0.15, 1, 0), Vector3(0.3, 2, HALF_Z * 2), wall)
	var side := HALF_Z - DOORWAY_HALF
	_box(_nav, "DividerN", Vector3(WALL_X, 1, -DOORWAY_HALF - side / 2), Vector3(0.3, 2, side), wall)
	_box(_nav, "DividerS", Vector3(WALL_X, 1, DOORWAY_HALF + side / 2), Vector3(0.3, 2, side), wall)
	_box(_nav, "Crate", Vector3(-2.2, 0.5, -0.4), Vector3(1.4, 1, 1.4), Color(0.55, 0.4, 0.25))
	entities["pedestal"] = _box(_nav, "Pedestal", Vector3(4.6, 0.45, 0), Vector3(0.8, 0.9, 0.8), Color(0.8, 0.8, 0.85))

	var door := _box(self, "Door", Vector3(WALL_X, 1, 0), Vector3(0.2, 2, DOORWAY_HALF * 2), Color(0.5, 0.25, 0.12), LAYER_DOOR)
	_door_shape = door.get_node("Shape")
	entities["door"] = door
	entities["key"] = _item("Key", Vector3(-5.0, 0.3, -3.0), Color(1.0, 0.82, 0.2), BoxMesh.new(), Vector3(0.5, 0.12, 0.2))
	entities["gem"] = _item("Gem", Vector3(-1.0, 0.35, 3.0), Color(0.2, 0.9, 0.85), SphereMesh.new(), Vector3(0.45, 0.45, 0.45))
	_bake()


## Add a walking body for an actor and register it as an entity.
func spawn_body(actor_id: String, at: Vector3, color: Color) -> WaiBody3D:
	var body := WaiBody3D.new()
	body.name = actor_id
	body.max_speed = 2.4  # slow enough to follow by eye
	body.collision_layer = LAYER_BODY
	body.collision_mask = LAYER_STATIC | LAYER_DOOR
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.35
	capsule.height = 1.8
	shape.shape = capsule
	shape.position.y = 0.9
	body.add_child(shape)
	var mesh := CapsuleMesh.new()
	mesh.radius = 0.35
	mesh.height = 1.8
	body.add_child(_mesh(mesh, color, Vector3(0, 0.9, 0)))
	var visor := BoxMesh.new()
	visor.size = Vector3(0.45, 0.16, 0.2)
	body.add_child(_mesh(visor, Color(0.08, 0.08, 0.1), Vector3(0, 1.45, -0.28)))  # shows which way it faces
	add_child(body)
	body.global_position = at
	entities[actor_id] = body
	return body


func _exit_tree() -> void:
	if nav_map.is_valid():
		NavigationServer3D.free_rid(nav_map)
		nav_map = RID()


## True once the navigation server has built this scene's map, which happens a
## few frames after _ready (more on a busy machine). Paths are empty before that.
func nav_ready() -> bool:
	return NavigationServer3D.map_get_iteration_id(nav_map) > 0 \
		and not NavigationServer3D.map_get_path(nav_map, Vector3(-4, 0, 2), Vector3(4, 0, 2), true).is_empty()


func query() -> WaiWorldQuery:
	return _Query.new(self)


## Keep the scene in step with the log. Safe to drive from a live match or a replay.
func on_event(e: WaiEvent) -> void:
	match e.type:
		"pilot_room.picked_up":
			_move(entities[e.payload["item"]], entities[e.actor], CARRY_OFFSET)
		"pilot_room.dropped":
			var p: Array = e.payload["position"]
			_move(entities[e.payload["item"]], self, Vector3(p[0], 0.3, p[2]))
		"pilot_room.door_opened":
			_door_shape.set_deferred("disabled", true)
			entities["key"].visible = false
			var door: Node3D = entities["door"]
			create_tween().tween_property(door, "position:y", -0.95, 0.6)
		"pilot_room.gem_placed":
			_move(entities["gem"], entities["pedestal"], Vector3(0, 0.75, 0))


func _move(node: Node3D, new_parent: Node3D, at: Vector3) -> void:
	node.get_parent().remove_child(node)
	new_parent.add_child(node)
	node.position = at


func _bake() -> void:
	var mesh := NavigationMesh.new()
	mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	mesh.geometry_collision_mask = LAYER_STATIC
	mesh.agent_radius = 0.5
	mesh.agent_height = 2.0
	var source := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(mesh, source, _nav)
	NavigationServer3D.bake_from_source_geometry_data(mesh, source)
	_nav.navigation_mesh = mesh


func _box(parent: Node, p_name: String, at: Vector3, size: Vector3, color: Color, layer: int = LAYER_STATIC) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = p_name
	body.collision_layer = layer
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh := BoxMesh.new()
	mesh.size = size
	body.add_child(_mesh(mesh, color, Vector3.ZERO))
	parent.add_child(body)
	body.position = at
	return body


func _item(p_name: String, at: Vector3, color: Color, mesh: PrimitiveMesh, size: Vector3) -> Node3D:
	var node := _mesh(mesh, color, at)
	node.name = p_name
	node.scale = size
	(node.material_override as StandardMaterial3D).emission_enabled = true
	(node.material_override as StandardMaterial3D).emission = color * 0.6
	add_child(node)
	return node


func _mesh(mesh: Mesh, color: Color, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mi.material_override = mat
	mi.position = at
	return mi


class _Query extends WaiWorldQuery:
	var _w: PilotRoomWorld

	func _init(w: PilotRoomWorld) -> void:
		_w = w

	func has_entity(id: String) -> bool:
		return _w.entities.has(id)

	func position_of(id: String) -> Vector3:
		return (_w.entities[id] as Node3D).global_position

	func entity_of(node: Object) -> String:
		var found: Variant = _w.entities.find_key(node)
		return found if found != null else ""

	func path(from: Vector3, to: Vector3) -> PackedVector3Array:
		return NavigationServer3D.map_get_path(_w.nav_map, from, to, true)
