extends Node

# One publication from the gameplay picker, before any caption filtering.
# A held Tab list is reused between sweeps. Hover can change independently.
signal feedback_targets(ids: Array, hover: int, tab_held: bool, tab_sweep: bool)

const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const DOUBLE_CLICK_MS := 350
const DOUBLE_CLICK_PIXELS := 2
const NearbyInteraction = preload("res://systems/native_data/nearby_interaction.gd")
const NearbyOptions = preload("res://systems/native_data/nearby_interaction_options.gd")
const NearbyKeyBindings = preload("res://systems/native_key_bindings.gd")
const NEARBY_USE = 1
const NEARBY_CYCLE = 2
const DetachedCamera = preload("res://systems/detached_camera.gd")
const DetachedControls = preload("res://systems/detached_camera_panel.gd")
const TargetSelection = preload("res://systems/native_data/target_selection.gd")
const TargetFrame = preload("res://systems/native_data/target_selection_frame.gd")

var _detached_camera: RefCounted
var _detached_camera_enabled := false
var _detached_camera_context_query: Callable
var _detached_camera_changed: Callable
var _detached_camera_previous_mouse := Input.MOUSE_MODE_VISIBLE
var _detached_hud_changed: Callable
var _detached_hud_hidden := false
var _detached_controls_layer: CanvasLayer
var _detached_controls_surface: Control
var _detached_controls: DetachedControls
var _detached_capture_hidden := false

var _nearby: RefCounted
var _nearby_use: Dictionary
var _nearby_cycle: Dictionary
var _nearby_radius := 4.0
var _nearby_priority: Array = []
var _nearby_feedback_enabled := true
var _nearby_context_query: Callable
var _nearby_source_query: Callable
var _nearby_feedback: Callable
var _nearby_requests: Array[Dictionary] = []
var _nearby_selected: Dictionary = {}
var _nearby_sequence := 0
var _nearby_pending: Dictionary = {}
var _nearby_status: Label
var _nearby_status_timer: Timer
var _target_selection: TargetSelection
var _target_frame: TargetFrame
var _target_frame_parent: Control
var _target_frame_art
var _target_frame_text
var _target_frame_layout := ""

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
var request_smoke := false
var smoke_result: Dictionary = {}
var smoke_locked := false
var camera_controller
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
var _stock_tab_labels:=false
var _alloy_feedback := Callable()
var _plate_hover_retired := false
func configure_detached_camera(context: Callable, on_active_changed: Callable = Callable(),
		on_hud_changed: Callable = Callable()) -> void:
	stop_detached_camera()
	_detached_camera_context_query = context
	_detached_camera_changed = on_active_changed
	_detached_hud_changed = on_hud_changed

func set_detached_camera_enabled(enabled: bool) -> void:
	_detached_camera_enabled = enabled
	if not enabled: stop_detached_camera()

func is_detached_camera_active() -> bool:
	return _detached_camera != null and _detached_camera.active

func _detached_context() -> Dictionary:
	if not is_inside_tree() or not can_process() or not get_window().has_focus(): return {}
	if not is_instance_valid(camera_controller) or not _detached_camera_context_query.is_valid(): return {}
	if is_instance_valid(key_bindings) and key_bindings.blocked(): return {}
	var focus := get_viewport().gui_get_focus_owner()
	if _editing_text(focus) or get_viewport().gui_is_dragging(): return {}
	var radius: float = camera_controller.detached_view_range()
	if radius <= 0.0: return {}
	var context: Dictionary = _detached_camera_context_query.call()
	if not context.get("scope") is Array or context.scope.is_empty() or not context.get("anchor") is Vector3 or not context.anchor.is_finite(): return {}
	return {"scope":context.scope,"anchor":context.anchor,"radius":radius}

func _start_detached_camera() -> bool:
	var context := _detached_context()
	if context.is_empty(): return false
	var mode := _detached_mouse_mode()
	if mode not in [Input.MOUSE_MODE_VISIBLE, Input.MOUSE_MODE_CONFINED]: return false
	_set_detached_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if _detached_mouse_mode() != Input.MOUSE_MODE_CAPTURED: return false
	if not camera_controller.begin_detached_view():
		_set_detached_mouse_mode(mode)
		return false
	_detached_camera_previous_mouse = mode
	# Retire held movement while the input owner can still resolve the actor.
	if _detached_camera_changed.is_valid(): _detached_camera_changed.call(true)
	if _detached_camera == null: _detached_camera = DetachedCamera.new()
	_detached_camera.start(context.scope)
	_detached_camera.move(camera, 0.0, context.anchor, context.radius)
	var subject: Vector3 = context.anchor + Vector3.UP * 1.25
	var subject_depth := -camera.global_basis.z.dot(subject - camera.global_position)
	_detached_camera.set_focus_distance(subject_depth if subject_depth > 0.0 else camera.global_position.distance_to(subject))
	if is_instance_valid(key_bindings): key_bindings.clear_highlight()
	clear_binding_keys()
	_clear_pointer_state()
	return true

func stop_detached_camera() -> void:
	if not is_detached_camera_active(): return
	var expected_mode := Input.MOUSE_MODE_VISIBLE if _detached_controls_open() else Input.MOUSE_MODE_CAPTURED
	_detached_camera.stop(camera)
	if is_instance_valid(camera_controller): camera_controller.end_detached_view()
	if _detached_mouse_mode() == expected_mode:
		_set_detached_mouse_mode(_detached_camera_previous_mouse)
	_set_detached_hud_hidden(false)
	if is_instance_valid(_detached_controls_layer):
		_detached_controls_layer.hide()
		_detached_controls_layer.queue_free()
		_detached_controls_layer = null
		_detached_controls_surface = null
		_detached_controls = null
	_clear_pointer_state()
	if _detached_camera_changed.is_valid(): _detached_camera_changed.call(false)

func detached_focus_enabled() -> bool:
	return is_detached_camera_active() and _detached_camera.focus_enabled()

func set_detached_controls_capture_hidden(hidden: bool) -> void:
	_detached_capture_hidden = hidden
	if is_instance_valid(_detached_controls_layer): _detached_controls_layer.visible = not hidden

func _detached_controls_open() -> bool:
	return is_instance_valid(_detached_controls_surface) and _detached_controls_surface.visible

func _detached_depth_available() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus" \
		and RenderingServer.get_rendering_device() != null and not camera.attributes is CameraAttributesPhysical

func _create_detached_controls() -> void:
	_detached_controls_layer = CanvasLayer.new()
	_detached_controls_layer.layer = 101
	_detached_controls_layer.visible = not _detached_capture_hidden
	add_child(_detached_controls_layer)
	_detached_controls_surface = Control.new()
	_detached_controls_surface.mouse_filter = Control.MOUSE_FILTER_STOP
	_detached_controls_surface.mouse_force_pass_scroll_events = false
	_detached_controls_layer.add_child(_detached_controls_surface)
	_detached_controls_surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_detached_controls = DetachedControls.new()
	_detached_controls_surface.add_child(_detached_controls)
	_detached_controls.setup(DetachedCamera.FovProjection.MIN_DEGREES, DetachedCamera.FovProjection.MAX_DEGREES)
	_detached_controls.fov_changed.connect(_set_detached_fov)
	_detached_controls.hud_hidden_changed.connect(_set_detached_hud_hidden)
	_detached_controls.focus_requested.connect(_aim_detached_camera)
	_detached_controls.nudge_requested.connect(_nudge_detached_camera)
	_detached_controls.resume_requested.connect(_set_detached_controls_open.bind(false))
	_detached_controls.depth_enabled_changed.connect(_set_detached_focus_enabled)
	_detached_controls.focus_distance_changed.connect(_set_detached_focus_distance)
	_detached_controls.show()

func _set_detached_controls_open(open: bool) -> void:
	if not is_detached_camera_active() or _validate_detached_camera().is_empty(): return
	if open == _detached_controls_open(): return
	_detached_camera.held.clear()
	var mode := Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED
	_set_detached_mouse_mode(mode)
	if _detached_mouse_mode() != mode:
		stop_detached_camera()
		return
	if not is_instance_valid(_detached_controls): _create_detached_controls()
	_detached_controls_surface.visible = open
	if open:
		_detached_controls.set_fov(camera.fov)
		_detached_controls.set_hud_hidden(_detached_hud_hidden)
		_detached_controls.set_depth_controls_available(_detached_depth_available())
		_detached_controls.set_depth_enabled(_detached_camera.focus_enabled())
		_detached_controls.set_focus_distance(_detached_camera.focus_distance)

func _set_detached_hud_hidden(hidden: bool) -> void:
	if hidden == _detached_hud_hidden: return
	_detached_hud_hidden = hidden
	if is_instance_valid(_detached_controls): _detached_controls.set_hud_hidden(hidden)
	if _detached_hud_changed.is_valid(): _detached_hud_changed.call(hidden)

func _set_detached_fov(value: float) -> void:
	if not _validate_detached_camera().is_empty(): DetachedCamera.FovProjection.apply(camera, value)

func _aim_detached_camera() -> void:
	var context := _validate_detached_camera()
	if context.is_empty(): return
	var before := camera.global_basis
	_detached_camera.aim_at(camera, context.anchor + Vector3.UP * 1.25)
	if camera.global_basis != before: camera_controller.notify_camera_cut()
	_detached_controls.set_focus_distance(_detached_camera.focus_distance)

func _nudge_detached_camera(direction: Vector3, distance: float) -> void:
	var context := _validate_detached_camera()
	if not context.is_empty(): _detached_camera.nudge(camera, direction, distance, context.anchor, context.radius)

func _set_detached_focus_enabled(enabled: bool) -> void:
	if not _validate_detached_camera().is_empty() and _detached_depth_available():
		_detached_camera.set_focus_enabled(camera, enabled)

func _set_detached_focus_distance(distance: float) -> void:
	if not _validate_detached_camera().is_empty(): _detached_camera.set_focus_distance(distance)

func _validate_detached_camera() -> Dictionary:
	if not is_detached_camera_active(): return {}
	var context := _detached_context()
	var expected_mode := Input.MOUSE_MODE_VISIBLE if _detached_controls_open() else Input.MOUSE_MODE_CAPTURED
	if context.is_empty() or _detached_camera.scope != context.scope or _detached_mouse_mode() != expected_mode:
		stop_detached_camera()
		return {}
	return context

func _detached_camera_input(event: InputEvent) -> bool:
	if event is InputEventKey:
		var code := NearbyKeyBindings.physical(event)
		if code == KEY_F12 and event.ctrl_pressed and event.alt_pressed and not event.shift_pressed and not event.meta_pressed:
			if event.echo: return true
			if event.pressed:
				if is_detached_camera_active(): stop_detached_camera()
				else: return _start_detached_camera()
			return true
		if not is_detached_camera_active(): return false
		if code == KEY_ESCAPE:
			if event.pressed and not event.echo: stop_detached_camera()
			return true
		if is_instance_valid(key_bindings) and key_bindings.action_matches(94, event): return false
		if _validate_detached_camera().is_empty(): return true
		var hud_key: bool = key_bindings.action_matches(61, event) if is_instance_valid(key_bindings) else code == KEY_H
		if hud_key:
			if event.pressed and not event.echo: _set_detached_hud_hidden(not _detached_hud_hidden)
			return true
		if code == KEY_TAB and not event.ctrl_pressed and not event.alt_pressed and not event.meta_pressed:
			if event.pressed and not event.echo: _set_detached_controls_open(not _detached_controls_open())
			return true
		if not _detached_controls_open(): _detached_camera.motion_key(event, code, camera)
		return true
	if not is_detached_camera_active() or not (event is InputEventMouseMotion or event is InputEventMouseButton): return false
	if _validate_detached_camera().is_empty(): return true
	if _detached_controls_open(): return _detached_capture_hidden
	if event is InputEventMouseMotion:
		var motion: Vector2 = event.screen_relative
		if motion == Vector2.ZERO: motion = get_viewport().get_stretch_transform().basis_xform(event.relative)
		_detached_camera.look(camera, motion)
	elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_detached_camera.adjust_speed(event.factor if event.button_index == MOUSE_BUTTON_WHEEL_UP else -event.factor)
	return true

func _clear_pointer_state() -> void:
	pending_button = 0
	previous_left_ms = -1
	since_pick = 1.0
	hovered = -1
	presented_hover = -1
	last_hit = {}

func _detached_mouse_mode() -> Input.MouseMode:
	return Input.mouse_mode

func _set_detached_mouse_mode(mode: Input.MouseMode) -> void:
	Input.mouse_mode = mode

func configure_target_selection(context_query: Callable, source_query: Callable, parent: Control, art, text, layout_path: String, sight_query: Callable = Callable()) -> void:
	if _target_selection == null: _target_selection = TargetSelection.new()
	_target_selection.configure(registry, context_query, source_query, sight_query)
	_target_frame_parent = parent
	_target_frame_art = art
	_target_frame_text = text
	_target_frame_layout = layout_path
	_sync_target_tracking()
	_sync_target_frame()

func set_target_selection(enabled: bool, values: Dictionary) -> void:
	if _target_selection == null: return
	var clean := TargetSelection.Options.clean(values)
	clean.enabled = enabled
	if _target_selection.values == clean: return
	_target_selection.values = clean
	if not enabled: _target_selection.clear()
	if is_instance_valid(key_bindings): key_bindings.set_target_shortcut_advisory(enabled, clean)
	_bind_target_shortcut_priority()
	_sync_target_tracking()
	_sync_target_frame()

func _sync_target_tracking() -> void:
	if not is_instance_valid(camera_controller): return
	if _target_selection.values.get("enabled", false) and _target_selection.values.tracking:
		camera_controller.target_tracking_focus = _target_camera_focus
	elif camera_controller.target_tracking_focus == _target_camera_focus:
		camera_controller.target_tracking_focus = Callable()

func _target_input_allowed() -> bool:
	if not is_inside_tree() or not can_process() or smoke_locked or is_detached_camera_active():
		return false
	if is_instance_valid(key_bindings) and key_bindings.blocked(): return false
	if get_viewport().gui_is_dragging(): return false
	var focus := get_viewport().gui_get_focus_owner()
	return not _editing_text(focus)

func _target_shortcut_command(event: InputEvent) -> String:
	if _target_selection == null or not _target_selection.values.get("enabled", false): return ""
	var command := _target_selection.command(event)
	return command if not command.is_empty() and _target_input_allowed() else ""

func _claims_target_key(event: InputEventKey) -> bool:
	return not _target_shortcut_command(event).is_empty() and _target_selection.context().get("input_allowed", false)

func _queue_target_shortcut(event: InputEvent) -> bool:
	var command := _target_shortcut_command(event)
	if command.is_empty(): return false
	if event is InputEventMouseButton and _pointer_surface_blocked(event.position): return false
	return _target_selection.queue(command)

func _bind_target_shortcut_priority() -> void:
	if not is_instance_valid(key_bindings): return
	if _target_selection != null and _target_selection.values.get("enabled", false):
		key_bindings.target_shortcut_claims = _claims_target_key
	elif key_bindings.target_shortcut_claims == _claims_target_key:
		key_bindings.target_shortcut_claims = Callable()

func _target_camera_focus() -> Variant:
	if _target_selection == null or not _target_input_allowed() or not _target_selection.values.get("enabled", false):
		return null
	return _target_selection.camera_focus()

func queue_target_quickcast(id: int, dispatch: Callable) -> void:
	if _target_selection != null and _target_selection.values.get("enabled", false) and _target_input_allowed():
		_target_selection.queue_quickcast(id, dispatch)

func _sync_target_frame() -> void:
	if _target_selection == null or _target_selection.current.is_empty() or not _target_selection.values.show_frame:
		if is_instance_valid(_target_frame) and _target_frame.visible: _target_frame.clear_target()
		return
	if not is_instance_valid(_target_frame):
		if not is_instance_valid(_target_frame_parent) or _target_frame_text == null: return
		_target_frame = TargetFrame.new()
		_target_frame_parent.add_child(_target_frame)
		_target_frame.setup(_target_frame_art, _target_frame_text, _target_frame_layout)
		_target_frame.close_requested.connect(_clear_target_selection)
	var current: Dictionary = _target_selection.current
	_target_frame.show_target(current.source, current.name, current.actor_id, _target_selection.locked)

func _clear_target_selection() -> void:
	if _target_selection == null: return
	_target_selection.clear()
	_sync_target_frame()

func configure_nearby_interaction(context_query: Callable, source_query: Callable, feedback: Callable = Callable()) -> void:
	_nearby_context_query = context_query
	_nearby_source_query = source_query
	_nearby_feedback = feedback
	_clear_nearby_interaction()

func set_nearby_interaction(enabled: bool, use_chord: Dictionary, cycle_chord: Dictionary, radius: float, priority: Array = [], feedback_enabled: bool = true) -> void:
	var use := NearbyOptions.clean_chord(use_chord)
	var cycle := NearbyOptions.clean_chord(cycle_chord)
	if cycle == use:
		cycle = {}
	var reach := clampf(radius, 1.0, 12.0) if is_finite(radius) else 4.0
	var order := NearbyInteraction.complete_priority(priority)
	if (_nearby != null) == enabled and _nearby_use == use and _nearby_cycle == cycle and _nearby_radius == reach and _nearby_priority == order and _nearby_feedback_enabled == feedback_enabled:
		return
	_nearby = NearbyInteraction.new() if enabled else null
	_nearby_use = use
	_nearby_cycle = cycle
	_nearby_radius = reach
	_nearby_priority = order
	_nearby_feedback_enabled = feedback_enabled
	_bind_nearby_shortcut_priority()
	_clear_nearby_interaction()

func _clear_nearby_interaction() -> void:
	_nearby_requests.clear()
	_nearby_selected.clear()
	_nearby_pending.clear()
	if is_instance_valid(_nearby_status_timer):
		_nearby_status_timer.stop()
		_nearby_status.hide()

func _nearby_context() -> Dictionary:
	if _nearby == null or not _nearby_context_query.is_valid() or not _nearby_source_query.is_valid() or not action.is_valid() or not is_instance_valid(registry):
		return {}
	if smoke_locked or is_detached_camera_active() or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return {}
	if is_instance_valid(key_bindings) and key_bindings.blocked():
		return {}
	var focus := get_viewport().gui_get_focus_owner()
	if _editing_text(focus):
		return {}
	var state: Dictionary = _nearby_context_query.call()
	if not state.get("scope") is Array or state.scope.is_empty() or not state.get("position") is Vector3 or not state.position.is_finite():
		return {}
	if int(state.get("actor_id", -1)) < 0 or int(state.get("area_id", -1)) < 0:
		return {}
	return state

func _nearby_command(event: InputEvent) -> int:
	if _nearby == null or not event.is_pressed() or event.is_echo(): return 0
	var chord := NearbyOptions.event_chord(event)
	if chord.is_empty(): return 0
	if chord == _nearby_use: return NEARBY_USE
	return NEARBY_CYCLE if chord == _nearby_cycle else 0

func _claims_nearby_key(event: InputEventKey) -> bool:
	return is_inside_tree() and can_process() and _nearby_command(event) != 0 and not _nearby_context().is_empty()

func _bind_nearby_shortcut_priority() -> void:
	if not is_instance_valid(key_bindings): return
	if _nearby != null and (not _nearby_use.is_empty() or not _nearby_cycle.is_empty()):
		key_bindings.nearby_shortcut_claims = _claims_nearby_key
	elif key_bindings.nearby_shortcut_claims == _claims_nearby_key:
		key_bindings.nearby_shortcut_claims = Callable()

func _queue_nearby_interaction(event: InputEvent) -> bool:
	var command := _nearby_command(event)
	if command == 0: return false
	if event is InputEventMouseButton and _pointer_surface_blocked(event.position):
		return false
	var state := _nearby_context()
	if state.is_empty(): return false
	_nearby_requests.append({"command": command, "scope": state.scope.duplicate()})
	return true

func _dispatch_nearby_interaction() -> void:
	var requests := _nearby_requests
	_nearby_requests = []
	for request in requests:
		_nearby_pending.clear()
		var state := _nearby_context()
		if state.is_empty() or state.scope != request.scope:
			_nearby_selected.clear()
			continue
		var results: Array[Dictionary] = _nearby.candidates(registry, state, _nearby_radius, _nearby_priority, _nearby_source_query)
		var selection := -1
		var same_scope: bool = _nearby_selected.get("scope") == state.scope
		if same_scope:
			for index in results.size():
				var candidate := results[index]
				if candidate.id == _nearby_selected.id and candidate.owner == _nearby_selected.owner:
					selection = index
					break
		if request.command == NEARBY_USE:
			_nearby_selected.clear()
			if same_scope and selection < 0:
				_show_nearby_status("That target is no longer nearby.")
				continue
		if results.is_empty():
			_show_nearby_status("No available interaction within %.1f m." % _nearby_radius)
			continue
		if request.command == NEARBY_CYCLE:
			var next := results[(selection + 1) % results.size()]
			_nearby_selected = {"scope": state.scope.duplicate(), "id": next.id, "owner": next.owner}
			_show_nearby_status(_nearby_description(next))
			continue
		var target := results[maxi(0, selection)]
		# The normal world action still owns admission, targeting and sending.
		_nearby_sequence += 1
		var request_id := _nearby_sequence
		var description := _nearby_description(target)
		_nearby_pending = {"id": request_id, "target": target.id, "scope": state.scope.duplicate(), "description": description}
		if action.call({"id": target.id, "entity": target.entity, "position": target.position, "nearby_request_id": request_id}) == true:
			_show_nearby_status("Requesting · " + description)
		else:
			_nearby_pending.clear()
			_show_nearby_status("That interaction is no longer available.")

func receive_nearby_result(message: Dictionary) -> void:
	if _nearby_pending.is_empty(): return
	var scope := [int(message.get("connection", -1)), int(message.get("generation", -1)),
		int(message.get("areaId", -1)), int(message.get("actorId", -1))]
	if int(message.get("requestId", -1)) != _nearby_pending.id or int(message.get("targetId", -1)) != _nearby_pending.target or scope != _nearby_pending.scope:
		return
	var description: String = _nearby_pending.description
	_nearby_pending.clear()
	if _nearby_context().get("scope") != scope: return
	if message.get("sent") == true:
		_show_nearby_status("Requested · " + description)
	else:
		_show_nearby_status("Could not interact · " + str(message.get("text", "Request unavailable.")))

func _nearby_description(target: Dictionary) -> String:
	var name := str(target.entity.get("name", "")).strip_edges()
	return "%s %s · %.1f m" % [NearbyInteraction.LABELS[target.category], name if not name.is_empty() else "target", sqrt(float(target.distance))]

func _show_nearby_status(message: String) -> void:
	if not _nearby_feedback_enabled:
		return
	if _nearby_feedback.is_valid():
		_nearby_feedback.call(message)
		return
	if not is_instance_valid(_nearby_status):
		var layer := CanvasLayer.new()
		layer.layer = 18
		add_child(layer)
		_nearby_status = Label.new()
		_nearby_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_nearby_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_nearby_status.clip_text = true
		_nearby_status.add_theme_color_override("font_shadow_color", Color.BLACK)
		_nearby_status.add_theme_constant_override("shadow_offset_x", 1)
		_nearby_status.add_theme_constant_override("shadow_offset_y", 1)
		layer.add_child(_nearby_status)
		_nearby_status.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
		_nearby_status.offset_left = -260
		_nearby_status.offset_right = 260
		_nearby_status.offset_top = -120
		_nearby_status.offset_bottom = -96
		_nearby_status_timer = Timer.new()
		_nearby_status_timer.one_shot = true
		layer.add_child(_nearby_status_timer)
		_nearby_status_timer.timeout.connect(_nearby_status.hide)
	_nearby_status.text = message
	_nearby_status.show()
	_nearby_status_timer.start(2.5)

func set_key_bindings(value) -> void:
	if is_instance_valid(key_bindings):
		if _nearby != null and key_bindings.nearby_shortcut_claims == _claims_nearby_key:
			key_bindings.nearby_shortcut_claims = Callable()
		if key_bindings.target_shortcut_claims == _claims_target_key:
			key_bindings.target_shortcut_claims = Callable()
		if key_bindings.changed.is_connected(clear_binding_keys): key_bindings.changed.disconnect(clear_binding_keys)
		if key_bindings.capture_changed.is_connected(binding_capture): key_bindings.capture_changed.disconnect(binding_capture)
		if key_bindings.highlight_changed.is_connected(highlight_changed): key_bindings.highlight_changed.disconnect(highlight_changed)
		if key_bindings.highlight_refresh_requested.is_connected(request_tab_refresh): key_bindings.highlight_refresh_requested.disconnect(request_tab_refresh)
	key_bindings=value
	if is_instance_valid(key_bindings):
		key_bindings.changed.connect(clear_binding_keys); key_bindings.capture_changed.connect(binding_capture); key_bindings.highlight_changed.connect(highlight_changed)
		key_bindings.highlight_refresh_requested.connect(request_tab_refresh)
	if _nearby != null: _bind_nearby_shortcut_priority()
	_bind_target_shortcut_priority()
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
	if _nearby != null: _clear_nearby_interaction()
	if _target_selection != null:
		_target_selection.requests.clear()
		_target_selection.cast.clear()
func binding_capture(active: bool) -> void:
	if active:
		stop_detached_camera()
		clear_binding_keys()

func configure(value, view: Camera3D, interface, alloy_feedback := Callable()) -> void:
	registry = value
	camera = view
	if registry.has_method("configure_highlights"):registry.configure_highlights(view)
	if _stock_tab_labels and is_instance_valid(hud) and feedback_targets.is_connected(hud.labels_with_tab_sweep):
		feedback_targets.disconnect(hud.labels_with_tab_sweep)
	hud = interface
	_stock_tab_cadence=registry.has_method("mark_tab_hover")
	_alloy_feedback = alloy_feedback
	_stock_tab_labels=_alloy_feedback.is_null() and hud.has_method("labels_with_tab_sweep")
	if _stock_tab_labels:feedback_targets.connect(hud.labels_with_tab_sweep)
	get_viewport().gui_focus_changed.connect(text_focus_changed)

static func _editing_text(control: Control) -> bool:
	return control is LineEdit or control is TextEdit or (is_instance_valid(control) and control.get_meta(&"alloy_edit", false))

func text_focus_changed(control: Control) -> void:
	if _editing_text(control):
		stop_detached_camera()
		clear_binding_keys()

func _input(event: InputEvent) -> void:
	if _detached_camera_enabled and _detached_camera_input(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and _nearby != null and _queue_nearby_interaction(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and _queue_target_shortcut(event):
		get_viewport().set_input_as_handled()
		return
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
	if is_detached_camera_active(): return
	if event is InputEventMouseButton and ((_nearby != null and _queue_nearby_interaction(event)) or _queue_target_shortcut(event)):
		get_viewport().set_input_as_handled()
		return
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
	if is_detached_camera_active():
		var context := _validate_detached_camera()
		if not context.is_empty(): _detached_camera.move(camera, delta, context.anchor, context.radius)
		# Suppress world hover while either mouse look or the panel owns the camera.
		_pointer_step(delta)
		return
	if _nearby != null and not _nearby_requests.is_empty():
		_dispatch_nearby_interaction()
	if _target_selection != null and _target_selection.values.get("enabled", false):
		if not _target_selection.selected.is_empty() or not _target_selection.requests.is_empty():
			var previous_target: Dictionary = _target_selection.selected
			_target_selection.step()
			if is_instance_valid(camera_controller) and camera_controller._target_tracking_active \
					and not camera_controller.detached_view_active and not _target_selection.current.is_empty():
				if previous_target != _target_selection.selected: camera_controller.notify_camera_cut()
				var subject: Node3D = registry.native_owners.get(_target_selection.current.id)
				if is_instance_valid(subject): camera_controller.observe_subject_snap(subject)
			_sync_target_frame()
	var phase_began:=FrameProfile.begin()
	_pointer_step(delta)
	FrameProfile.finish("physics_pointer",phase_began)
func _pointer_surface_blocked(point: Vector2) -> bool:
	return _target_frame_blocks(point) or (is_instance_valid(hud) and hud.blocks_pointer(point)) or (extra_pointer_block.is_valid() and extra_pointer_block.call(point))

func _target_frame_blocks(point: Vector2) -> bool:
	return is_instance_valid(_target_frame) and _target_frame.is_visible_in_tree() and _target_frame.get_global_rect().has_point(point)

func _pointer_step(delta: float) -> void:
	if registry == null:
		return
	if request_smoke and smoke_result.is_empty():
		_run_smoke()
	if smoke_locked:
		return
	_pointer_at(delta, pending_point if pending_button else _pointer_point())

func _pointer_point() -> Vector2:
	if alloy_mouse != null and alloy_mouse.action: return alloy_mouse.point
	return get_viewport().get_mouse_position()

func _pointer_blocked(point: Vector2) -> bool:
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	return is_detached_camera_active() or (captured and (alloy_mouse == null or not alloy_mouse.action)) or _pointer_surface_blocked(point)

func _alloy_pick(point: Vector2, excluded: int) -> Dictionary:
	var segment: PackedVector3Array = registry.alloy_segment(camera, point)
	# An unpresented camera cannot resolve a click or deselect a target.
	if segment.is_empty(): return {}
	var hit: Dictionary = registry.pick_from_segment(segment, excluded, false)
	if mouse_hide.is_valid() and int(hit.get("id", -1)) >= 0 and mouse_hide.call(int(hit.id)):
		hit = {}
	if registry.alloy_ground_pending: return {}
	return {"hit":hit, "segment":segment}

# A target activation samples the current pointer without taking a queued
# physical press. Only a completed pick can report a miss to the target owner.
func alloy_target_click() -> Dictionary:
	if not is_inside_tree() or not can_process() or smoke_locked or not is_instance_valid(registry) \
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
		var segment := PackedVector3Array()
		var hit: Dictionary
		if registry.get("alloy_pointer_bound") == true:
			var picked := _alloy_pick(point, excluded)
			if picked.is_empty():
				pending_button = 0
				return
			segment = picked.segment
			hit = picked.hit
		else:
			hit = registry.pick(camera, point, excluded) if excluded >= 0 else registry.pick(camera, point)
		last_hit = hit
		_plate_hover_retired = false
		hovered = int(hit.get("id", -1))
		if not registry.entities.get(hovered, {}).get("eligible", false):
			hovered = -1
		if pending_button != 0:
			if pending_button == MOUSE_BUTTON_LEFT and _target_selection != null and _target_selection.values.get("enabled", false):
				_target_selection.queue("mouse", hovered)
			if pending_button == MOUSE_BUTTON_LEFT and action.is_valid():
				# A miss can supply a movement destination, never a hover, spell or
				# context target. Keep the original pick for all other consumers.
				var click := hit
				if hit.is_empty() and ground_miss.is_valid():
					click = ground_miss.call(point) if segment.is_empty() else ground_miss.call(point, registry.gameplay_segment(segment))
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
	if not _alloy_feedback.is_null() or (stock_cadence and _stock_tab_labels):
		feedback_targets.emit(ids,selection_hover,tab,tab_sweep)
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
		var extent: Variant = registry.bounds.get(candidate)
		if registry.alloy_pointer_bound and int(registry.entities[candidate].get("type", -1)) == 7:
			extent = registry.trigger_bounds(candidate)
		if not extent is AABB: continue
		var center: Vector3 = extent.get_center()
		var point := preload("res://systems/native_data/gui_projection.gd").world_point(camera,center,true)
		if not point.is_finite(): continue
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
	if _alloy_feedback.is_null(): hud.labels([id])
	smoke_result = {"picked_object": id, "camera_reset": camera.global_transform.is_equal_approx(home), "multiple_menus": hud.panels.help.visible and hud.panels.objects.visible and hud.panels.details.visible, "outside_menu_input": not hud.blocks_pointer(Vector2(get_viewport().size) - Vector2(1, 1)), "particle_materials": registry.stats.particle_materials}
	smoke_result["passed"] = id >= 0 and smoke_result.camera_reset and smoke_result.multiple_menus and smoke_result.outside_menu_input and registry.stats.particle_errors == 0 and registry.stats.missing_bindings == 0
	smoke_locked = true

func _exit_tree() -> void:
	stop_detached_camera()
	_clear_target_selection()
	if is_instance_valid(_target_frame): _target_frame.queue_free()
	if is_instance_valid(camera_controller) and camera_controller.target_tracking_focus == _target_camera_focus:
		camera_controller.target_tracking_focus = Callable()
	if is_instance_valid(key_bindings) and key_bindings.target_shortcut_claims == _claims_target_key:
		key_bindings.target_shortcut_claims = Callable()

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT] \
			and alloy_free_lost.is_valid() and not is_queued_for_deletion():
		alloy_free_lost.call()
	if what == NOTIFICATION_DISABLED:
		presented_hover = -1
		if _nearby != null: _clear_nearby_interaction()
		_clear_target_selection()
		stop_detached_camera()
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_clear_target_selection()
		stop_detached_camera()
		clear_binding_keys()
		last_ctrl_state = -1
		hovered = -1
		presented_hover = -1
		pending_button = 0
		previous_left_ms = -1
