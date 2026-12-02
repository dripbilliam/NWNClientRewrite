extends Node
const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const DOUBLE_CLICK_MS := 350
const DOUBLE_CLICK_PIXELS := 2

var registry
var camera: Camera3D
var hud
var hovered := -1
var selected := -1
var tab := false
var pending_button := 0
var since_pick := 0.0
var request_smoke := false
var smoke_result: Dictionary = {}
var smoke_locked := false
var camera_controller
var action: Callable
var extra_pointer_block: Callable
var context_action: Callable
var cursor_action: Callable
var hover_presentation: Callable
var left_click_exclusion: Callable
var pending_point := Vector2.ZERO
var pending_shift := false
var pending_ctrl := false
var last_ctrl_state := -1
var pending_double_click := false
var previous_left_ms := -1
var previous_left_pixel := Vector2i.ZERO
var last_hit: Dictionary = {}
var key_bindings
var highlight_key:=0
var _held_tab_targets: Array=[]
var _held_tab_hover:=-1
var _tab_sweep_pending:=false
var _stock_tab_labels:=false
var _stock_tab_cadence:=false
func set_key_bindings(value) -> void:
	if is_instance_valid(key_bindings):
		if key_bindings.changed.is_connected(clear_binding_keys): key_bindings.changed.disconnect(clear_binding_keys)
		if key_bindings.capture_changed.is_connected(binding_capture): key_bindings.capture_changed.disconnect(binding_capture)
		if key_bindings.highlight_changed.is_connected(highlight_changed): key_bindings.highlight_changed.disconnect(highlight_changed)
		if key_bindings.highlight_refresh_requested.is_connected(request_tab_refresh): key_bindings.highlight_refresh_requested.disconnect(request_tab_refresh)
	key_bindings=value
	if is_instance_valid(key_bindings):
		key_bindings.changed.connect(clear_binding_keys); key_bindings.capture_changed.connect(binding_capture); key_bindings.highlight_changed.connect(highlight_changed)
		key_bindings.highlight_refresh_requested.connect(request_tab_refresh)
	clear_binding_keys()
	if is_instance_valid(key_bindings): highlight_changed(key_bindings.highlighted)
func highlight_changed(enabled: bool) -> void:
	if tab==enabled:return
	tab=enabled
	_tab_sweep_pending=enabled
	if not enabled:
		_held_tab_targets=[]
		_held_tab_hover=-1
	if FrameProfile.enabled and is_instance_valid(registry) and registry.has_method("note_highlight_edge"):
		registry.note_highlight_edge(tab)
func request_tab_refresh() -> void:
	_tab_sweep_pending=tab
func clear_binding_keys() -> void: highlight_changed(false); highlight_key=0
func binding_capture(active: bool) -> void:
	if active: clear_binding_keys()

func configure(value, view: Camera3D, interface) -> void:
	registry = value
	camera = view
	if registry.has_method("configure_highlights"):registry.configure_highlights(view)
	hud = interface
	_stock_tab_cadence=registry.has_method("mark_tab_hover")
	_stock_tab_labels=hud.has_method("labels_with_tab_sweep")
	get_viewport().gui_focus_changed.connect(text_focus_changed)

func text_focus_changed(control: Control) -> void:
	if control is LineEdit or control is TextEdit: clear_binding_keys()

func _input(event: InputEvent) -> void:
	if event is InputEventKey and (event.keycode == KEY_CTRL or event.physical_keycode == KEY_CTRL):
		# Both original Ctrl actions write the same modal slot. Use each
		# edge, including release while the other Ctrl key is still held.
		last_ctrl_state = int(event.pressed)
	# GUI text controls may consume key-up before _unhandled_input. Observe
	# release without taking the event, so holding Tab cannot leave plates on
	# after entering chat, editing a field or moving focus between controls.
	if event is InputEventKey and not event.pressed:
		if not is_instance_valid(key_bindings) and event.keycode==KEY_TAB: clear_binding_keys()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		if not is_instance_valid(key_bindings) and event.keycode == KEY_TAB and not event.echo:
			highlight_changed(event.pressed)
			get_viewport().set_input_as_handled()
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		pending_button = event.button_index
		pending_point = event.position
		if pending_button == MOUSE_BUTTON_LEFT:
			pending_shift = event.shift_pressed
			pending_ctrl = event.ctrl_pressed if last_ctrl_state < 0 else last_ctrl_state != 0
			var pixel := Vector2i(get_viewport().get_final_transform() * event.position)
			pending_double_click = note_left_press(pixel, Time.get_ticks_msec())
		since_pick = 1.0

func note_left_press(pixel: Vector2i, pressed_ms: int) -> bool:
	# Stock CExoInput 0x140170277 marks the second press and consumes the pair.
	var displacement := (pixel - previous_left_pixel).abs()
	if previous_left_ms >= 0 and pressed_ms - previous_left_ms <= DOUBLE_CLICK_MS and maxi(displacement.x, displacement.y) <= DOUBLE_CLICK_PIXELS:
		previous_left_ms = -1
		return true
	previous_left_ms = pressed_ms
	previous_left_pixel = pixel
	return false

func _physics_process(delta: float) -> void:
	var phase_began:=FrameProfile.begin()
	_pointer_step(delta)
	FrameProfile.finish("physics_pointer",phase_began)
func _pointer_step(delta: float) -> void:
	if registry == null:
		return
	if request_smoke and smoke_result.is_empty():
		_run_smoke()
	if smoke_locked:
		return
	since_pick += delta
	var point := pending_point if pending_button else get_viewport().get_mouse_position()
	var blocked: bool = hud.blocks_pointer(point) or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if extra_pointer_block.is_valid():
		blocked = blocked or extra_pointer_block.call(point)
	if blocked:
		hovered = -1
		pending_button = 0
		last_hit.clear()
	elif since_pick >= 0.05:
		since_pick = 0.0
		var excluded: int = left_click_exclusion.call(pending_ctrl) if pending_button == MOUSE_BUTTON_LEFT and left_click_exclusion.is_valid() else -1
		var hit: Dictionary = registry.pick(camera, point, excluded) if excluded >= 0 else registry.pick(camera, point)
		last_hit = hit
		hovered = int(hit.get("id", -1))
		if not registry.entities.get(hovered, {}).get("eligible", false):
			hovered = -1
		if pending_button != 0:
			if pending_button == MOUSE_BUTTON_LEFT and action.is_valid() and not hit.is_empty():
				action.call(hit.merged({"shift_pressed":pending_shift,"ctrl_pressed":pending_ctrl,"double_click":pending_double_click},true))
			selected = hovered
			hud.current_id = selected
			if pending_button == MOUSE_BUTTON_RIGHT:
				if context_action.is_valid() and not hit.is_empty():
					context_action.call(hit, pending_point)
				else:
					hud.inspect_entity(selected)
			pending_button = 0
	elif hovered >= 0 and not registry.entities.has(hovered):
		# A received retirement can invalidate the cached hit between picks.
		hovered = -1
		last_hit.clear()
	var selection_hover:=hovered
	if hover_presentation.is_valid():
		var presentation: Variant=hover_presentation.call(last_hit,blocked)
		if presentation is Dictionary and presentation.get("suppress_hover",false):selection_hover=-1
	var target_began:=FrameProfile.begin()
	var stock_cadence:=_stock_tab_cadence and is_instance_valid(key_bindings)
	var tab_sweep:=false
	var ids: Array
	if stock_cadence and tab:
		# Original 0x1406ef7d0 enters the area Tab walker on key edges;
		# 0x1406f172c refreshes the held set after strictly over 100 ms.
		# Hover still publishes independently between those area sweeps.
		tab_sweep=_tab_sweep_pending
		if tab_sweep:
			_tab_sweep_pending=false
			_held_tab_targets=registry.tab_eligible_ids() if registry.has_method("tab_eligible_ids") else registry.eligible_ids()
			registry.mark(_held_tab_targets,selection_hover,true)
		elif selection_hover!=_held_tab_hover:
			registry.mark_tab_hover(selection_hover)
		_held_tab_hover=selection_hover
		ids=_held_tab_targets
	else:
		ids=registry.eligible_ids() if tab else ([selection_hover] if selection_hover >= 0 else [])
		registry.mark(ids,selection_hover,tab)
	FrameProfile.finish("pointer_highlight_targets",target_began)
	if FrameProfile.enabled:FrameProfile.count("count_tab_area_sweeps",int(tab_sweep))
	var labels_began:=FrameProfile.begin()
	if stock_cadence and _stock_tab_labels:
		hud.labels_with_tab_sweep(ids,selection_hover,tab,tab_sweep)
	else:
		hud.labels(ids,selection_hover)
	FrameProfile.finish("pointer_highlight_labels",labels_began)
	if cursor_action.is_valid():
		cursor_action.call(last_hit, blocked)
	else:
		Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if hovered >= 0 else Input.CURSOR_ARROW)

func _run_smoke() -> void:
	var id := -1
	for candidate in registry.eligible_ids():
		var center: Vector3 = registry.bounds[candidate].get_center()
		if camera.is_position_behind(center):
			continue
		var point := camera.unproject_position(center)
		if not get_viewport().get_visible_rect().has_point(point):
			continue
		var hit: Dictionary = registry.pick(camera, point)
		if hit.get("id", -1) == candidate:
			id = candidate
			break
	var home := camera.global_transform
	camera_controller.orbit(Vector2(35, 12))
	camera_controller.pan(Vector2(1, 1), 0.1)
	camera_controller.zoom(0.9)
	camera_controller.reset()
	hud.toggle_panel("help")
	hud.toggle_panel("objects")
	hud.inspect_entity(id)
	registry.mark([id])
	hud.labels([id])
	smoke_result = {"picked_object": id, "camera_reset": camera.global_transform.is_equal_approx(home), "multiple_menus": hud.panels.help.visible and hud.panels.objects.visible and hud.panels.details.visible, "outside_menu_input": not hud.blocks_pointer(Vector2(get_viewport().size) - Vector2(1, 1)), "particle_materials": registry.stats.particle_materials}
	smoke_result["passed"] = id >= 0 and smoke_result.camera_reset and smoke_result.multiple_menus and smoke_result.outside_menu_input and registry.stats.particle_errors == 0 and registry.stats.missing_bindings == 0
	smoke_locked = true

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		clear_binding_keys()
		last_ctrl_state = -1
		hovered = -1
		pending_button = 0
		previous_left_ms = -1
