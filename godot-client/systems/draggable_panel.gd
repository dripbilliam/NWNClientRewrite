extends PanelContainer
const MenuBuilder=preload("res://systems/native_menu_builder.gd")
const MenuStyle=preload("res://systems/native_client_menu_style.gd")
const Appearance = preload("res://systems/native_data/window_appearance.gd")

signal close_requested

var title := ""
var content: VBoxContainer
var dragging := false
var drag_offset := Vector2.ZERO
var settings_path := "user://native-menu-layout.cfg"
var layout_key := ""
var heading: Label
var close_hides := true
var window_column: VBoxContainer
var close_button: BaseButton
var title_bar: HBoxContainer
var visual_extent := Vector2.ZERO
var pending_native_theme: Theme
var pending_native_theme_source:=0
var stock_window_position := false
var _stock_window_drag_locked := false
var _manual_window_position := Vector2.ZERO
var hud_layout_active := false
var _hud_layout_ratio := Vector2.ZERO
var _hud_layout_baseline := Vector2.ZERO
var _hud_layout_default := Vector2.ZERO

func set_caption(caption: String) -> void:
	title = caption
	if heading != null:
		heading.text = caption

func configure_placement(caption: String, key: String, initial: Vector2, storage: String) -> void:
	title = caption
	layout_key = key
	settings_path = storage
	_hud_layout_default = initial
	position = initial
	custom_minimum_size = Vector2(300, 140)
	mouse_filter = Control.MOUSE_FILTER_STOP
	if not settings_path.is_empty():
		var config := ConfigFile.new()
		if config.load(settings_path) == OK:
			position = config.get_value("positions", layout_key, initial)

func configure(caption: String, key: String, initial: Vector2, storage: String = "user://native-menu-layout.cfg") -> void:
	configure_placement(caption, key, initial, storage)
	var column := VBoxContainer.new()
	window_column=column
	add_child(column)
	var bar := HBoxContainer.new()
	title_bar=bar
	column.add_child(bar)
	heading = Label.new()
	heading.text = caption
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.custom_minimum_size.y = 30
	heading.mouse_filter = Control.MOUSE_FILTER_STOP
	heading.gui_input.connect(_title_input)
	bar.add_child(heading)
	var close := Button.new()
	close_button=close
	close.text = "×"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(request_window_close)
	bar.add_child(close)
	content = VBoxContainer.new()
	column.add_child(content)
	apply_native_theme(MenuStyle.for_tree(get_tree() if is_inside_tree() else null))

func _ready() -> void:
	add_to_group("native_client_windows")
	if is_instance_valid(close_button): apply_native_theme(MenuStyle.for_tree(get_tree()))
	get_viewport().size_changed.connect(_clamp)
	call_deferred("_clamp")

func _window_appearance() -> Dictionary:
	if not layout_key in Appearance.WINDOW_KEYS or not is_inside_tree():
		return {}
	return get_tree().get_meta(Appearance.META, {})

func apply_native_theme(value: Theme) -> void:
	var appearance := _window_appearance()
	if not appearance.is_empty():
		value = Appearance.theme(value, appearance)
		set_meta(Appearance.DELAY_META, int(appearance.tooltip_delay))
	elif has_meta(Appearance.DELAY_META):
		remove_meta(Appearance.DELAY_META)
	pending_native_theme=null;pending_native_theme_source=0
	if visibility_changed.is_connected(_apply_pending_native_theme):visibility_changed.disconnect(_apply_pending_native_theme)
	# Authored source skins may replace the prototype panel/close controls.
	# Keep those exact overrides; flexible windows inherit the shared theme.
	var authored:=has_theme_stylebox_override("panel") and get_theme_stylebox("panel") is StyleBoxEmpty
	if authored:
		theme=value
	else:
		MenuBuilder.apply_window(self,value,(close_button as Button) if is_instance_valid(close_button) and close_button.get_parent()==title_bar else null)

func stage_native_theme(value: Theme,source_id: int) -> bool:
	if is_visible_in_tree():apply_native_theme(value);return false
	pending_native_theme=value;pending_native_theme_source=source_id
	if not visibility_changed.is_connected(_apply_pending_native_theme):visibility_changed.connect(_apply_pending_native_theme)
	return true

func discard_pending_native_theme(source_id: int) -> void:
	if pending_native_theme_source!=source_id:return
	pending_native_theme=null;pending_native_theme_source=0
	if visibility_changed.is_connected(_apply_pending_native_theme):visibility_changed.disconnect(_apply_pending_native_theme)

func _apply_pending_native_theme() -> void:
	if pending_native_theme==null or not is_visible_in_tree():return
	apply_native_theme(pending_native_theme)

func _title_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		dragging = event.pressed and not stock_window_position and not _stock_window_drag_locked
		if event.pressed: move_to_front()
		if dragging:
			drag_offset = event.global_position - global_position

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and dragging:
		global_position = event.position - drag_offset
		_clamp()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed and dragging:
		dragging = false
		_save()

func hud_layout_position() -> Vector2:
	return _hud_layout_ratio if hud_layout_active and not dragging else _hud_position_ratio(manual_window_position())

func default_hud_layout_position() -> Vector2:
	return _hud_position_ratio(_hud_layout_default)

func set_hud_layout_position(value: Variant) -> void:
	if value is Vector2 and value.is_finite():
		if not hud_layout_active: _hud_layout_baseline = manual_window_position()
		hud_layout_active = true
		_hud_layout_ratio = value.clamp(Vector2.ZERO, Vector2.ONE)
	elif hud_layout_active:
		hud_layout_active = false
		if stock_window_position: _manual_window_position = _hud_layout_baseline
		else: position = _hud_layout_baseline
	else: return
	dragging = false
	_clamp()

func _hud_position_bounds() -> Rect2:
	var viewport := get_viewport_rect()
	var parent_canvas := get_parent() as CanvasItem
	if is_instance_valid(parent_canvas):
		var inverse := parent_canvas.get_global_transform_with_canvas().affine_inverse()
		var lo := inverse * viewport.position
		var hi := inverse * viewport.end
		viewport = Rect2(lo, hi - lo).abs()
	return Rect2(viewport.position, (viewport.size - size.max(visual_extent)).max(Vector2.ZERO))

func _hud_position_ratio(value: Vector2) -> Vector2:
	var bounds := _hud_position_bounds()
	var offset := (value - bounds.position).clamp(Vector2.ZERO, bounds.size)
	return Vector2(offset.x / bounds.size.x if bounds.size.x > 0.0 else 0.0, offset.y / bounds.size.y if bounds.size.y > 0.0 else 0.0)

func _clamp() -> void:
	if hud_layout_active:
		var bounds := _hud_position_bounds()
		if stock_window_position:
			_manual_window_position = bounds.position + bounds.size * _hud_layout_ratio
		elif dragging:
			position = position.clamp(bounds.position, bounds.end)
		else:
			position = bounds.position + bounds.size * _hud_layout_ratio
		return
	position = position.clamp(Vector2.ZERO, (get_viewport_rect().size - size.max(visual_extent)).max(Vector2.ZERO))

func request_window_close() -> void:
	close_requested.emit()
	if close_hides: hide()

func manual_window_position() -> Vector2:
	return _manual_window_position if stock_window_position else position

func set_stock_window_drag_locked(value: bool) -> void:
	_stock_window_drag_locked = value
	if value: dragging = false

func apply_stock_window_position(value: Vector2) -> void:
	if not stock_window_position:
		_manual_window_position = position
		stock_window_position = true
		dragging = false
	if position != value: position = value

func restore_manual_window_position() -> void:
	if not stock_window_position: return
	stock_window_position = false
	dragging = false
	position = _manual_window_position
	_clamp()

func _save() -> void:
	if stock_window_position or _stock_window_drag_locked or (not hud_layout_active and settings_path.is_empty()):
		return
	var appearance := _window_appearance()
	var snap := int(appearance.get("snap", 0))
	if snap > 0:
		position = Appearance.snap(position, snap)
	if hud_layout_active:
		_hud_layout_ratio = _hud_position_ratio(position)
		_clamp()
		return
	if snap > 0: _clamp()
	var config := ConfigFile.new()
	config.load(settings_path)
	config.set_value("positions", layout_key, position)
	config.save(settings_path)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and dragging:
		dragging = false
		_save()
