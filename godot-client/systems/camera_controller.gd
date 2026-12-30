extends Node
signal camera_mode_toggle_requested
const DEFAULT_TURN_SPEED:=1.0
const MIN_TURN_SPEED:=1.0
const MAX_TURN_SPEED:=10.0
const DEFAULT_WHEEL_SENSITIVITY:=3.0
const MIN_WHEEL_SENSITIVITY:=1.0
const MAX_WHEEL_SENSITIVITY:=10.0
const Bounds=preload("res://systems/native_data/camera_limits.gd")
const CAMERA_ACTIONS := [37,38,39,40,41,42,56,57,58,59,60]
const HELD_CAMERA_ACTIONS := {37:KEY_HOME,38:KEY_END,39:KEY_PAGEUP,40:KEY_PAGEDOWN,41:KEY_INSERT,42:KEY_DELETE}
const FULL_CAMERA_LIMITS := {56:"minDist",57:"maxDist",58:"minPitch",59:"maxPitch"}

var camera: Camera3D
var target := Vector3.ZERO
var distance := 20.0
var yaw := 0.0
var pitch := 0.7
var dragging := false
var old_mouse_mode := Input.MOUSE_MODE_VISIBLE
var gameplay_input_blocked := false
var pointer_input_block: Callable
var alloy_mouse
var alloy_free_active: Callable
var suppress_dialog_camera: Callable
var edge_turning := false
var turn_speed := DEFAULT_TURN_SPEED:
	set(value): turn_speed = Color(value,0,0).r
var wheel_sensitivity := DEFAULT_WHEEL_SENSITIVITY:
	set(value): wheel_sensitivity = Color(value,0,0).r
var follow_state
var preferred_limits:=Bounds.DEFAULTS.duplicate()
var dialog_zoom_enabled:=true
var dialog_speaker:=-1
var pending_dialog_speaker: Variant=null
var camera_keys: Dictionary = {}
var camera_down_inside_stop := false
var view_updates := 0
var last_follow_request := Transform3D.IDENTITY
var last_follow_transform := Transform3D.IDENTITY
var follow_transform_set := false
var follow_height := NAN
var key_bindings
var physical_camera_keys: Dictionary={}

# Keep a discontinuity until the new camera is accepted. Only CX owns history.
var _alloy_cut_pending := false
var _follow_owner := 0
var _alloy_inputs: Dictionary = {}
var _alloy_prepared := false
var _alloy_solved := false
var alloy_follow_error := ""

func notify_camera_cut() -> void:
	_alloy_cut_pending = true

# Only consume a snap when the camera samples that actor's displayed pivot.
func _observe_follow_subject(subject: Node3D) -> void:
	if _follow_owner != subject.get_instance_id():
		_follow_owner = subject.get_instance_id()
		_alloy_solved = false
		follow_state.obstruction.reset()
		notify_camera_cut()
	observe_subject_snap(subject)

func observe_subject_snap(subject: Node3D) -> void:
	if subject.has_meta(&"alloy_camera_snap"):
		subject.remove_meta(&"alloy_camera_snap")
		notify_camera_cut()

func listener_view_transform() -> Transform3D:
	return camera.global_transform

func set_key_bindings(value) -> void:
	if is_instance_valid(key_bindings):
		if key_bindings.changed.is_connected(clear_binding_keys): key_bindings.changed.disconnect(clear_binding_keys)
		if key_bindings.capture_changed.is_connected(binding_capture): key_bindings.capture_changed.disconnect(binding_capture)
		if key_bindings.gameplay_suspension_changed.is_connected(binding_capture): key_bindings.gameplay_suspension_changed.disconnect(binding_capture)
	key_bindings=value
	if is_instance_valid(key_bindings):
		key_bindings.changed.connect(clear_binding_keys); key_bindings.capture_changed.connect(binding_capture)
		key_bindings.gameplay_suspension_changed.connect(binding_capture)
	clear_binding_keys()
func clear_binding_keys() -> void: camera_keys.clear(); physical_camera_keys.clear()
func binding_capture(active: bool) -> void:
	if active: clear_binding_keys()

func _reset_follow_inputs() -> void:
	_follow_owner = 0
	_alloy_inputs.clear()
	_alloy_prepared = false
	_alloy_solved = false
	notify_camera_cut()

# Only an authoritative change of control retires the player's pending
# inputs. Leave connection settings, script constraints and Store intact.
func retire_follow_subject() -> void:
	_reset_follow_inputs()
	cancel_manual_input()
	camera_down_inside_stop = false
	clear_dialog_camera()
	follow_height = NAN
	if follow_state == null: return
	var s: Dictionary = follow_state.state
	# prepare_controls will take the new subject's actual displayed pivot.
	s.focus = null
	s.position = null
	s.modeAppearanceHeight = null
	s.findClearView = false
	for key in ["attachedId", "attachmentOwner", "attachmentOwnerLifetime", "attachmentLifetime", "clearViewQueries"]:
		s.erase(key)
	for key in ["turn", "tilt", "speed", "turnDelta", "tiltDelta", "zoomImpulse"]:
		s[key] = 0.0
	for key in ["manual", "manualLatch", "turning", "yawEvent", "zoomEvent"]:
		s[key] = 0
	s.wasIdle = 1
	s.flags = s.get("serverFlags", s.flags)

func enable_follow(mode: int, position: Vector3, height: float = 1.0, remembered: Dictionary = {}, persistent: Variant = null) -> void:
	_reset_follow_inputs()
	alloy_follow_error = ""
	if persistent != null:
		follow_state = persistent
		follow_state.set_height(height,true)
		if follow_state.state.get("position") == null:
			follow_state.state.focus = [follow_state.add(position.x,follow_state.state.offset[0]),follow_state.add(-position.z,follow_state.state.offset[1]),follow_state.add(position.y,follow_state.state.offset[2])]
	else:
		var previous: Dictionary=follow_state.state if follow_state!=null else {}
		follow_state = preload("res://systems/game_camera_state.gd").new()
		follow_state.reset(mode,height,[position.x,-position.z,position.y],rad_to_deg(yaw))
		follow_state.inherit_constraints(previous)
		for key in preferred_limits: follow_state.set_preferred_limit(key,preferred_limits[key])
		follow_state.refresh_limits(false)
		follow_state.state.pitch = follow_state.f(90-rad_to_deg(pitch))
		follow_state.state.distance = follow_state.f(distance)
		if remembered.get("mode",-1) == mode:
			for key in ["yaw","pitch","distance"]: follow_state.state[key] = remembered[key]
		follow_state.state.quaternion = follow_state.quaternion(follow_state.state.yaw,follow_state.state.pitch)
	follow_state.dialog_zoom_enabled=dialog_zoom_enabled
	if pending_dialog_speaker!=null:
		_request_dialog_camera(int(pending_dialog_speaker), true)
		pending_dialog_speaker=null
	follow_height = height
	clear_binding_keys()

func set_follow_mode(mode: int) -> bool:
	# CX compares modes at solve time. A change withdrawn before that
	# solve never reached the camera and must not revoke its history.
	return follow_state != null and follow_state.set_mode(mode)

func set_preferred_limit(key: String,value: float) -> void:
	preferred_limits[key]=value
	if follow_state==null: return
	follow_state.set_preferred_limit(key,value)

func set_dialog_zoom(enabled: bool) -> void:
	dialog_zoom_enabled=enabled
	if follow_state!=null: follow_state.dialog_zoom_enabled=enabled

func _request_dialog_camera(speaker: int, opening: bool) -> void:
	if suppress_dialog_camera.is_valid() and suppress_dialog_camera.call(1 if opening else 2): return
	follow_state.request_dialog_camera(speaker, opening)

func receive_dialog(message: Dictionary) -> void:
	match message.get("kind"):
		"dialog-entry":
			dialog_speaker=int(message.speakerId)
		"dialog-replies":
			# Stock 0x140796ac2 opens the camera only for a first-group reply.
			if int(message.get("firstCount",0))<=0 or message.get("flag1",true): return
			if follow_state!=null:
				_request_dialog_camera(dialog_speaker, true)
			elif dialog_zoom_enabled and pending_dialog_speaker==null:
				pending_dialog_speaker=dialog_speaker
		"dialog-close":
			dialog_speaker=-1
			pending_dialog_speaker=null
			if follow_state!=null: _request_dialog_camera(-1, false)

func clear_dialog_camera() -> void:
	dialog_speaker=-1
	pending_dialog_speaker=null
	if follow_state!=null: follow_state.dialog_camera.clear()

func remembered_pose() -> Dictionary:
	if follow_state == null: return {}
	var s: Dictionary = follow_state.state
	return {"mode":s.mode,"yaw":s.yaw,"pitch":s.pitch,"distance":s.distance}

static func screen_edge_rate(point: Vector2i, size: Vector2i) -> float:
	# Stock 0x1406f1a86–0x1406f1adc uses the first and last physical
	# client pixel. Vertical edges do not provide a tilt rate.
	if point.y < 0 or point.y >= size.y or size.x < 2: return 0.0
	if point.x == 0: return 75.0
	if point.x == size.x-1: return -75.0
	return 0.0

func current_edge_rate() -> float:
	if gameplay_input_blocked or not edge_turning or dragging or Input.mouse_mode==Input.MOUSE_MODE_CAPTURED or DisplayServer.get_name()=="headless": return 0.0
	var window := get_window()
	if not window.has_focus(): return 0.0
	var id := window.get_window_id()
	return screen_edge_rate(DisplayServer.mouse_get_position()-DisplayServer.window_get_position(id),DisplayServer.window_get_size(id))

func _typing() -> bool:
	var focus := get_viewport().gui_get_focus_owner()
	return focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit", false))

func _held_follow_controls() -> void:
	if _typing(): clear_binding_keys()
	# 0x1406e6401 scales the combined keyboard and edge yaw rate before
	# submitting it to Follow. Mouse orbit produces a separate impulse.
	var turn := ((float(camera_keys.has(KEY_HOME))-float(camera_keys.has(KEY_END)))*75 + current_edge_rate()) * turn_speed
	var camera_down := camera_keys.has(KEY_DELETE)
	var tilt := (float(camera_down)-float(camera_keys.has(KEY_INSERT)))*75.0
	if camera_down:
		# Stock 0x1406e630c–0x1406e6369 consumes the held Down action
		# when entering the stop range, after counting this frame's tilt.
		var pitch_inside_stop: bool = follow_state.state.pitch >= 65.0 and follow_state.state.pitch <= 70.0
		if pitch_inside_stop and not camera_down_inside_stop:
			camera_keys.erase(KEY_DELETE)
			for code in physical_camera_keys.keys():
				if physical_camera_keys[code]==KEY_DELETE: physical_camera_keys.erase(code)
		camera_down_inside_stop=pitch_inside_stop
	var wheel := (float(camera_keys.has(KEY_PAGEUP))-float(camera_keys.has(KEY_PAGEDOWN)))*7.5
	follow_state.apply_input_rate("yaw",turn); follow_state.rate(follow_state.state,"pitch",tilt)
	if wheel != 0: follow_state.input({"zoom":wheel})

func follow_frame(subject: Node3D, delta: float, height: float, dialog_inputs: Dictionary, obstruction_inputs: Dictionary) -> void:
	if follow_state == null: return
	if not is_instance_valid(subject):
		_alloy_inputs.clear()
		alloy_follow_error = "Missing CX follow subject"
		return
	if follow_height != height: follow_state.set_height(height,true); follow_height = height
	var position := subject.position
	_observe_follow_subject(subject)
	# Admission can take several frames. Sample held controls and advance
	# dialog/location only when the presenter actually requests a step.
	_alloy_inputs = {"position":[position.x,-position.z,position.y], "seconds":delta}
	_alloy_inputs.merge(dialog_inputs)
	if _alloy_solved and not obstruction_inputs.is_empty():
		var flags := int(follow_state.state.flags)
		var policy := preload("res://systems/native_render/native_camera_obstruction.gd")
		if (flags & 2) == 0 and not follow_state.state.findClearView and policy.enabled_with_keyhole(obstruction_inputs.keyhole_active,obstruction_inputs.disable_with_keyhole,flags):
			_alloy_inputs.obstruction = {"position":_alloy_inputs.position, "cameraPosition":follow_state.state.position,
				"flags":flags, "query":_alloy_obstruction.bind(obstruction_inputs.world.generation)}

# Mode 1 only accepts static BSP triangles. With no dynamic object IDs the
# CX ray still visits the world's static Parts, including tile walkmeshes.
func _alloy_obstruction(start: Array, end: Array, generation: int) -> Variant:
	if not alloy_follow_error.is_empty(): return null
	var hit := [Vector3.ZERO, -1]
	var reply: String = ClassDB.class_call_static(&"NwnAlloy", &"cast_sight", generation,
		Vector3(start[0],start[1],start[2]), Vector3(end[0],end[1],end[2]), [], hit)
	if reply == "miss": return null
	if not reply.is_empty() or hit[1] != -1:
		alloy_follow_error = "Alloy camera obstruction failed: " + (reply if not reply.is_empty() else "unexpected dynamic hit")
		return null
	var point: Vector3 = hit[0]
	return [point.x, point.y, point.z]

# Server camera-attach, as in network_camera.js and game_camera.js.
# The module asks for a clear view once. Query the actual CX result, then
# give any requested yaw change to the next ordinary scene update.
func finish_alloy_clear_view(generation: int) -> void:
	var s: Dictionary = follow_state.state
	var p: Array = s.position
	var end: Array = s.focus
	var dx: float = p[0] - end[0]
	var dy: float = p[1] - end[1]
	s.clearViewQueries = 0
	for option in [[p, 0.0], [[end[0]-dx, end[1]-dy, p[2]], 180.0],
			[[end[0]-dy, end[1]+dx, p[2]], -90.0], [p, 90.0]]:
		s.clearViewQueries += 1
		var hit: Variant = _alloy_obstruction(option[0], end, generation)
		if not alloy_follow_error.is_empty(): return
		if hit == null:
			s.yaw = follow_state.add(s.yaw, option[1])
			break
	s.manualLatch = 1
	s.turning = 0
	s.findClearView = false

func alloy_follow_controls() -> PackedFloat32Array:
	if follow_state == null or _alloy_inputs.is_empty() or not is_instance_id_valid(_follow_owner):
		return PackedFloat32Array()
	if not _alloy_prepared:
		if not alloy_free_active.is_valid() or not alloy_free_active.call(): _held_follow_controls()
		if not follow_state.prepare_controls(_alloy_inputs, _alloy_inputs.seconds):
			alloy_follow_error = "Invalid Alloy camera input"
		_alloy_prepared = true
	if not alloy_follow_error.is_empty(): return PackedFloat32Array()
	var s: Dictionary = follow_state.state
	# The standalone module receives each native impulse separately. The
	# executable's shared prediction field belongs only to the stock client.
	return PackedFloat32Array([s.yaw,s.pitch,s.distance,s.spring,s.offset[0],s.offset[1],s.offset[2],
		s.turn,s.tilt,s.speed,s.turnDelta,s.tiltDelta,
		s.clampYaw,s.minYaw,s.maxYaw,s.clampPitch,s.minPitch,s.maxPitch,s.clampDist,s.minDist,s.maxDist,
		s.turnDelta, s.tiltDelta,
		s.focus[0],s.focus[1],s.focus[2]])

func apply_alloy_follow(value: Array) -> void:
	if not _alloy_prepared or follow_state == null or not is_instance_id_valid(_follow_owner) or value.size() != 23 or not value[0]:
		alloy_follow_error = "No current Alloy camera step for this result"
		return
	follow_state.accept_alloy_follow(value)
	_alloy_inputs.clear()
	_alloy_prepared = false
	_alloy_solved = true
	_alloy_cut_pending = false
	# Camera3D forces a new projection even for the same field of view.
	# Preserve the notification when physics interpolation is active.
	if camera.fov != value[14] or camera.is_physics_interpolated_and_enabled():
		camera.fov = value[14]
	_apply_follow_view(_follow_transform(), Vector3(value[15], value[17], -value[16]))

func _follow_transform() -> Transform3D:
	var p: Array = follow_state.state.position
	var q: Array = follow_state.state.quaternion
	return Transform3D(Basis(Quaternion(Vector3.RIGHT,-PI/2)*Quaternion(q[1],q[2],q[3],q[0])),Vector3(p[0],p[2],-p[1]))

func _apply_follow_view(view: Transform3D, follow_focus: Vector3) -> void:
	var s: Dictionary = follow_state.state
	var current_view := camera.global_transform
	# Camera3D can normalize the applied basis. Retain both transforms so
	# an identical follow request does not republish the same effective view.
	if current_view != view and (not follow_transform_set or last_follow_request != view or last_follow_transform != current_view):
		camera.global_transform = view
		last_follow_request = view
		last_follow_transform = camera.global_transform
		follow_transform_set = true
		view_updates += 1
	target = follow_focus; distance = s.distance; yaw = deg_to_rad(s.yaw); pitch = deg_to_rad(90-s.pitch)

func follow_valid(position: Vector3) -> bool:
	if follow_state == null or follow_state.state.get("position") == null: return false
	if not _alloy_solved or not is_instance_id_valid(_follow_owner) or not alloy_follow_error.is_empty(): return false
	var subject := instance_from_id(_follow_owner) as Node3D
	return is_instance_valid(subject) and subject.position == position and camera.global_transform.is_finite()

func configure(value: Camera3D, focus: Vector3) -> void:
	camera = value
	follow_transform_set = false
	target = focus
	var offset := camera.global_position - target
	distance = maxf(0.01, offset.length())
	yaw = atan2(offset.x, offset.z)
	pitch = asin(clampf(offset.y / distance, -1.0, 1.0))

func _input(event: InputEvent) -> void:
	if alloy_free_active.is_valid() and alloy_free_active.call(): return
	if camera == null or follow_state == null or gameplay_input_blocked:
		return
	if event is InputEventKey and is_instance_valid(key_bindings):
		var code: int=key_bindings.physical(event)
		if not event.pressed and physical_camera_keys.has(code):
			physical_camera_keys.erase(code); camera_keys.clear()
			for canonical in physical_camera_keys.values(): camera_keys[int(canonical)]=true
			return
		if key_bindings.blocked(): return
		if not event.pressed or event.echo or _typing(): return
		var action: int=key_bindings.action(event,CAMERA_ACTIONS)
		if action<0: return
		if HELD_CAMERA_ACTIONS.has(action):
			var canonical: int=HELD_CAMERA_ACTIONS[action]
			physical_camera_keys[code]=canonical; camera_keys[canonical]=true
		elif FULL_CAMERA_LIMITS.has(action):
			follow_state.apply_full_limit(FULL_CAMERA_LIMITS[action])
		else:
			camera_mode_toggle_requested.emit()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.keycode in [KEY_HOME,KEY_END,KEY_INSERT,KEY_DELETE,KEY_PAGEUP,KEY_PAGEDOWN]:
		if not event.pressed: camera_keys.erase(event.keycode)
		else:
			if not event.echo and not event.ctrl_pressed and not event.alt_pressed and not event.meta_pressed and not _typing():
				camera_keys[event.keycode] = true
				get_viewport().set_input_as_handled()
		return
	if alloy_mouse != null and alloy_mouse.owns_look: return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		if event.pressed and pointer_input_block.is_valid() and pointer_input_block.call(event.position): return
		if not event.pressed and not dragging: return
		dragging = event.pressed
		if dragging:
			old_mouse_mode = Input.mouse_mode
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		else:
			Input.mouse_mode = old_mouse_mode
	elif event is InputEventMouseMotion and dragging:
		# Canvas UI scale must not change physical camera sensitivity. Native
		# OS motion retains screen_relative; authored/local events can omit it.
		var delta: Vector2=event.screen_relative
		if delta==Vector2.ZERO: delta=get_viewport().get_stretch_transform().basis_xform(event.relative)
		orbit(delta)

func _unhandled_input(event: InputEvent) -> void:
	if alloy_free_active.is_valid() and alloy_free_active.call(): return
	if gameplay_input_blocked: return
	if camera == null or follow_state == null:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			if pointer_input_block.is_valid() and pointer_input_block.call(event.position): return
			var ticks: float=event.factor if event.button_index==MOUSE_BUTTON_WHEEL_UP else -event.factor
			# Stock 0x1406f1480 multiplies wheel movement by 7.5 and the
			# configured wheel factor. Keyboard zoom has its own fixed rate.
			follow_state.input({"zoom":follow_state.mul(7.5*ticks,wheel_sensitivity)})

func orbit(relative: Vector2) -> void:
	if follow_state == null: return
	var physical_width:=get_viewport().get_stretch_transform().basis_xform(Vector2(get_viewport().get_visible_rect().size.x,0)).length()
	follow_state.input(follow_state.pointer(relative.x,relative.y,maxf(1,physical_width)))
	# Public input diagnostics expose the queued yaw; the quaternion changes
	# only when the original Follow step consumes that impulse next frame.
	yaw = deg_to_rad(float(follow_state.state.yaw)+float(follow_state.state.turnDelta))

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		cancel_manual_input()

func set_gameplay_input_blocked(value: bool) -> void:
	if gameplay_input_blocked==value: return
	gameplay_input_blocked=value
	if value: cancel_manual_input()

func cancel_manual_input() -> void:
	clear_binding_keys()
	cancel_pointer_drag()

func cancel_pointer_drag() -> void:
	if dragging:
		dragging = false
		Input.mouse_mode = old_mouse_mode
