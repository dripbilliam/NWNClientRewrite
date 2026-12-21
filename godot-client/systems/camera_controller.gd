extends Node
signal camera_mode_toggle_requested
signal camera_profile_changed
const Profiles := preload("res://systems/native_data/camera_profiles.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const DEFAULT_TURN_SPEED:=1.0
const MIN_TURN_SPEED:=1.0
const MAX_TURN_SPEED:=10.0
const DEFAULT_WHEEL_SENSITIVITY:=3.0
const MIN_WHEEL_SENSITIVITY:=1.0
const MAX_WHEEL_SENSITIVITY:=10.0
const Bounds=preload("res://systems/native_data/camera_limits.gd")
const CameraSceneQuery=preload("res://systems/native_render/native_camera_scene_query.gd")
const CAMERA_ACTIONS := [37,38,39,40,41,42,56,57,58,59,60]
const HELD_CAMERA_ACTIONS := {37:KEY_HOME,38:KEY_END,39:KEY_PAGEUP,40:KEY_PAGEDOWN,41:KEY_INSERT,42:KEY_DELETE}
const FULL_CAMERA_LIMITS := {56:"minDist",57:"maxDist",58:"minPitch",59:"maxPitch"}

var camera: Camera3D
var target := Vector3.ZERO
var distance := 20.0
var yaw := 0.0
var pitch := 0.7
var dragging := false
var home: Transform3D
var home_target: Vector3
var old_mouse_mode := Input.MOUSE_MODE_VISIBLE
var gameplay_input_blocked := false
var pointer_input_block: Callable
var alloy_mouse
var alloy_free_active: Callable
var keyboard_pan := true
var edge_turning := false
var turn_speed := DEFAULT_TURN_SPEED:
	set(value): turn_speed = Color(value,0,0).r
var wheel_sensitivity := DEFAULT_WHEEL_SENSITIVITY:
	set(value): wheel_sensitivity = Color(value,0,0).r
var follow_state
var camera_obstruction_query:=CameraSceneQuery.new()
var preferred_limits:=Bounds.DEFAULTS.duplicate()
var _camera_profiles_enabled := false
var _camera_profile_suspended := false
var _camera_relative_drive := false
var _camera_profiles: Dictionary = {}
var _active_profile: Dictionary = {}
var _profile_mode := -1
var dialog_zoom_enabled:=true
var dialog_speaker:=-1
var pending_dialog_speaker: Variant=null
var camera_keys: Dictionary = {}
var camera_down_inside_stop := false
var view_updates := 0
var last_follow_request := Transform3D.IDENTITY
var last_follow_transform := Transform3D.IDENTITY
var follow_transform_set := false
var detached_view_active := false
var target_tracking_focus: Callable
var _target_tracking_active := false
var _target_tracking_stock_view := Transform3D.IDENTITY
var _tracking_eye := Vector3.INF
var _target_tracking_stock_focus := Vector3.ZERO
var _detached_follow_transform := Transform3D.IDENTITY
var _detached_follow_fov := 45.0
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
	if detached_view_active or _target_tracking_active: return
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

func detached_view_range() -> float:
	if not is_instance_valid(camera) or not camera.current or dragging or gameplay_input_blocked or _camera_profile_suspended: return 0.0
	if follow_state == null or not follow_state.detached_view_allowed(): return 0.0
	return clampf(follow_state.bound("maxDist"), 0.0, 25.0)

func begin_detached_view() -> bool:
	if detached_view_active or detached_view_range() <= 0.0: return false
	cancel_manual_input()
	_detached_follow_transform = camera.global_transform
	_detached_follow_fov = camera.fov
	detached_view_active = true
	notify_camera_cut()
	return true

func end_detached_view() -> void:
	if not detached_view_active: return
	detached_view_active = false
	notify_camera_cut()
	if is_instance_valid(camera):
		camera.global_transform = _detached_follow_transform
		camera.fov = _detached_follow_fov
	follow_transform_set = false
	clear_binding_keys()

func listener_view_transform() -> Transform3D:
	return _detached_follow_transform if detached_view_active else camera.global_transform

func remember_detached_follow_fov(value: float) -> bool:
	if not detached_view_active: return false
	_detached_follow_fov = value
	return true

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

func enable_follow(mode: int, position: Vector3, height: float = 1.0, remembered: Dictionary = {}, persistent: Variant = null) -> void:
	camera_obstruction_query.retire()
	_follow_owner = 0
	_alloy_inputs.clear()
	_alloy_prepared = false
	_alloy_solved = false
	alloy_follow_error = ""
	notify_camera_cut()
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
	if _camera_profiles_enabled:
		_apply_camera_profile(persistent == null and remembered.get("mode", -1) != mode)
	follow_state.dialog_zoom_enabled=dialog_zoom_enabled
	if pending_dialog_speaker!=null:
		follow_state.request_dialog_camera(int(pending_dialog_speaker),true)
		pending_dialog_speaker=null
	keyboard_pan = false
	follow_height = height
	clear_binding_keys()

func set_follow_mode(mode: int) -> bool:
	if follow_state == null: return false
	var previous_mode: int = follow_state.state.mode
	if not follow_state.set_mode(mode): return false
	if previous_mode != mode and not detached_view_active: notify_camera_cut()
	if _camera_profiles_enabled and not _camera_profile_suspended and previous_mode != mode:
		cancel_manual_input()
		follow_state.clear_profile_input()
		_apply_camera_profile(true)
	return true

func set_camera_profiles(enabled: bool, profiles: Dictionary) -> void:
	var clean := Profiles.clean_profiles(profiles)
	if _camera_profiles_enabled == enabled and _camera_profiles == clean: return
	var previous_pitch: Variant = _active_profile.get("pitch_degrees")
	var previous_enabled := _camera_profiles_enabled
	_camera_profiles_enabled = enabled
	_camera_profiles = clean
	if follow_state != null:
		var profile: Dictionary = _profile_for_mode(int(follow_state.state.mode))
		if profile == _active_profile: return
		var reset_active_profile := not _active_profile.is_empty() and profile.is_empty()
		if previous_enabled != enabled or reset_active_profile:
			cancel_manual_input()
			follow_state.clear_profile_input()
		_apply_camera_profile(enabled and previous_pitch != profile.get("pitch_degrees"), previous_pitch != null)
	else:
		_active_profile = {}
		camera_profile_changed.emit()

func set_camera_profile_suspended(suspended: bool) -> void:
	if _camera_profile_suspended == suspended: return
	_camera_profile_suspended = suspended
	if _camera_profiles_enabled and follow_state != null: _apply_camera_profile(false)

func effective_profile_fov(stock: float) -> float:
	return float(_active_profile.get("fov_degrees", stock))

func set_camera_relative_drive(active: bool) -> void:
	_camera_relative_drive = active

func profile_steering_allowed() -> bool:
	return not detached_view_active and follow_state != null and follow_state.profile_steering_allowed()

func profile_steering_heading() -> int:
	if not is_instance_valid(camera) or not profile_steering_allowed(): return -1
	var view := camera.global_basis
	var forward := Vector2(-view.z.x, view.z.z)
	# A straight overhead view has no projected forward vector.
	if forward.length_squared() < 0.000001: forward = Vector2(view.x.z, view.x.x)
	return posmod(roundi(rad_to_deg(forward.angle()) * 10.0), 3600)

func _profile_for_mode(mode: int) -> Dictionary:
	if _camera_profiles_enabled and not _camera_profile_suspended: return _camera_profiles.get(mode, {})
	return {}

func _apply_camera_profile(apply_pitch: bool, reset_pitch: bool = false) -> void:
	_profile_mode = int(follow_state.state.mode)
	var previous_fov: Variant = _active_profile.get("fov_degrees")
	_active_profile = _profile_for_mode(_profile_mode)
	if not detached_view_active and previous_fov != _active_profile.get("fov_degrees"):
		notify_camera_cut()
	follow_state.configure_profile(_active_profile)
	_refresh_profile_limits()
	if apply_pitch and (_active_profile.has("pitch_degrees") or reset_pitch):
		follow_state.set_profile_pitch(float(_active_profile.get("pitch_degrees", Profiles.DEFAULT_PITCH)))
		if not detached_view_active: notify_camera_cut()
	camera_profile_changed.emit()

func _refresh_profile_limits() -> void:
	var near_distance := float(_active_profile.get("minDist", preferred_limits.minDist))
	var far_distance := float(_active_profile.get("maxDist", preferred_limits.maxDist))
	if near_distance > far_distance and not _active_profile.is_empty():
		if _active_profile.has("minDist"): far_distance = near_distance
		elif _active_profile.has("maxDist"): near_distance = far_distance
	for key: String in preferred_limits:
		var value := float(preferred_limits[key])
		match key:
			"minDist": value = near_distance
			"maxDist": value = far_distance
		follow_state.set_preferred_limit(key, value)
	follow_state.refresh_limits(false)

func set_preferred_limit(key: String,value: float) -> void:
	preferred_limits[key]=value
	if follow_state==null: return
	if _camera_profiles_enabled and key in ["minDist", "maxDist"]:
		_refresh_profile_limits()
	else:
		follow_state.set_preferred_limit(key,value)

func set_dialog_zoom(enabled: bool) -> void:
	dialog_zoom_enabled=enabled
	if follow_state!=null: follow_state.dialog_zoom_enabled=enabled

func receive_dialog(message: Dictionary) -> void:
	match message.get("kind"):
		"dialog-entry":
			dialog_speaker=int(message.speakerId)
		"dialog-replies":
			# Stock 0x140796ac2 opens the camera only for a first-group reply.
			if int(message.get("firstCount",0))<=0 or message.get("flag1",true): return
			if follow_state!=null:
				follow_state.request_dialog_camera(dialog_speaker,true)
			elif dialog_zoom_enabled and pending_dialog_speaker==null:
				pending_dialog_speaker=dialog_speaker
		"dialog-close":
			dialog_speaker=-1
			pending_dialog_speaker=null
			if follow_state!=null: follow_state.request_dialog_camera(-1,false)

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

func follow_frame(position: Vector3, facing: float, animation: int, delta: float, height: float = 1.0, dialog_inputs: Dictionary = {}, obstruction_inputs: Dictionary = {}, alloy_subject: Node3D = null) -> void:
	if follow_state == null: return
	# A restored server camera can switch the Follow mode directly.
	if _camera_profiles_enabled and not _camera_profile_suspended and _profile_mode != int(follow_state.state.mode):
		_apply_camera_profile(false)
	if follow_height != height: follow_state.set_height(height,true); follow_height = height
	if is_instance_valid(alloy_subject):
		_observe_follow_subject(alloy_subject)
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
		return
	_held_follow_controls()
	var actor: Dictionary={"position":[position.x,-position.z,position.y],"facing":facing,"animation":animation}
	if _camera_relative_drive and profile_steering_allowed(): actor.camera_relative_drive = true
	if not dialog_inputs.is_empty(): actor.merge(dialog_inputs)
	if not obstruction_inputs.is_empty():
		var flags := int(follow_state.state.flags)
		var policy := preload("res://systems/native_render/native_camera_obstruction.gd")
		if (flags & 2) == 0 and not follow_state.state.findClearView and policy.enabled_with_keyhole(obstruction_inputs.keyhole_active,obstruction_inputs.disable_with_keyhole,flags) and CameraSceneQuery.available(obstruction_inputs.world):
			var previous := _detached_follow_transform.origin if detached_view_active else _target_tracking_stock_view.origin if _target_tracking_active else camera.global_position
			actor.obstruction = {"position":actor.position,"cameraPosition":[previous.x,-previous.z,previous.y],"flags":flags,"query":camera_obstruction_query.bind_query(obstruction_inputs.world)}
	if not follow_state.update(actor,delta): return
	var view := _follow_transform()
	var center: Array = follow_state.state.focus
	var follow_focus := Vector3(center[0], center[2], -center[1])
	var was_tracking := _target_tracking_active
	_target_tracking_active = false
	if target_tracking_focus.is_valid() and not detached_view_active and follow_state.detached_view_allowed():
		var focus_point: Variant = target_tracking_focus.call()
		if focus_point is Vector3 and focus_point.is_finite():
			_target_tracking_active = true
			_target_tracking_stock_view = view
			_target_tracking_stock_focus = follow_focus
			view.origin += focus_point - follow_focus
			follow_focus = focus_point
			if actor.has("obstruction"):
				var query: Callable = actor.obstruction.query
				var origin := view.origin
				var hit: Variant = query.call([focus_point.x, -focus_point.z, focus_point.y], [origin.x, -origin.z, origin.y])
				if hit is Array and hit.size() == 3:
					var point := Vector3(hit[0], hit[2], -hit[1])
					view.origin = point.move_toward(focus_point, 0.05)
			_tracking_eye = Vector3(view.origin.x, -view.origin.z, view.origin.y)
	if was_tracking != _target_tracking_active and not detached_view_active: notify_camera_cut()
	_apply_follow_view(view, follow_focus)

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
		if not follow_state.prepare_controls(_alloy_inputs, _alloy_inputs.seconds, true):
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
	if not remember_detached_follow_fov(value[14]): camera.fov = value[14]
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
	if detached_view_active:
		_detached_follow_transform = view
	elif current_view != view and (not follow_transform_set or last_follow_request != view or last_follow_transform != current_view):
		camera.global_transform = view
		last_follow_request = view
		last_follow_transform = camera.global_transform
		follow_transform_set = true
		view_updates += 1
	target = follow_focus; distance = s.distance; yaw = deg_to_rad(s.yaw); pitch = deg_to_rad(90-s.pitch)

# Follow state is stored in NWN coordinates, with the scalar quaternion
# component first. Preserve roll, shoulder offsets and obstruction corrections.
func publish_alloy_camera(generation: int, stock_fov: float) -> String:
	if _follow_owner != 0 and not detached_view_active:
		return "CX owns this follow camera"
	var error := _submit_alloy_camera(generation, stock_fov)
	if error.is_empty(): _alloy_cut_pending = false
	return error

func _submit_alloy_camera(generation: int, stock_fov: float) -> String:
	if detached_view_active:
		# Free camera controls author their own rolled pose and FOV directly.
		var view := camera.global_transform
		var q := Quaternion(Vector3.RIGHT, PI / 2) * view.basis.get_rotation_quaternion()
		return ClassDB.class_call_static(&"NwnAlloy", &"camera", generation,
			view.origin.x, -view.origin.z, view.origin.y, q.w, q.x, q.y, q.z, camera.fov, int(_alloy_cut_pending))
	if follow_state == null or not follow_state.state.get("position") is Array or not follow_state.state.get("quaternion") is Array:
		return "Missing NWN follow camera"
	var p: Array = follow_state.state.position
	var orientation: Array = follow_state.state.quaternion
	if p.size() != 3 or orientation.size() != 4: return "Invalid NWN follow camera"
	var eye := _tracking_eye if _target_tracking_active else Vector3(p[0], p[1], p[2])
	return ClassDB.class_call_static(&"NwnAlloy", &"camera", generation,
		eye.x, eye.y, eye.z, orientation[0], orientation[1], orientation[2], orientation[3], effective_profile_fov(stock_fov), int(_alloy_cut_pending))

func follow_valid(position: Vector3) -> bool:
	if follow_state == null or follow_state.state.get("position") == null: return false
	if _follow_owner != 0:
		if not _alloy_solved or not is_instance_id_valid(_follow_owner) or not alloy_follow_error.is_empty(): return false
		var subject := instance_from_id(_follow_owner) as Node3D
		return is_instance_valid(subject) and subject.position == position and camera.global_transform.is_finite()
	var view := _detached_follow_transform if detached_view_active else _target_tracking_stock_view if _target_tracking_active else camera.global_transform
	var follow_focus := _target_tracking_stock_focus if _target_tracking_active else target
	var direction := (follow_focus-view.origin).normalized()
	if follow_state.has_adjusted_profile_focus():
		return follow_state.profile_following(position) and -view.basis.z.dot(direction) > 0.999
	var desired := position + Vector3.UP*float(follow_state.state.height)
	return follow_focus.distance_to(desired) < 0.05 and -view.basis.z.dot(direction) > 0.999

func configure(value: Camera3D, focus: Vector3) -> void:
	camera = value
	_target_tracking_active = false
	follow_transform_set = false
	target = focus
	home = camera.global_transform
	home_target = focus
	_read_pose()

func _read_pose() -> void:
	var offset := camera.global_position - target
	distance = maxf(0.01, offset.length())
	yaw = atan2(offset.x, offset.z)
	pitch = asin(clampf(offset.y / distance, -1.0, 1.0))

func _input(event: InputEvent) -> void:
	if alloy_free_active.is_valid() and alloy_free_active.call(): return
	if camera == null or gameplay_input_blocked or detached_view_active:
		return
	if follow_state!=null and event is InputEventKey and is_instance_valid(key_bindings):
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
	if follow_state != null and event is InputEventKey and event.keycode in [KEY_HOME,KEY_END,KEY_INSERT,KEY_DELETE,KEY_PAGEUP,KEY_PAGEDOWN]:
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
	if gameplay_input_blocked or detached_view_active: return
	if camera == null:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			if pointer_input_block.is_valid() and pointer_input_block.call(event.position): return
			var ticks: float=event.factor if event.button_index==MOUSE_BUTTON_WHEEL_UP else -event.factor
			# Stock 0x1406f1480 multiplies wheel movement by 7.5 and the
			# configured wheel factor. Keyboard zoom has its own fixed rate.
			if follow_state!=null: follow_state.input({"zoom":follow_state.mul(7.5*ticks,float(_active_profile.get("wheel_sensitivity",wheel_sensitivity)))})
			else: zoom(pow(1.12,-ticks))
	if follow_state == null and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_HOME:
		reset()

func _process(delta: float) -> void:
	if gameplay_input_blocked: return
	var began:=Timing.begin()
	_profile_process(delta)
	Timing.finish("callback_camera",began)
func _profile_process(delta: float) -> void:
	if camera == null or not keyboard_pan or not get_window().has_focus():
		return
	if _typing():
		return
	var axis := Vector2(float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)), float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S)))
	if axis != Vector2.ZERO:
		pan(axis, minf(delta, 0.1), Input.is_physical_key_pressed(KEY_SHIFT))

func pan(axis: Vector2, delta: float, fast: bool = false) -> void:
	var forward := target - camera.global_position
	forward.y = 0
	forward = forward.normalized()
	var right := forward.cross(Vector3.UP)
	var offset := (right * axis.normalized().x + forward * axis.normalized().y) * delta * (20.0 if fast else 7.0)
	target += offset
	camera.global_position += offset

func orbit(relative: Vector2) -> void:
	if follow_state != null:
		var physical_width:=get_viewport().get_stretch_transform().basis_xform(Vector2(get_viewport().get_visible_rect().size.x,0)).length()
		if _active_profile.is_empty():
			follow_state.input(follow_state.pointer(relative.x,relative.y,maxf(1,physical_width)))
		else:
			var sensitivity := float(_active_profile.get("look_multiplier", 1.0))
			var vertical := -relative.y if _active_profile.get("invert_look_y", false) else relative.y
			follow_state.input(follow_state.pointer(relative.x*sensitivity,vertical*sensitivity,maxf(1,physical_width)))
		# Public input diagnostics expose the queued yaw; the quaternion changes
		# only when the original Follow step consumes that impulse next frame.
		yaw = deg_to_rad(float(follow_state.state.yaw)+float(follow_state.state.turnDelta))
		return
	yaw -= relative.x * 0.006
	pitch = clampf(pitch + relative.y * 0.006, deg_to_rad(10), deg_to_rad(85))
	_apply()

func zoom(factor: float) -> void:
	if follow_state != null:
		follow_state.input({"zoom":7.5 if factor < 1 else -7.5})
		return
	distance = clampf(distance * factor, 2.0, 140.0)
	_apply()

func _apply() -> void:
	camera.global_position = target + Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
	camera.look_at(target, Vector3.UP)

func reset() -> void:
	target = home_target
	camera.global_transform = home
	_read_pose()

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
