extends HBoxContainer

signal close_requested
signal layout_changed

const CHILD_NAMES := [&"Network", &"ResMan", &"GUI", &"Steam", &"NWScript", &"DM", &"Sound"]

var _factories: Dictionary
var _checks: Dictionary
var _children: Dictionary
var _pending_open: Dictionary
var _pending_close: Dictionary
var _dragging := false

func configure(factories: Dictionary, saved_children: Dictionary, saved_position := Vector2(10, 10)) -> void:
	_factories = factories.duplicate()
	alignment = BoxContainer.ALIGNMENT_BEGIN
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	position = saved_position
	var choices := _make_panel("Debug", func(): close_requested.emit())
	choices.get_parent().name = "SelectorPanel"
	var title: Label = choices.get_child(0).get_child(0)
	title.mouse_filter = Control.MOUSE_FILTER_STOP
	title.gui_input.connect(_drag_selector)
	visibility_changed.connect(func():
		if not is_visible_in_tree(): _dragging = false)
	for child_name: StringName in CHILD_NAMES:
		var factory: Callable = _factories.get(child_name, Callable())
		if not factory.is_valid():
			continue
		var toggle := CheckBox.new()
		toggle.name = child_name
		toggle.text = child_name
		toggle.toggled.connect(_request_child.bind(child_name))
		choices.add_child(toggle)
		_checks[child_name] = toggle
		var settings: Variant = saved_children.get(child_name)
		if settings is Dictionary and settings.get("enabled", false) == true:
			_pending_open[child_name] = true

func snapshot_children() -> Dictionary:
	var state := {}
	for child_name in _checks:
		state[child_name] = {"enabled": _children.has(child_name)}
	return state

func blocks_pointer(point: Vector2) -> bool:
	for child in get_children():
		if child is PanelContainer and child.is_visible_in_tree() and child.get_global_rect().has_point(point): return true
	return false

func _drag_selector(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if not _dragging: layout_changed.emit()
	elif _dragging and event is InputEventMouseMotion:
		var bound := (get_viewport_rect().size - Vector2(48, 24)).max(Vector2.ZERO)
		position = (position + event.relative).clamp(Vector2.ZERO, bound)

func _request_child(enabled: bool, child_name: StringName) -> void:
	if enabled:
		if not _children.has(child_name):
			_pending_open[child_name] = true
	else:
		_pending_open.erase(child_name)
		if _children.has(child_name):
			_pending_close[child_name] = true

# The parent invokes this only for an admitted NUI frame.
func update_nui_frame() -> void:
	if _pending_close.is_empty() and _pending_open.is_empty(): return
	for child_name in _pending_close:
		_retire_child(child_name)
	_pending_close.clear()
	for child_name in _pending_open:
		_open_child(child_name)
	_pending_open.clear()
	layout_changed.emit()

func retire_children() -> void:
	for child_name in _children.keys():
		_retire_child(child_name)
	_pending_open.clear()
	_pending_close.clear()

func _open_child(child_name: StringName) -> void:
	var body: Control = _factories[child_name].call()
	var toggle: CheckBox = _checks[child_name]
	toggle.set_pressed_no_signal(is_instance_valid(body))
	if not is_instance_valid(body):
		return
	var contents := _make_panel(child_name, _request_child.bind(false, child_name))
	contents.add_child(body)
	_children[child_name] = contents.get_parent()

func _retire_child(child_name: StringName) -> void:
	var panel: PanelContainer = _children[child_name]
	_children.erase(child_name)
	panel.hide()
	remove_child(panel)
	panel.queue_free()
	var toggle: CheckBox = _checks[child_name]
	toggle.set_pressed_no_signal(false)

func _make_panel(title: String, close: Callable) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.name = title + "Panel"
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	add_child(panel)
	var content := VBoxContainer.new()
	panel.add_child(content)
	var header := HBoxContainer.new()
	content.add_child(header)
	var caption := Label.new()
	caption.text = title
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(caption)
	var dismiss := Button.new()
	dismiss.name = "Close"
	dismiss.text = "×"
	dismiss.pressed.connect(close)
	header.add_child(dismiss)
	return content
