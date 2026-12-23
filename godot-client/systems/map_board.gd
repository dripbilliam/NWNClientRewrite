extends Control

signal pin_action(pin: Dictionary)
signal panned(relative: Vector2)
signal note_dropped(point: Vector2, data: Dictionary)

var columns := 0
var rows := 0
var explored: Array = []
var pins: Array = []
var zoom := 16
var point: Array = []
var heading := 0.0
var hovered := -1
var pressed_pin := -1
var alloy_pick: Callable
var drag_source: Callable
var moved := false
var panning := false
var last_drag: Dictionary = {}

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	tooltip_auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	mouse_exited.connect(_clear_pin)

func _get_tooltip(_position: Vector2) -> String:
	return ""

# The CX pin hit is the only source of a tooltip. A fresh server disclosure
# clears the hit, including when a new note reuses the same numeric ID.
func current() -> bool:
	return hovered >= 0 and hovered < pins.size() and pins[hovered].visible and not panning

func native_tooltip_content() -> Dictionary:
	if not current(): return {}
	var pin: Dictionary = pins[hovered]
	var caption := str(pin.rich.get("text", ""))
	if caption.is_empty(): return {}
	var owner_id := get_instance_id()
	return {"owner":owner_id, "identity":[owner_id,pin.viewId,pin.type,pin.reference,caption],
			"text":caption, "below":false}

func reset() -> void:
	columns = 0
	rows = 0
	explored = []
	pins = []
	point = []
	heading = 0.0
	last_drag = {}
	reset_pointer()

func _clear_pin() -> void:
	hovered = -1
	pressed_pin = -1

func reset_pointer() -> void:
	_clear_pin()
	moved = false
	panning = false

func configure(width: int, height: int) -> void:
	reset()
	columns = width
	rows = height
	zoom = 16
	resize_map()

func set_disclosure(tiles: Array, markers: Array) -> void:
	# Keep the previous exploration receipt immutable for CX tile changes.
	explored = tiles.duplicate()
	pins = markers.duplicate(true)
	_clear_pin()

func resize_map() -> void:
	custom_minimum_size = Vector2(columns * zoom, rows * zoom)

func origin() -> Vector2:
	return ((size - Vector2(columns * zoom, rows * zoom)) / 2).max(Vector2.ZERO)

func center(value: Array) -> Vector2:
	return origin() + Vector2(columns * zoom / 2.0 + float(value[0]) * 100 * zoom / 16.0, rows * zoom / 2.0 - float(value[1]) * 100 * zoom / 16.0)

func pin_at(at: Vector2) -> int:
	if not alloy_pick.is_valid(): return -1
	var hit: String = alloy_pick.call(get_global_transform_with_canvas() * at)
	if hit.is_empty(): return -1
	for index in pins.size():
		var pin: Dictionary = pins[index]
		if pin.visible and hit == "%d:%d" % [pin.type, pin.reference]: return index
	return -1

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		hovered = pin_at(event.position)
		if panning and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			moved = true
			panned.emit(event.relative)
			accept_event()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var hit := pin_at(event.position)
		if event.pressed:
			pressed_pin = hit
			moved = false
			panning = hit < 0
		else:
			if hit >= 0 and hit == pressed_pin and not moved: pin_action.emit(pins[hit])
			pressed_pin = -1
			panning = false
		accept_event()

func tile_at_point(at: Vector2) -> int:
	var local := at - origin()
	var x := floori(local.x / zoom)
	var y := rows - 1 - floori(local.y / zoom)
	return y * columns + x if x >= 0 and x < columns and y >= 0 and y < rows else -1

func _can_drop_data(at: Vector2, data: Variant) -> bool:
	if not data is Dictionary or not drag_source.is_valid() or not drag_source.call(data): return false
	var index := tile_at_point(at)
	var disclosed := index >= 0 and index < explored.size() and int(explored[index]) == 1
	last_drag = {"point": [at.x, at.y], "tile": index, "explored": disclosed}
	return disclosed

func _drop_data(at: Vector2, data: Variant) -> void:
	if _can_drop_data(at, data): note_dropped.emit(at, data)
