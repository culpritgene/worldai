class_name WaiEyes
extends SubViewport
## An actor's own view of the 3D world: a camera of its own, drawn only when its
## mind is about to decide. The picture becomes one `image` part of the
## observation. Each picture can also be kept on disk, named in the event log
## as actor.saw, so one can look up what a mind was shown.
##
## Where nothing is drawn (headless), see() gives no picture and the mind
## decides from its other observations.

const WAIT_FRAMES := 4

## () -> Transform3D of the camera. Also the place to update what only this actor sees.
var stand: Callable
## () -> String that says what the picture shows.
var caption: Callable
var quality := 0.8
## Folder for the pictures; "" keeps none.
var save_to := ""
## Draw at once instead of with the next frame. For filming, where every frame counts.
var at_once := false
var camera := Camera3D.new()


static func make(p_stand: Callable, p_caption: Callable, pixels: Vector2i = Vector2i(960, 540), fov: float = 60.0) -> WaiEyes:
	var e := WaiEyes.new()
	e.stand = p_stand
	e.caption = p_caption
	e.size = pixels
	e.camera.fov = fov
	e.render_target_update_mode = SubViewport.UPDATE_DISABLED
	e.msaa_3d = Viewport.MSAA_2X
	e.add_child(e.camera)
	return e


## An observation part, or {} when there is nothing to show.
func see(picture_name: String) -> Dictionary:
	if DisplayServer.get_name() == "headless" or not is_inside_tree():
		return {}
	camera.global_transform = stand.call()
	camera.current = true
	var drawn: Array[bool] = [false]
	var on_drawn := func() -> void: drawn[0] = true
	render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.frame_post_draw.connect(on_drawn, CONNECT_ONE_SHOT)
	for i in 0 if at_once else WAIT_FRAMES:
		await get_tree().process_frame
		if drawn[0]:
			break
	if not drawn[0]:  # a covered window draws nothing by itself
		RenderingServer.force_draw(false)
		if RenderingServer.frame_post_draw.is_connected(on_drawn):
			RenderingServer.frame_post_draw.disconnect(on_drawn)
	var image := get_texture().get_image()
	if image == null or image.is_empty():
		return {}
	var jpeg := image.save_jpg_to_buffer(quality)
	if save_to != "":
		DirAccess.make_dir_recursive_absolute(save_to)
		var f := FileAccess.open(save_to.path_join(picture_name), FileAccess.WRITE)
		if f:
			f.store_buffer(jpeg)
	return {"type": "image", "media_type": "image/jpeg", "data": Marshalls.raw_to_base64(jpeg), "caption": caption.call()}
