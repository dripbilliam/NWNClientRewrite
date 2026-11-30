extends CanvasLayer

const Selector := preload("res://systems/stock_debug_selector.gd")
const Visibility := preload("res://systems/stock_debug_selector_visibility.gd")
const ResMan := preload("res://systems/stock_debug_resman.gd")
const Sound := preload("res://systems/stock_debug_sound.gd")
const SECTION := "stock-debug-selector"

var _visibility: Visibility
var _shortcut: Callable
var _frame_admitted: Callable
var _catalog_source: Callable
var _stream_source: Callable
var _dm_factory: Callable
var _layout_path: String
var _saved_children: Dictionary
var _saved_position := Vector2(10, 10)
var _layout_dirty := false

func configure(layout_path: String, frame_admitted: Callable, shortcut: Callable, catalog_source: Callable,
		stream_source: Callable, dm_factory: Callable = Callable()) -> void:
	layer = 32
	_layout_path = layout_path
	_frame_admitted = frame_admitted
	_shortcut = shortcut
	_catalog_source = catalog_source
	_stream_source = stream_source
	_dm_factory = dm_factory
	var config := ConfigFile.new()
	if config.load(_layout_path) == OK:
		var children: Variant = config.get_value(SECTION, "children", {})
		if children is Dictionary: _saved_children = children
		var position: Variant = config.get_value(SECTION, "position", _saved_position)
		if position is Vector2 and position.is_finite(): _saved_position = position
	_visibility = Visibility.new()
	add_child(_visibility)
	_visibility.configure(_build_selector, _retire_selector, false)
	set_process(false)

func set_preference(enabled: bool) -> void:
	_visibility.apply_preference(enabled)
	set_process(is_instance_valid(_visibility.current_selector()))

func blocks_pointer(point: Vector2) -> bool:
	if not is_instance_valid(_visibility) or not _visibility.is_displayed(): return false
	var current := _visibility.current_selector() as Selector
	return is_instance_valid(current) and current.blocks_pointer(point)

func _input(event: InputEvent) -> void:
	if not _shortcut.is_valid() or not _frame_admitted.is_valid() or not _frame_admitted.call(): return
	if not event is InputEventKey or not event.pressed or event.echo or not event.ctrl_pressed or not event.shift_pressed: return
	var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
	if key != KEY_F12: return
	_shortcut.call()
	get_viewport().set_input_as_handled()

func _process(_delta: float) -> void:
	var eligible: bool = _frame_admitted.is_valid() and _frame_admitted.call()
	_visibility.update_nui_frame(Visibility.NUI_MEMBERSHIP if eligible else 0)
	var current: Selector = _visibility.current_selector()
	if not is_instance_valid(current):
		set_process(false)
	elif _visibility.is_displayed():
		current.update_nui_frame()

func _build_selector() -> Selector:
	var selector := Selector.new()
	var factories := {&"ResMan": _make_resman, &"Sound": _make_sound}
	if _dm_factory.is_valid(): factories[&"DM"] = _dm_factory
	selector.configure(factories, _saved_children, _saved_position)
	selector.close_requested.connect(_visibility.request_title_close)
	selector.layout_changed.connect(_save_layout.bind(selector))
	return selector

func _make_resman() -> Control:
	var resman := ResMan.new()
	resman.configure(_catalog_source)
	return resman

func _make_sound() -> Control:
	var sound := Sound.new()
	sound.configure_source(_stream_source)
	return sound

func _retire_selector(selector: Selector) -> void:
	_save_layout(selector)
	selector.retire_children()

func _save_layout(selector: Selector) -> void:
	var children := _saved_children.merged(selector.snapshot_children(), true)
	if _saved_position != selector.position or _saved_children != children:
		_saved_position = selector.position
		_saved_children = children
		_layout_dirty = true
	if not _layout_dirty or _layout_path.is_empty(): return
	var config := ConfigFile.new()
	var error := config.load(_layout_path)
	if error != OK and error != ERR_FILE_NOT_FOUND: return
	config.set_value(SECTION, "position", _saved_position)
	config.set_value(SECTION, "children", _saved_children)
	_layout_dirty = config.save(_layout_path) != OK
