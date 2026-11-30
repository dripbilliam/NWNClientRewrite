extends Texture2D

# RenderingServer owns its ordinary and sRGB views. This resource owns the
# original device allocation, which must outlive the shared views.
var _render_texture := RID()
var _device_texture := RID()
var _size := Vector2i.ZERO

static func take(render_texture: RID, device_texture: RID, size: Vector2i) -> Texture2D:
	var texture := new()
	texture._render_texture = render_texture
	texture._device_texture = device_texture
	texture._size = size
	return texture

func _get_width() -> int:
	return _size.x

func _get_height() -> int:
	return _size.y

func _get_rid() -> RID:
	return _render_texture

func _has_alpha() -> bool:
	return true

func _get_image() -> Image:
	return RenderingServer.texture_2d_get(_render_texture)

static func retire_device_handles(handles: Array) -> void:
	var live: Array = handles.filter(func(handle: RID): return handle.is_valid())
	if live.is_empty() or not is_instance_valid(RenderingServer):
		return
	RenderingServer.call_on_render_thread(func():
		var device := RenderingServer.get_rendering_device()
		if device != null:
			for handle: RID in live:
				device.free_rid(handle))

func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or not _render_texture.is_valid() or not is_instance_valid(RenderingServer):
		return
	RenderingServer.free_rid(_render_texture)
	var allocation := _device_texture
	RenderingServer.call_on_render_thread(func():
		var device := RenderingServer.get_rendering_device()
		if device != null and device.texture_is_valid(allocation):
			device.free_rid(allocation))
