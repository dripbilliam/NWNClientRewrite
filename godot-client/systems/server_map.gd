extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)

var wanted := false
var view_id := -1
var alloy_inputs: Control
var board
var scroll: ScrollContainer
var native_skin

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	configure_placement("Area Map", "area-map", Vector2(150, 100), storage)
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	alloy_inputs = Control.new()
	alloy_inputs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(alloy_inputs)
	scroll = ScrollContainer.new()
	scroll.scroll_hint_mode = ScrollContainer.SCROLL_HINT_MODE_DISABLED
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	alloy_inputs.add_child(scroll)
	board = preload("res://systems/map_board.gd").new()
	board.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(board)
	close_requested.connect(close_map)
	reset()

func reset() -> void:
	dragging = false
	if is_instance_valid(native_skin): native_skin.reset_view()
	wanted = false
	view_id = -1
	board.reset()
	hide()

func open() -> void:
	if wanted:
		present_if_ready()
		if visible: move_to_front()
		return
	wanted = true
	# The native owner refreshes live exploration and the current marker here.
	request.emit({"kind": "map-open"})
	present_if_ready()

func present_if_ready() -> void:
	if not wanted or not is_instance_valid(native_skin) or not native_skin.display_ready():
		hide()
		return
	if visible: return
	if native_skin.auto_center: native_skin.follow_player()
	show()
	move_to_front()

func close_map() -> void:
	dragging = false
	if wanted: request.emit({"kind": "map-close"})
	board.reset_pointer()
	wanted = false
	hide()
	if is_instance_valid(native_skin): native_skin.close_editor()

func set_area(view: int, width: int, height: int) -> void:
	if not wanted or view < 0 or view <= view_id: return
	view_id = view
	board.configure(width, height)
	_clamp()
	if is_instance_valid(native_skin): native_skin.map_changed()

func set_disclosure(view: int, explored: Array, pins: Array) -> void:
	if not wanted or view < 0 or view != view_id: return
	board.set_disclosure(explored, pins)
