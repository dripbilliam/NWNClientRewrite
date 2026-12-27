extends RefCounted

# One OS shape publisher across menus, loads and area changes. CX alone
# combines software, camera and HUD holds and requests the final visibility.
signal failed(reason: String)
const BACKEND := &"NwnAlloy"
var hardware_publisher: Callable
var _bound := false
var _visible := true
var _blank: Image
var _shapes := {}

func open() -> String:
	if _bound: return "Cursor window already attached"
	var error: String = ClassDB.class_call_static(BACKEND, &"cursor_open", get_instance_id(), self)
	_bound = error.is_empty()
	return error

func software(enabled: bool) -> bool:
	if not _bound: return false
	var error: String = ClassDB.class_call_static(BACKEND, &"cursor_software", get_instance_id(), int(enabled))
	if not error.is_empty(): failed.emit(error)
	return error.is_empty()

func set_shape(image: Image, shape: Input.CursorShape, hotspot: Vector2) -> void:
	if not _bound: return
	if image == null:
		_shapes.erase(shape)
	else:
		_shapes[shape] = [image, hotspot]
	if _visible: _publish(image, shape, hotspot)

func _publish(image: Image, shape: Input.CursorShape, hotspot: Vector2) -> void:
	if hardware_publisher.is_valid():
		hardware_publisher.call(image, shape, hotspot)
	elif DisplayServer.get_name() != "headless":
		Input.set_custom_mouse_cursor(image, shape, hotspot)

# Matches ShowCursor query (-1), hide (0) and show (1). Never change
# Input.mouse_mode here. A hidden shape still receives window motion.
func window_cursor_visibility(toggle: int) -> int:
	if toggle == -1: return int(_visible)
	if toggle != 0 and toggle != 1: return -1
	_visible = toggle == 1
	if not _visible and _blank == null: _blank = Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	for shape in range(Input.CURSOR_ARROW, Input.CURSOR_HELP + 1):
		if _visible and _shapes.has(shape):
			_publish(_shapes[shape][0], shape, _shapes[shape][1])
		else:
			_publish(null if _visible else _blank, shape, Vector2.ZERO)
	return int(_visible)

func close() -> String:
	if not _bound: return ""
	var error: String = ClassDB.class_call_static(BACKEND, &"cursor_close", get_instance_id())
	if not error.is_empty(): return error
	_bound = false
	for shape in _shapes: _publish(null, shape, Vector2.ZERO)
	_shapes.clear()
	_blank = null
	hardware_publisher = Callable()
	return ""