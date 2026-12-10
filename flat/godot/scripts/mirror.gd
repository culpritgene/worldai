extends Node3D
## Planar mirror. Renders the room from the active camera reflected in this plane (+Z is the
## mirror's normal) into a SubViewport and shows it, flipped, on a quad. The reflected camera uses
## an off-axis frustum whose near plane is the mirror itself, so nothing behind the mirror shows.

var size := Vector2(0.95, 0.62)
var vp: SubViewport
var cam: Camera3D
var quad: MeshInstance3D


func _ready() -> void:
	vp = SubViewport.new()
	vp.size = Vector2i(int(size.x * 640), int(size.y * 640))
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_2X
	add_child(vp)
	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_FRUSTUM
	vp.add_child(cam)
	quad = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = size
	quad.mesh = q
	quad.position = Vector3(0, 0, 0.003)
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/mirror.gdshader")
	m.set_shader_parameter("reflection", vp.get_texture())
	quad.material_override = m
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(quad)


func _process(_delta: float) -> void:
	var main_cam := get_viewport().get_camera_3d()
	if main_cam == null or main_cam == cam:
		return
	(quad.mesh as QuadMesh).size = size
	var t := global_transform
	var n := t.basis.z.normalized()
	var r := t.basis.x.normalized()
	var u := t.basis.y.normalized()
	var c := t.origin + n * 0.003
	var e := main_cam.global_position
	var dist := (e - c).dot(n)
	if dist < 0.05:
		return
	var e2 := e - 2.0 * dist * n
	cam.global_transform = Transform3D(Basis(-r, u, -n), e2)
	var rel := c - e2
	cam.set_frustum(size.y, Vector2(rel.dot(-r), rel.dot(u)), dist, 40.0)
	cam.cull_mask = 0xFFFFF  # the mirror always shows Denis, even in first person
