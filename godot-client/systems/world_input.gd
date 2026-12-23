extends Node

# One publication from the gameplay picker, before any caption filtering.
# A held Tab list is reused between sweeps. Hover can change independently.
signal feedback_targets(ids: Array, hover: int, tab_held: bool, tab_sweep: bool)

const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const DOUBLE_CLICK_MS := 350
const DOUBLE_CLICK_PIXELS := 2

var registry
var camera: Camera3D
var hud
var hovered := -1
# The world-facing target after the hover presenter has applied suppression.
var presented_hover := -1
var selected := -1
var tab := false
var pending_button := 0
var since_pick := 0.0
var action: Callable
var extra_pointer_block: Callable
var context_action: Callable
var cursor_action: Callable
var alloy_mouse
var _pending_mouse_id := 0
var _pending_target_serial := 0
var _pending_action_camera := false
var alloy_free_lost: Callable
var mouse_hide: Callable
var hover_presentation: Callable
var left_click_exclusion: Callable
var ground_miss: Callable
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
var _stock_tab_cadence:=false
var _alloy_feedback := Callable()
var _plate_hover_retired := false

func _clear_pointer_state() -> void:
	pending_button = 0
	previous_left_ms = -1
	since_pick = 1.0
	hovered = -1
	presented_hover = -1
	last_hit = {}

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
func clear_binding_keys() -> void:
	highlight_changed(false)
	highlight_key=0
func binding_capture(active: bool) -> void:
	if active:
		clear_binding_keys()

func configure(value, view: Camera3D, interface, alloy_feedback := Callable()) -> void:
	registry = value
	camera = view
	if registry.has_method("configure_highlights"):registry.configure_highlights(view)
	hud = interface
	_stock_tab_cadence=registry.has_method("mark_tab_hover")
	_alloy_feedback = alloy_feedback
	get_viewport().gui_focus_changed.connect(text_focus_changed)

static func _editing_text(control: Control) -> bool:
	return control is LineEdit or control is TextEdit or (is_instance_valid(control) and control.get_meta(&"alloy_edit", false))

func text_focus_changed(control: Control) -> void:
	if _editing_text(control):
		clear_binding_keys()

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
		_queue_pointer_press(event, event.position)

func _queue_pointer_press(event: InputEventMouseButton, point: Vector2) -> void:
	pending_button = event.button_index
	pending_point = point
	if alloy_mouse != null:
		_pending_mouse_id = alloy_mouse.get_instance_id()
		_pending_target_serial = alloy_mouse.target_serial
		_pending_action_camera = alloy_mouse.action
	if pending_button == MOUSE_BUTTON_LEFT:
		pending_shift = event.shift_pressed
		pending_ctrl = event.ctrl_pressed if last_ctrl_state < 0 else last_ctrl_state != 0
		var pixel := Vector2i(get_viewport().get_final_transform() * point)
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
func _pointer_surface_blocked(point: Vector2) -> bool:
	return extra_pointer_block.is_valid() and extra_pointer_block.call(point)

func _pointer_step(delta: float) -> void:
	if registry == null:
		return
	_pointer_at(delta, pending_point if pending_button else _pointer_point())

func _pointer_point() -> Vector2:
	if alloy_mouse != null and alloy_mouse.action: return alloy_mouse.point
	return get_viewport().get_mouse_position()

func _pointer_blocked(point: Vector2) -> bool:
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	return (captured and (alloy_mouse == null or not alloy_mouse.action)) or _pointer_surface_blocked(point)

func _alloy_pick(point: Vector2, excluded: int) -> Dictionary:
	var segment: PackedVector3Array = registry.alloy_segment(camera, point)
	# An unpresented camera cannot resolve a click or deselect a target.
	if segment.is_empty(): return {}
	var hit: Dictionary = registry.pick_from_segment(segment, excluded)
	if mouse_hide.is_valid() and int(hit.get("id", -1)) >= 0 and mouse_hide.call(int(hit.id)):
		hit = {}
	if registry.alloy_ground_pending: return {}
	return {"hit":hit, "segment":segment}

# A target activation samples the current pointer without taking a queued
# physical press. Only a completed pick can report a miss to the target owner.
func alloy_target_click() -> Dictionary:
	if not is_inside_tree() or not can_process() or not is_instance_valid(registry) \
			or registry.get("alloy_pointer_bound") != true: return {}
	var point := _pointer_point()
	if _pointer_blocked(point): return {}
	var ctrl := Input.is_key_pressed(KEY_CTRL) if last_ctrl_state < 0 else last_ctrl_state != 0
	var excluded: int = left_click_exclusion.call(ctrl) if left_click_exclusion.is_valid() else -1
	var picked := _alloy_pick(point, excluded)
	return {} if picked.is_empty() else {"hit":picked.hit}

func retire_plate_hover(id: int) -> void:
	if id == hovered:
		_plate_hover_retired = true
		presented_hover = -1

func _pointer_at(delta: float, point: Vector2) -> void:
	# CX can resolve a prompt between the window press and this physics tick.
	# Never dispatch that press to another prompt or as an ordinary world click.
	if pending_button != 0 and _pending_mouse_id != 0 and (alloy_mouse == null \
			or alloy_mouse.get_instance_id() != _pending_mouse_id or alloy_mouse.action != _pending_action_camera \
			or (pending_button == MOUSE_BUTTON_LEFT and alloy_mouse.target_serial != _pending_target_serial)):
		if pending_button == MOUSE_BUTTON_LEFT: previous_left_ms = -1
		pending_button = 0
		point = _pointer_point()
	since_pick += delta
	var blocked := _pointer_blocked(point)
	if blocked:
		hovered = -1
		pending_button = 0
		last_hit.clear()
	elif since_pick >= 0.05:
		since_pick = 0.0
		var excluded: int = left_click_exclusion.call(pending_ctrl) if pending_button == MOUSE_BUTTON_LEFT and left_click_exclusion.is_valid() else -1
		var picked := _alloy_pick(point, excluded)
		if picked.is_empty():
			pending_button = 0
			return
		var segment: PackedVector3Array = picked.segment
		var hit: Dictionary = picked.hit
		last_hit = hit
		_plate_hover_retired = false
		hovered = int(hit.get("id", -1))
		if not registry.entities.get(hovered, {}).get("eligible", false):
			hovered = -1
		if pending_button != 0:
			if pending_button == MOUSE_BUTTON_LEFT and action.is_valid():
				# A miss can supply a movement destination, never a hover, spell or
				# context target. Keep the original pick for all other consumers.
				var click := hit
				if hit.is_empty() and ground_miss.is_valid():
					click = ground_miss.call(point, registry.gameplay_segment(segment))
				if not click.is_empty():
					action.call(click.merged({"shift_pressed":pending_shift,"ctrl_pressed":pending_ctrl,"double_click":pending_double_click},true))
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
	presented_hover = -1 if _plate_hover_retired else selection_hover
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
	if not _alloy_feedback.is_null():
		# A reused number cannot inherit the previous occupant's cached pick.
		# The other observers retain the original gameplay hover and cadence.
		_alloy_feedback.call(ids, presented_hover, tab, tab_sweep)
	feedback_targets.emit(ids,selection_hover,tab,tab_sweep)
	FrameProfile.finish("pointer_highlight_labels",labels_began)
	if cursor_action.is_valid():
		cursor_action.call(last_hit, blocked)
	else:
		Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if hovered >= 0 else Input.CURSOR_ARROW)

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT] \
			and alloy_free_lost.is_valid() and not is_queued_for_deletion():
		alloy_free_lost.call()
	if what == NOTIFICATION_DISABLED:
		presented_hover = -1
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		clear_binding_keys()
		last_ctrl_state = -1
		hovered = -1
		presented_hover = -1
		pending_button = 0
		previous_left_ms = -1
