extends Node
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Original keyboard scheduling plus native local preview. Canonical server
# objects are never changed; preview geometry is supplied by the live world.
const Driver=preload("res://systems/keyboard_drive.gd")
const Motion=preload("res://systems/network_motion.gd")
const DrivePreview=preload("res://systems/native_data/drive_preview.gd")
const INVALID_OBJECT:=0x7f000000
# Walk and Run have independent held bits in the stock client.
const DRIVE_ACTIONS:=[87,88,89,90,91,92,93]
const DRIVE_KEYS:={87:KEY_Q,88:KEY_E,89:KEY_UP,90:KEY_W,91:KEY_S,92:KEY_A,93:KEY_D}
const TRANSLATION_KEYS:=[KEY_Q,KEY_E,KEY_UP,KEY_W,KEY_S]
var context_query: Callable
var transmit: Callable
var reserve_stock_sequence: Callable
var ready_waypoint_ground: Callable
var ready_waypoint_target: Callable
var predict: Callable
var end_prediction: Callable
var cx_drive_begin: Callable
var cx_hold_focus_release: Callable
var cx_drive_end: Callable
var cx_drive_stats: Dictionary={}
var _cx_stepping:=false
var _cx_release_pending:=false
var held: Dictionary={}
var walking:=false
var owner_identity:=""
var moving:=false
var last_flags:=0
var last_sent:=-INF
var preview_at:=-INF
var input_pending:=false
var request_serial:=0
var accepted_serial:=-1
var minimum_serial:=0
var require_focus:=true
var key_bindings
var interact_press: Callable
var tab_key: Callable
var mouse_input: Callable
var physical_held: Dictionary={}
# Private, explicit event-admission mode. Public key()/update_input() calls stay
# synchronous; only OS _input uses the frame boundary supplied by its owner.
var frame_input_admission:=false
var _admitted_identity:=""
var _admitted_events:=0
var _admitted_dirty:=false
var _last_input_flush_frame:=-1
var _stop_generation:=0
var _preview_request_at:=-INF
var _completed_preview_serial:=-1
var _forward_ready_at_us:=-1
var _camera_controller: WeakRef
var _last_camera_heading := -1

func set_camera_controller(value: Node) -> void:
	_set_camera_drive_heading(-1)
	_camera_controller = weakref(value) if is_instance_valid(value) else null

func _set_camera_drive_heading(heading: int) -> void:
	if not cx_drive_begin.is_null(): return
	if heading == _last_camera_heading: return
	_last_camera_heading = heading
	var controller = _camera_controller.get_ref() if _camera_controller != null else null
	if is_instance_valid(controller): controller.set_camera_relative_drive(heading >= 0)

func _camera_heading(send_due: bool) -> int:
	if _camera_controller == null: return -1
	var controller = _camera_controller.get_ref()
	if not is_instance_valid(controller): return -1
	if send_due: return controller.profile_steering_heading()
	# The intermediate local preview uses the last sent camera direction.
	return _last_camera_heading if _last_camera_heading >= 0 and controller.profile_steering_allowed() else -1

func preview_token(flags: int=-1) -> Dictionary:
	# Captured only during predict.call after the request serial is assigned.
	var current:=context()
	return {"request_serial":request_serial,"owner_identity":owner_identity,"stop_generation":_stop_generation,"flags":flags if flags>=0 else last_flags if current.is_empty() else drive_flags(current),"actor_id":int(current.get("id",-1)),"lifetime":int(current.get("state",{}).get("lifetime",0)),"at_ms":_preview_request_at}
func complete_async_preview(token: Dictionary,result: Dictionary) -> bool:
	# A later key, stop, owner change or server lifetime supersedes this preview.
	# Never let an old worker completion change the next send deadline.
	var current:=context()
	if current.is_empty() or not moving or not enabled() or int(token.get("request_serial",-1))!=request_serial or int(token.get("request_serial",-1))==_completed_preview_serial or str(token.get("owner_identity",""))!=owner_identity or int(token.get("stop_generation",-1))!=_stop_generation or int(token.get("flags",-1))!=last_flags or int(token.get("actor_id",-1))!=int(current.id) or int(token.get("lifetime",-1))!=int(current.state.get("lifetime",0)):return false
	if result.is_empty() or result.get("deferred",false):return false
	_completed_preview_serial=request_serial
	stats.previews+=1
	if result.has("resendFraction"):
		last_sent=float(token.at_ms)-(500000-int(Motion.f(float(result.resendFraction))*500000))/1000.0
	return true
func set_frame_input_admission(value: bool)->void:
	if frame_input_admission==value:return
	stop()
	frame_input_admission=value;_last_input_flush_frame=-1
	set_process(not value)
func flush_input_frame(frame: int=-1,now_ms: float=-1)->void:
	if not frame_input_admission:return
	# No held input, queued event or prediction owner needs a scheduling tick.
	# In particular, avoid resetting stop generations on every idle frame.
	if held.is_empty() and _admitted_events==0 and not _admitted_dirty and not input_pending and not moving and owner_identity.is_empty():return
	# The frame guard suppresses work, never cancellation. Receive/focus/retire
	# callbacks can invalidate a scope after this frame's earlier held tick.
	var current:=context()
	if current.is_empty():
		if not _admitted_identity.is_empty():stats.admission_stale_scopes+=1
		stop(false);return
	if not enabled():stop();return
	var current_identity:=str(current.identity)
	if not _admitted_identity.is_empty() and _admitted_identity!=current_identity or not owner_identity.is_empty() and owner_identity!=current_identity:
		stats.admission_stale_scopes+=1;stop(false);return
	var current_frame:=Engine.get_process_frames() if frame<0 else frame
	if _last_input_flush_frame==current_frame:
		stats.admission_frame_guard+=1;return
	_last_input_flush_frame=current_frame
	var events:=_admitted_events;var dirty:=_admitted_dirty
	_admitted_identity="";_admitted_events=0;_admitted_dirty=false
	stats.admission_flushes+=1;stats.admission_flush_events+=events
	stats.admission_coalesced_events+=maxi(0,events-1)
	stats.admission_peak_events=maxi(stats.admission_peak_events,events)
	if dirty:input_pending=true
	_update_input_scoped(current,now_ms)
	# A synchronous callback can admit another event. It belongs to the next
	# boundary, even if update_input consumed this boundary's old dirty bit.
	if _admitted_dirty:input_pending=true
func _update_from_event(admit_only: bool)->void:
	if not admit_only:update_input();return
	var current:=context()
	if current.is_empty() or not enabled():stop();return
	var identity:=str(current.identity)
	if not owner_identity.is_empty() and owner_identity!=identity or not _admitted_identity.is_empty() and _admitted_identity!=identity:
		stats.admission_stale_scopes+=1;stop(false);return
	_admitted_identity=identity;_admitted_events+=1;_admitted_dirty=_admitted_dirty or input_pending;stats.admission_events+=1
	# Cancellation never waits for a frame or executes a path solve. Keep the
	# existing opposing-key preservation in update_input's zero-flags branch.
	var released:=held.is_empty() if not cx_drive_begin.is_null() else drive_flags(current)==0
	if released:
		update_input()
func _input_scope_continues(current: Dictionary,serial: int)->bool:
	if not frame_input_admission and cx_drive_begin.is_null():return true
	if serial!=_stop_generation:return false
	var observed:=context()
	if observed.is_empty() or str(observed.identity)!=str(current.identity) or int(observed.id)!=int(current.id) or not is_same(observed.state,current.state):
		stats.admission_stale_scopes+=1;stop(false);return false
	if not enabled():stop();return false
	return true
func set_key_bindings(value) -> void:
	if is_instance_valid(key_bindings):
		if key_bindings.changed.is_connected(binding_changed): key_bindings.changed.disconnect(binding_changed)
		if key_bindings.capture_changed.is_connected(binding_capture): key_bindings.capture_changed.disconnect(binding_capture)
		if key_bindings.gameplay_suspension_changed.is_connected(binding_capture): key_bindings.gameplay_suspension_changed.disconnect(binding_capture)
	key_bindings=value
	if is_instance_valid(key_bindings):
		key_bindings.changed.connect(binding_changed); key_bindings.capture_changed.connect(binding_capture)
		key_bindings.gameplay_suspension_changed.connect(binding_capture)
	stop()
func binding_changed() -> void: stop()
func binding_capture(active: bool) -> void:
	if active: stop()
var stats:={"drive":0,"ready_waypoints":0,"stop":0,"turn":0,"stale_scopes":0,"previews":0,"preview_ticks":0,"acks":0,"stale_acks":0,"admission_events":0,"admission_flushes":0,"admission_flush_events":0,"admission_coalesced_events":0,"admission_cancelled_events":0,"admission_frame_guard":0,"admission_stale_scopes":0,"admission_peak_events":0}
func context() -> Dictionary:
	return context_query.call() if context_query.is_valid() else {}
func enabled() -> bool:
	var focus:=get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit",false)): return false
	return (not is_instance_valid(key_bindings) or not key_bindings.blocked()) and (not require_focus or get_window().has_focus())
func stop(send_stop: bool=true) -> void:
	var current:=context()
	if not send_stop or current.is_empty(): cx_drive_stats={}
	elif not cx_drive_begin.is_null() and not owner_identity.is_empty():
		if str(current.identity)!=owner_identity: cx_drive_stats={}
		elif _cx_stepping:
			_cx_release_pending=true
		else:
			# Focus and UI capture can retire movement with no physical key-up.
			held.clear(); physical_held.clear(); walking=false
			input_pending=true
			_update_input_scoped(current,-1)
			return
	_clear_input(current,send_stop)

func _clear_input(current: Dictionary,send_stop: bool) -> void:
	_stop_generation+=1
	_set_camera_drive_heading(-1)
	if (moving or last_flags!=0) and not current.is_empty() and str(current.identity)==owner_identity and end_prediction.is_valid(): end_prediction.call(current.id)
	if moving and send_stop and not current.is_empty() and str(current.identity)==owner_identity:
		moving=false
		_request_stop(current)
	stats.admission_cancelled_events+=_admitted_events;_admitted_identity="";_admitted_events=0;_admitted_dirty=false
	held.clear(); physical_held.clear(); walking=false; moving=false; last_flags=0; last_sent=-INF; preview_at=-INF; input_pending=false; owner_identity=""; accepted_serial=-1
	_forward_ready_at_us=-1
func _request_stop(current: Dictionary) -> bool:
	if not request(current, {"operation":"stop"}):
		push_error("The movement sender rejected the stop request")
		return false
	stats.stop += 1
	return true

func request(current: Dictionary,value: Dictionary) -> bool:
	value.merge({"kind":"drive","actorId":current.id})
	request_serial+=1; value.requestId=request_serial; value.lifetime=int(current.state.get("lifetime",0))
	if not transmit.is_valid(): return false
	var accepted: Variant=transmit.call(value)
	return cx_drive_begin.is_null() or (accepted is bool and accepted)
# UpdateDriveMode reads the six held slots and the walk key separately,
# before the stock sender encodes mutually exclusive directions.
func drive_keys() -> PackedInt32Array:
	return PackedInt32Array([int(held.has(KEY_W)), int(held.has(KEY_S) or held.has(KEY_DOWN)),
			int(held.has(KEY_A) or held.has(KEY_LEFT)), int(held.has(KEY_D) or held.has(KEY_RIGHT)),
			int(held.has(KEY_Q)), int(held.has(KEY_E))])
func drive_walk() -> int:
	return int(held.has(KEY_UP))
func drive_flags(current: Dictionary) -> int:
	if not cx_drive_begin.is_null(): return last_flags
	if physical_held.is_empty(): return Driver.flags(held,walking)
	return _stock_flags(current,drive_keys(),drive_walk())

func _stock_flags(current: Dictionary,keys: PackedInt32Array,walk: int) -> int:
	var forward:=0
	if keys[0]:
		forward=1 if current.get("force_walk",false) or (physical_held.is_empty() and walking) else 3
	elif walk:
		forward=1
	elif keys[1]:
		forward=2
	var turn:=keys[2]-keys[3]
	var strafe:=keys[4]-keys[5]
	return forward | 4*int(strafe>0) | 8*int(strafe<0) | 16*int(turn>0) | 32*int(turn<0)
func abort_mapped_translation(current: Dictionary) -> void:
	# 0x1406ed720 sends the abort on the release edge, before the held tick
	# can resume another direction. Retire previews and ACKs from the old drive.
	var identity:=str(current.identity)
	if (not owner_identity.is_empty() and owner_identity!=identity) or (not _admitted_identity.is_empty() and _admitted_identity!=identity):
		stop(false);return
	retire_mapped_drive(current)
	_request_stop(current)
	minimum_serial=request_serial+1
func retire_mapped_drive(current: Dictionary) -> void:
	_stop_generation+=1
	_set_camera_drive_heading(-1)
	moving=false;last_flags=0;last_sent=-INF;preview_at=-INF
	minimum_serial=request_serial+1
	if end_prediction.is_valid(): end_prediction.call(int(current.id))
func key(code: int,pressed: bool,modifiers: bool=false,admit_only: bool=false) -> bool:
	if code==KEY_SHIFT:
		walking=pressed; _update_from_event(admit_only); return false
	if code not in [KEY_W,KEY_S,KEY_A,KEY_D,KEY_Q,KEY_E,KEY_UP,KEY_DOWN,KEY_LEFT,KEY_RIGHT]: return false
	if not pressed:
		if not held.has(code): return false
		held.erase(code)
		if code==KEY_W or code==KEY_UP: _forward_ready_at_us=-1
		_update_from_event(admit_only); return true
	if modifiers or context().is_empty() or not enabled(): return false
	var focus:=get_viewport().gui_get_focus_owner()
	if code in [KEY_UP,KEY_DOWN,KEY_LEFT,KEY_RIGHT] and (focus is BaseButton or focus is Range or focus is ItemList or focus is Tree or focus is TabBar): return false
	held[code]=true
	if code==KEY_W or code==KEY_UP: _forward_ready_at_us=Time.get_ticks_usec()
	input_pending=true; _update_from_event(admit_only)
	return true
func _input(event: InputEvent) -> void:
	if mouse_input.is_valid() and mouse_input.call(event):
		get_viewport().set_input_as_handled()
		return
	if not event is InputEventKey: return
	if is_instance_valid(key_bindings):
		# CX's native chord dispatcher gets first refusal before the same
		# physical key can start movement or reach other world shortcuts.
		if event.pressed and interact_press.is_valid() and enabled() \
				and interact_press.call(key_bindings.physical(event), event.echo):
			get_viewport().set_input_as_handled()
			return
		if tab_key.is_valid() and tab_key.call(event, enabled()):
			get_viewport().set_input_as_handled()
			return
		if mapped_input(event,frame_input_admission): get_viewport().set_input_as_handled()
		return
	var code:=int(event.physical_keycode) if event.physical_keycode!=0 else int(event.keycode)
	if event.pressed and code!=KEY_SHIFT: walking=event.shift_pressed
	if key(code,event.pressed,event.ctrl_pressed or event.alt_pressed or event.meta_pressed,frame_input_admission): get_viewport().set_input_as_handled()
func mapped_input(event: InputEventKey,admit_only: bool=false) -> bool:
	var code: int=key_bindings.physical(event)
	if not cx_drive_begin.is_null() and event.pressed and event.echo:
		return physical_held.has(code)
	if not event.pressed and physical_held.has(code):
		var current:=context()
		if current.is_empty(): stop(false);return true
		var released: int=physical_held[code]
		physical_held.erase(code); held.clear()
		for canonical in physical_held.values(): held[int(canonical)]=true
		if released==KEY_UP: _forward_ready_at_us=-1
		# CX sees the last release before the stock stop, including movement
		# carried by a turn key. A partial release still precedes the next tick.
		if released in TRANSLATION_KEYS and (cx_drive_begin.is_null() or (moving and not held.is_empty())):
			abort_mapped_translation(current)
		if released==KEY_W: _forward_ready_at_us=-1
		input_pending=true; _update_from_event(admit_only); return true
	if key_bindings.blocked() or not enabled(): return false
	if not event.pressed or context().is_empty(): return false
	var action: int=key_bindings.action(event,DRIVE_ACTIONS,true)
	var canonical: int=DRIVE_KEYS.get(action,0)
	if canonical==0: return false
	var focus:=get_viewport().gui_get_focus_owner()
	if code in [KEY_UP,KEY_DOWN,KEY_LEFT,KEY_RIGHT] and (focus is BaseButton or focus is Range or focus is ItemList or focus is Tree or focus is TabBar): return false
	physical_held[code]=canonical; held[canonical]=true
	if canonical==KEY_W or canonical==KEY_UP: _forward_ready_at_us=Time.get_ticks_usec()
	input_pending=true; _update_from_event(admit_only); return true
func update_input(now_ms: float=-1) -> void:
	var current:=context()
	if current.is_empty() or not enabled(): stop(); return
	if not owner_identity.is_empty() and owner_identity!=str(current.identity): stats.stale_scopes+=1; stop(false); return
	_update_input_scoped(current,now_ms)

func _stock_ready_waypoint(current: Dictionary,flags: int,now_us: int,facing: Vector3) -> Variant:
	if current.get("ready_waypoint_mode",0)!=2 or not ready_waypoint_ground.is_valid(): return null
	var position: Vector3=current.state.position
	var offset: Vector3
	if flags&1:
		var elapsed:=now_us-_forward_ready_at_us
		if _forward_ready_at_us<0 or elapsed<0 or elapsed>=50: return null
		# Stock normalizes the negated forward vector before subtracting half.
		offset=-DrivePreview.native_normalized(-facing)*0.5
	elif flags&2:
		var target_id: int=current.get("ready_waypoint_target_id",INVALID_OBJECT)
		if target_id==INVALID_OBJECT or not ready_waypoint_target.is_valid(): return null
		var target: Variant=ready_waypoint_target.call(int(current.id),target_id)
		if not target is Vector3 or not target.is_finite() or Motion.length32(target-position)>2.0: return null
		offset=-DrivePreview.native_normalized(facing)*0.5
	elif flags&4:
		offset=DrivePreview.native_normalized(Vector3(-facing.y,facing.x,facing.z))*0.5
	elif flags&8:
		offset=DrivePreview.native_normalized(Vector3(facing.y,-facing.x,facing.z))*0.5
	else:
		return null
	var grounded: Variant=ready_waypoint_ground.call(int(current.id),position+offset,position.z)
	return grounded if grounded is Vector3 and grounded.is_finite() else null

func _update_input_scoped(current: Dictionary,now_ms: float) -> void:
	# Both entry points validate the live input owner before scheduling.
	# The calls after transmit/preview still verify synchronous changes.
	if owner_identity.is_empty(): minimum_serial=request_serial+1
	owner_identity=str(current.identity)
	if cx_drive_begin.is_null() and cx_drive_end.is_null():
		_schedule_input(current,now_ms,{})
		return
	if not cx_drive_begin.is_valid() or not cx_drive_end.is_valid():
		push_error("Camera drive lost its native callbacks")
		cx_drive_stats={}
		_clear_input(current,true)
		return
	# UpdateDriveMode owns the slots for exactly this step. Neither the
	# stock sender nor the preview changes the physical held keys.
	_cx_stepping=true
	var step: Dictionary=cx_drive_begin.call(current,drive_keys(),drive_walk(),input_pending)
	if step.is_empty():
		# The camera's subject can disappear before the controlled player.
		# Only that same, still live player may receive a final stop.
		var live:=context()
		var same: bool=live.get("identity")==current.identity and live.get("id")==current.id and is_same(live.state,current.state)
		cx_drive_stats={}
		_clear_input(live,same and moving)
	else:
		var sent:=_schedule_input(current,now_ms,step)
		cx_drive_stats=cx_drive_end.call(current,sent)
		if cx_drive_stats.is_empty(): stop(false)
	_cx_stepping=false
	if _cx_release_pending:
		_cx_release_pending=false
		var observed:=context()
		if observed.get("identity")==current.identity and is_same(observed.state,current.state):
			input_pending=true
			_update_input_scoped(observed,-1)

func _schedule_input(current: Dictionary,now_ms: float,step: Dictionary) -> bool:
	var sent:=false
	if not step.is_empty() and step.abort and moving:
		abort_mapped_translation(current)
	if (not physical_held.is_empty() or not step.is_empty() and not held.is_empty()) and not current.get("drive_allowed",true):
		if last_flags!=0:
			if not step.is_empty() and moving: abort_mapped_translation(current)
			else: retire_mapped_drive(current)
			input_pending=true
		return false
	var stop_generation:=_stop_generation
	var native_active: bool=not step.is_empty() and step.active
	if native_active:
		current.state.orientation=step.direction
		current.state.targetOrientation=step.direction
		current.state.previewFacing=step.direction
	var flags:=drive_flags(current) if step.is_empty() else _stock_flags(current,step["keys"],step.walk)
	if flags==0:
		var keys:=held.duplicate(); var walk:=walking
		var physical_keys:=physical_held.duplicate()
		_clear_input(current,true)
		held=keys; walking=walk; physical_held=physical_keys
		# Turn-only mode can consume both turn slots while the camera is
		# still being turned. A focus change must release that same owner.
		if not step.is_empty() and not held.is_empty(): owner_identity=str(current.identity)
		return false
	var now:=Time.get_ticks_usec()/1000.0 if now_ms<0 else now_ms
	var turn_only:=(flags&15)==0
	var changed: bool=(input_pending if step.is_empty() else step.changed) or flags!=last_flags
	var send_due:=changed or now-last_sent>=(250 if turn_only else 500)
	var preview_due:=changed or send_due or now-preview_at>=250
	if not preview_due: return false
	var state: Dictionary=current.state; var forward: Vector3=state.orientation
	if send_due: last_sent=now
	if turn_only:
		_set_camera_drive_heading(-1)
		if send_due:
			if moving:
				if not _request_stop(current): return false
				if not _input_scope_continues(current,stop_generation):return false
			moving=false
			var turned:=DrivePreview.turn(forward,flags)
			if not request(current,{"operation":"turn","position":[turned.x,turned.y]}):
				push_error("The movement sender rejected the turn request")
				return false
			stats.turn += 1
			if not _input_scope_continues(current,stop_generation):return false
			if predict.is_valid(): predict.call(int(current.id),flags,-1)
	else:
		var camera_heading := _camera_heading(send_due) if step.is_empty() else int(step.tenths) if native_active else -1
		var heading:=camera_heading if camera_heading>=0 else int(round(fposmod(atan2(forward.y,forward.x)*180.0/PI,360)*10))%3600
		var position: Vector3=state.position
		var sequence := -1
		if reserve_stock_sequence.is_valid():
			sequence = int(reserve_stock_sequence.call(int(current.id)))
			if sequence < 0: return false
			if not _input_scope_continues(current,stop_generation): return false
		var waypoint: Variant
		if sequence >= 0 and current.get("ready_waypoint_mode",0)==2:
			var ready_facing := DrivePreview.wire_facing(camera_heading) if camera_heading >= 0 and not native_active else forward
			waypoint=_stock_ready_waypoint(current,flags,int(round(now*1000.0)),ready_facing)
			if not _input_scope_continues(current,stop_generation): return false
		if waypoint is Vector3:
			sent=request(current,{"operation":"ready-waypoint","position":[waypoint.x,waypoint.y,waypoint.z],"sequence":sequence})
			if not sent: return false
			if not _input_scope_continues(current,stop_generation): return sent
			state.driveSequence=sequence
			_set_camera_drive_heading(camera_heading)
			moving=true
			stats.ready_waypoints+=1
			last_flags=flags; input_pending=false; preview_at=now
			return sent
		if send_due or sequence < 0:
			var command := {"operation":"drive","position":[position.x,position.y],"heading":heading,"flags":flags,"transmit":send_due}
			if sequence >= 0: command.sequence = sequence
			sent=request(current,command) and send_due
			if send_due and not sent: return false
			if not _input_scope_continues(current,stop_generation): return sent
		else:
			# A local-only preview still supersedes its predecessor's worker.
			request_serial += 1
		if send_due:
			_set_camera_drive_heading(camera_heading)
			stats.drive+=1
		stats.preview_ticks+=1; moving=true
		if predict.is_valid():
			_preview_request_at=now
			var result: Dictionary=predict.call(int(current.id),flags,heading if not native_active and (send_due or camera_heading >= 0) else -1)
			if not _input_scope_continues(current,stop_generation):return sent
			if not result.is_empty() and not result.get("deferred",false):
				stats.previews+=1
				if result.has("resendFraction"): last_sent=now-(500000-int(Motion.f(float(result.resendFraction))*500000))/1000.0
		if sequence >= 0:
			# The caller stores +2d3 after the local prediction call.
			state.driveSequence = sequence
	if not _input_scope_continues(current,stop_generation):return sent
	last_flags=flags; input_pending=false
	preview_at=now
	return sent
func result(message: Dictionary) -> void:
	var current:=context()
	if current.is_empty() or not moving or owner_identity!=str(current.identity) or int(message.get("actorId",-1))!=int(current.id) or int(message.get("lifetime",-1))!=int(current.state.get("lifetime",0)) or int(message.get("requestId",-1))<maxi(accepted_serial,minimum_serial):
		stats.stale_acks+=1; return
	if message.has("sequence"):
		if not reserve_stock_sequence.is_valid():
			current.state.driveSequence = int(message.sequence)
		accepted_serial=int(message.requestId); stats.acks+=1
		# Wire acceptance cannot replace the locally published prediction byte.
		# It still establishes the released terminal correction's sent byte.
		if message.get("sent") is bool and message.sent:
			current.state.driveSentSequence=int(message.sequence)
			current.state.driveSentRequestId=int(message.requestId)
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_keyboard",began)
func _profile_process(_delta: float) -> void:
	if not frame_input_admission:update_input()
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if cx_hold_focus_release.is_valid() and cx_hold_focus_release.call(_release_focus.bind(owner_identity)): return
		stop()

func _release_focus(owner: String) -> void:
	if owner_identity == owner: stop()
