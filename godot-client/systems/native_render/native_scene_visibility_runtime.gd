extends RefCounted

const MotionFrameProfile=preload("res://systems/native_render/frame_profile.gd")
# Thin SessionWorld boundary adapter. Canonical entities stay in UI.text.objects
# and World.desired; local constructor fields stay in their physical cache.
# No per-frame world enumeration, renderer-driven construction or room hiding.
const Bridge=preload("res://systems/native_render/native_scene_visibility_bridge.gd")
const SessionClock = preload("res://systems/native_client_clock_runtime.gd")
const LocalFields=preload("res://systems/native_render/native_creature_visibility_fields.gd")
const Fog=preload("res://systems/native_render/native_tile_fog.gd")
const Lifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Scope=preload("res://systems/native_render/native_scene_visibility.gd")
const PlaceableShadows=preload("res://systems/native_render/native_placeable_shadow_blobs.gd")
const MAX_EVENTS:=512
const MAX_UNITS:=262144
var _client: WeakRef
var _world: WeakRef
var _connection:=-1
var _closed:=true
var _fields
var _bridge
var _placeable_shadows: PlaceableShadows
var _late_creature_scope_enabled := false
var _late_creature_shadows := false
var _fog
var _alloy_fog_error := ""
var _scope: Dictionary={}
var _area_scope: Array=[]
var _states: Array=[] # Native CNWCTile map states; no copied entity store.
var _width:=0
var _height:=0
var _flags:=0
var _pending: Array=[]
var _units:=0
var _serials: Dictionary={}
var _links: Array=[]
var _references: Dictionary={} # Only scoped lifetime tokens for retire hooks.
var _ports: Dictionary={}
var _initializer_seen:=false
var _issues: Array=[]
var stats:={"accepted_worlds":0,"queued":0,"accepted_events":0,"retired_events":0,"observations":0,"model_publications":0,"position_events":0,"world_scans":0,"unavailable":0,"area_bindings":0}
func _issue(reason: String) -> Dictionary:
	stats.unavailable+=1
	if _issues.size()<64 and not _issues.has(reason):_issues.append(reason)
	return {"available":false,"reason":reason}
func configure(client: Object,ports: Dictionary={}) -> Dictionary:
	if not _closed or not is_instance_valid(client) or not client.has_method("native_text_connection"):return _issue("native-visibility-client-unavailable")
	_client=weakref(client);_ports=ports.duplicate();_closed=false
	return {"available":true,"lazy":true}
func _live_client() -> Object:
	var client: Object=_client.get_ref() if _client!=null else null
	return client if not _closed and is_instance_valid(client) and client.get("closing")!=true else null
func _connection_current(value: Variant) -> bool:
	var client:=_live_client()
	return client!=null and value==_connection and client.call("native_text_connection")==_connection
func _ensure_connection() -> bool:
	var client:=_live_client()
	if client==null:return false
	var connection: Variant=client.call("native_text_connection")
	if not LocalFields.uint(connection):return false
	if int(connection)==_connection:return _fields!=null
	cleanup_connection();_connection=int(connection);_fields=LocalFields.new()
	return _fields.configure(_connection,_connection_current).available
func _known_objects(client: Object = null) -> Dictionary:
	if client == null: client = _live_client()
	if client == null: return Scope.MISSING_RECORD
	var ui: Variant = client.get(&"gameplay_ui")
	if not is_instance_valid(ui): return Scope.MISSING_RECORD
	var text: Variant = ui.get(&"text")
	if not is_instance_valid(text): return Scope.MISSING_RECORD
	var objects: Variant = text.get(&"objects")
	return objects if objects is Dictionary else Scope.MISSING_RECORD

func _known(id: int, client: Object = null) -> Dictionary:
	var source: Variant = _known_objects(client).get(id)
	return source if source is Dictionary else {}
func _world_current(client: Object = null) -> Node:
	var borrowed := client != null
	if not borrowed: client = _live_client()
	var world: Node=_world.get_ref() if _world!=null else null
	if client==null or not is_instance_valid(world) or client.get("world")!=world or world.get("closed")==true or world.get("retiring")==true:return null
	if borrowed: return world if client.call("native_text_connection") == _connection else null
	if not _connection_current(_connection):return null
	return world
func _checked_scope(scope: Dictionary,world: Node) -> bool:
	# The bridge has validated its own world and controlled lifetime.
	# The client and UI object store can independently change underneath it.
	if _world == null or _world.get_ref() != world or not is_same(scope,_scope): return false
	var client := _live_client()
	if client == null or client.get("world") != world or client.call("native_text_connection") != _connection: return false
	return Lifetime.matches(_known(int(scope.controlled_id),client),scope.controlled_lifetime)

func _scope_current(scope: Dictionary,world: Node=null) -> bool:
	# Only the session's pure connection reader lets us reuse the same client
	# through this check. Reentrant ports still reacquire after callbacks.
	var client: Object
	if world==null:
		if _ports.get("scope_current_is_pure") == true:
			client = _live_client()
			if client == null: return false
		world = _world_current(client)
	if world==null or (not is_same(scope,_scope) and scope!=_scope) or world.get("generation")!=scope.area_generation or world.get("area_id")!=scope.area_id or world.get("controlled_id")!=scope.controlled_id:return false
	return Lifetime.matches(_known(int(scope.controlled_id),client),scope.controlled_lifetime)
func _link(owner: Object,signal_name: String,callback: Callable) -> void:
	if is_instance_valid(owner) and owner.has_signal(signal_name) and not owner.is_connected(signal_name,callback):
		owner.connect(signal_name,callback);_links.append({"owner":weakref(owner),"signal":signal_name,"callback":callback})
func _disconnect() -> void:
	for link in _links:
		var owner: Object=link.owner.get_ref()
		if is_instance_valid(owner) and owner.is_connected(link.signal,link.callback):owner.disconnect(link.signal,link.callback)
	_links.clear()
func _retire_world() -> void:
	var retired_world: Node3D = _world.get_ref() if _world != null and _bridge != null else null
	var retired_generation: int = _scope.get("area_generation", -1)
	var notify_creature_scope := _late_creature_scope_enabled
	_disconnect()
	if _placeable_shadows != null:
		_placeable_shadows.close()
		_placeable_shadows = null
	_late_creature_shadows = false
	_late_creature_scope_enabled = false
	var retire_shadowblob: Variant = _ports.get("shadowblob_retire")
	if _bridge != null and retire_shadowblob is Callable and retire_shadowblob.is_valid():
		retire_shadowblob.call(_scope.duplicate(true))
	if _bridge!=null:
		_bridge.close()
		var client:=_live_client()
		if client!=null and is_instance_valid(retired_world) and client.has_method("native_tab_reveal_scope_retired"):
			client.call("native_tab_reveal_scope_retired",retired_world)
	if _fog!=null:_fog.close()
	_bridge=null;_fog=null;_world=null;_scope={};_references.clear()
	_alloy_fog_error = ""
	if notify_creature_scope and is_instance_valid(retired_world):
		_notify_stock_creature_shadow_scope(retired_world, retired_generation, false)

func _shadowblob(id: int, lifetime: Array, operation: Dictionary) -> Dictionary:
	if not _scope_current(_scope):
		return {"available": false, "reason": "shadowblob-world-retired"}
	if _placeable_shadows != null:
		var world := _world_current()
		var source: Dictionary = world.get("desired").get(id, {}).get("object", {})
		if _placeable_shadows.accepts(source):
			return _placeable_shadows.reveal_hook(id, lifetime, operation)
	var owner: Variant = _ports.get("shadowblob")
	if not owner is Callable or not owner.is_valid():
		return {"available": false, "reason": "shadowblob-owner-unavailable"}
	var result: Variant = owner.call(_world_current(), _scope.duplicate(true), id, lifetime, operation)
	return result if result is Dictionary else {"available": false, "reason": "shadowblob-owner-response-unavailable"}
func lifecycle(event: Dictionary) -> Dictionary:
	if not _ensure_connection():return _issue("native-lifecycle-connection-unavailable")
	# The SessionWorld caller owns admitted raw-clock-protocol scope fences.
	# This path is independent of optional native clock sampling/availability.
	return _fields.accepted_lifecycle(event)
func accepted_lifecycle(event: Dictionary) -> Dictionary:return lifecycle(event)
func receive(frame: Dictionary) -> bool:
	if not _ensure_connection() or frame.get("connection")!=_connection:return false
	var kind: String=str(frame.get("kind"))
	if kind not in ["raw-tile-visibility","raw-creature-visibility-permission"] or not LocalFields.uint(frame.get("serial"),9007199254740991):return false
	if int(frame.serial)<=int(_serials.get(kind,-1)):return false
	var units:=1
	if kind=="raw-tile-visibility":
		if Scope.wire_scope(frame).is_empty() or not frame.get("change") is Dictionary:return false
		var payload: Variant=frame.change.get("bytes",frame.change.get("points"))
		if not payload is Array and not payload is PackedByteArray:return false
		units=payload.size()
	else:
		if not frame.get("permission") is bool or not frame.get("field114") is bool:return false
		if frame.get("actorId")!=null and (not LocalFields.uint(frame.actorId) or not LocalFields.valid_token(frame.get("lifetime"))):return false
		# Native permission is connection-global and the raw frame captures its
		# exact recipient. Area advancement cannot retire the global write or
		# silently redirect stats114 to today's controlled character.
		var applied: Dictionary=_fields.receive(frame)
		if applied.get("available")==true:
			_serials[kind]=int(frame.serial);stats.accepted_events+=1
			if applied.get("recipient_available")!=true:_issue("native-permission-recipient-physical-owner-unavailable")
			return true
		_issue("native-permission-event-unavailable/"+str(applied.get("reason")));return false
	if not LocalFields.uint(frame.get("generation")) or not LocalFields.uint(frame.get("areaId")):return false
	if _pending.size()>=MAX_EVENTS or _units+units>MAX_UNITS:_issue("native-visibility-queue-capacity");return false
	_serials[kind]=int(frame.serial);_pending.append({"frame":frame.duplicate(true),"units":units});_units+=units;stats.queued+=1;return true
func _event_scope(frame: Dictionary) -> String:
	# The wire lifetime contains JSON floats; the owned scope contains integers.
	# Compare the established typed projection, not raw heterogeneous Arrays.
	var incoming:=Scope.wire_scope(frame)
	if incoming.is_empty() or incoming.connection_epoch!=_connection:return "retired"
	if _bridge==null or _scope.is_empty():return "wait"
	if incoming.area_generation<_scope.area_generation:return "retired"
	if incoming.area_generation>_scope.area_generation:return "wait"
	if incoming.area_id!=_scope.area_id:return "retired"
	if incoming.controlled_id!=_scope.controlled_id or incoming.controlled_lifetime!=_scope.controlled_lifetime:return "retired"
	return "current"
func _drain() -> void:
	# Only accepted-world-end calls this. A fresh raw operation must never run
	# against the prior coalesced world's old positions/lifetimes.
	var batch:=_pending;_pending=[];var remaining:=_units;_units=0
	for index in batch.size():
		var item: Dictionary=batch[index];var frame: Dictionary=item.frame;var current:=_event_scope(frame)
		if current=="wait":_pending=batch.slice(index)+_pending;_units+=remaining;return
		remaining-=int(item.units)
		if current=="retired":stats.retired_events+=1;continue
		var result: Dictionary={}
		if frame.kind=="raw-tile-visibility":result=_bridge.receive_wire(frame)
		else:result=_fields.receive(frame)
		if result.get("available")==true:stats.accepted_events+=1
		else:_issue("native-event-lower-unavailable/"+str(result.get("reason","unknown")))
	if not _scope.is_empty() and _fields!=null:_fields.controlled_changed(_scope.controlled_id,_scope.controlled_lifetime)
func _player_info() -> Dictionary:
	if _scope.is_empty():return {"available":false}
	var source:=_known(int(_scope.controlled_id));var state: Variant=source.get("playerState")
	if not state is Dictionary:return {"available":false,"reason":"native-player-info-owner-unavailable"}
	var visibility: Variant=state.get("visibility")
	if not visibility is Dictionary:return {"available":false,"reason":"received-perception-list-unavailable"}
	return {"available":true,"present":true,"visibility":visibility}
# Only the runtime supplies these direct readers. Snapshot rows and the
# local creature field owner are current at the call, including re-entry.
func _fade_perception() -> Variant:
	if _scope.is_empty(): return null
	var state: Variant = _known(int(_scope.controlled_id)).get("playerState")
	return state.get("visibility") if state is Dictionary else null

func _fade_creature_state(id: int, lifetime: Array) -> int:
	var source := _known(id)
	if _fields == null or not Lifetime.matches(source,lifetime): return -1
	return _fields.fade_state(source,lifetime)

func _checked_fade_state(id: int, lifetime: Array) -> int:
	if _fields == null: return -1
	if _fields.get_script() != LocalFields: return _fade_creature_state(id,lifetime)
	return _fields.checked_fade_state(id,lifetime,_connection,_connection_current)

func _creature_fields(id: int,lifetime: Array) -> Dictionary:
	var source:=_known(id)
	if _fields==null or Lifetime.token(source)!=lifetime:return {"available":false}
	_fields.bind(source)
	return _fields.fields(id,lifetime)
func _shadow_detail() -> Variant:
	var client:=_live_client();var settings: Variant=client.get("render_settings") if client!=null else null
	return settings.get("creature_shadow_detail") if is_instance_valid(settings) else null
func _fade_timing(settled: bool = false) -> Dictionary:
	var client:=_live_client();var clock: Variant=client.get("native_clock_runtime") if client!=null else null
	if not is_instance_valid(clock) or not clock.has_method("reveal_timing"):return {"available":false}
	# Only these concrete owners have callback-free primary snapshot reads.
	# A custom runtime or service keeps its original, observable clock call.
	if clock.get_script() == SessionClock and clock.ready and is_instance_valid(clock.services) \
			and clock.services.get_script() == SessionClock.Services:
		return clock.services.scene_fade_timing(clock.current_frame,settled)
	var result: Variant=clock.call("reveal_timing")
	return result if result is Dictionary else {"available":false}

# The backend owns the received CNWCTile states even before terrain exists.
# Bind the current values once per active grid, then send the ordered setters
# directly. CX resolves the tile position and owns all reveal state.
func alloy_exploration_current(world: Node) -> bool:
	return _bridge != null and world == _world_current() and _scope_current(_scope, world)

func publish_alloy_exploration(world: Node, generation: int) -> String:
	if not is_instance_valid(world) or not world.get_meta(&"alloy_world_output", false) \
			or not alloy_exploration_current(world) or _scope.area_generation != generation:
		return "Stale Alloy exploration scope"
	var terrain = world.get("terrain")
	if not is_instance_valid(terrain) or not terrain.alloy_tiles_ready \
			or terrain._alloy_generation != generation or terrain.closed:
		return "Missing active terrain for Alloy exploration"
	if not _alloy_fog_error.is_empty(): return _alloy_fog_error
	if terrain.alloy_exploration_bound: return ""
	if int(terrain.definition.width) != _width or int(terrain.definition.height) != _height \
			or _states.size() != _width * _height:
		return "Mismatched Alloy exploration grid"
	if (_flags & 3) != 0:
		for index in _states.size():
			_alloy_fog_error = ClassDB.class_call_static(&"NwnAlloy", &"set_fogged_by_war",
				generation, index, int(_states[index] == 0))
			if not _alloy_fog_error.is_empty(): return _alloy_fog_error
	terrain.alloy_exploration_bound = true
	return ""

func _tile_fog(event: Dictionary) -> bool:
	var world := _world_current()
	if is_instance_valid(world) and world.get_meta(&"alloy_world_output", false):
		if not _scope_current(_scope, world) or not _alloy_fog_error.is_empty(): return false
		var terrain = world.get("terrain")
		# apply_operation stores the new value in _states after this callback.
		if not is_instance_valid(terrain) or not terrain.alloy_exploration_bound: return true
		if terrain.closed or terrain._alloy_generation != _scope.area_generation: return false
		_alloy_fog_error = ClassDB.class_call_static(&"NwnAlloy", &"set_fogged_by_war",
			_scope.area_generation, int(event.tile_index), int(event.fogged))
		return _alloy_fog_error.is_empty()
	if _fog==null:_issue("native-draw-collected-tile-owner-unavailable/fog-kept-at-default1");return false
	return _fog.receive(event)

func _fog_available() -> bool:
	var world := _world_current()
	if not is_instance_valid(world) or not world.get_meta(&"alloy_world_output", false): return _fog != null
	var terrain = world.get("terrain")
	return is_instance_valid(terrain) and terrain.alloy_exploration_bound and _alloy_fog_error.is_empty()

func _tile_center(_index: int,x: int,y: int) -> Array:return [float(x*10+5),float(y*10+5)]
func _native_position(source: Dictionary) -> Array:
	var world:=_world_current();var id: int=int(source.get("id",-1))
	if world!=null:
		var motion: Variant=world.get("motion")
		if is_instance_valid(motion) and motion.get("objects") is Dictionary:
			var point: Variant=motion.get("objects").get(id,{}).get("position")
			if point is Vector3 and point.is_finite():return [point.x,point.y,point.z]
	var point: Variant=source.get("replicated",{}).get("position")
	return point if point is Array else []
func _observe(source: Dictionary,reason: String) -> Dictionary:
	if _bridge==null or not LocalFields.uint(source.get("id")):return _issue("native-observation-owner-unavailable")
	var id:=int(source.id);var world:=_world_current()
	if world==null or not world.get("desired").has(id):return {"available":true,"accepted":false}
	var lifetime := Lifetime.token(source)
	if source.get("objectType")==5:
		_fields.bind(source)
	# A state signal can precede accepted-world-end on initial disclosure.
	if source.get("objectType") in [5,6,9,10] and reason == "position" and _references.get(id) != lifetime:
		reason = "create"
	var result: Dictionary=_bridge.observe(source,_native_position(source),reason)
	if result.get("available")==true:_references[id]=lifetime;stats.observations+=1
	return result
func _programmed_reveal_written(id: int,lifetime: Array,instance: Node3D,setter: StringName,value: int) -> void:
	if _bridge==null or not _scope_current(_scope) or _references.get(id)!=lifetime:return
	var world:=_world_current()
	if world==null or world.get("instances").get(id)!=instance:return
	_bridge.observe_programmed_reveal(id,lifetime,instance,setter,value)

func _tab_reveal_phase_changed(id: int,lifetime: Array,instance: Node3D,phase: int) -> void:
	var world:=_world_current()
	if world==null or world.get("instances").get(id)!=instance or Lifetime.token(_known(id))!=lifetime:return
	var client:=_live_client()
	if client!=null and client.has_method("native_tab_reveal_changed"):
		client.call("native_tab_reveal_changed",world,id,instance,phase)

func _ready_signal(id: int,source: Dictionary,instance: Variant) -> void:
	var world:=_world_current()
	if world==null or _bridge==null or world.get("instances").get(id)!=instance:return
	var lifetime := Lifetime.token(source)
	if not Lifetime.matches(_known(id),lifetime):return
	var bridge = _bridge
	var began:=MotionFrameProfile.begin()
	var blob_owner := _placeable_shadows != null and _placeable_shadows.accepts(source)
	# An unobserved model may publish a reveal hook before model_ready. An
	# already observed stock model has no such intervening publication, so
	# model_ready alone can verify or capture its authored shadow baseline.
	if blob_owner and (_ports.get("scope_current_is_pure") != true or _references.get(id) != lifetime):
		bridge.capture_shadow_model(id,lifetime)
	MotionFrameProfile.finish("instance_ready_visibility_shadow_capture_ms",began)
	began=MotionFrameProfile.begin()
	if _references.get(id) != lifetime:
		_observe(source,"create" if source.get("objectType")==5 else "area-entry")
	MotionFrameProfile.finish("instance_ready_visibility_observe_ms",began)
	# The reveal hook can replace or retire world ownership synchronously.
	if bridge != _bridge or not Lifetime.matches(source,lifetime):return
	began=MotionFrameProfile.begin()
	var result: Dictionary=bridge.model_ready(id,lifetime,instance)
	if result.get("available")==true:stats.model_publications+=1
	MotionFrameProfile.finish("instance_ready_visibility_model_ms",began)
	if blob_owner and _placeable_shadows != null and bridge == _bridge and result.get("shadow_available") == true:
		began=MotionFrameProfile.begin()
		_placeable_shadows.model_ready(id,lifetime)
		MotionFrameProfile.finish("instance_ready_visibility_shadow_ms",began)
func _state_signal(_id: int,source: Dictionary) -> void:
	if _bridge!=null and _scope_current(_scope):_observe(source,"position")
func _removed_signal(id: int) -> void:
	# Render eviction/replacement is not entity destruction. Preserve native
	# fade/local fields if the canonical received entity is still present.
	var world:=_world_current()
	if _placeable_shadows != null:
		_placeable_shadows.model_removed(id)
	if world!=null and not world.get("desired").has(id) and _references.has(id):_bridge.remove(id,_references[id]);_references.erase(id)
func _tile_signal(index: int,instance: Variant) -> void:
	if _fog!=null and instance is Node3D:_fog.model_ready(index,instance)
func _motion_signal(rows: Array,emitter: WeakRef) -> void:
	# Sparse logical positions from the existing native simulation writer.
	# Bind the exact weak emitter: an earlier synchronous listener can replace
	# the World/Motion owner or reenter its update before our callback runs.
	var motion: Object=emitter.get_ref() if emitter!=null else null
	for value in rows:
		var world:=_world_current()
		if world==null or not _scope_current(_scope,world) or not is_instance_valid(motion) or world.get("motion")!=motion:return
		if not value is Dictionary or not LocalFields.uint(value.get("id")):continue
		var id:=int(value.id);var source:=_known(id)
		if not Lifetime.matches(source,_references.get(id)) or not world.get("desired").has(id):continue
		var point: Variant=value.get("native_position")
		if not point is Vector3 or not point.is_finite():continue
		# This guard belongs immediately before forwarding, inside emission.
		# Retained, physically replaced and superseded outer rows are invalid.
		if not motion.call("position_change_is_current",value):continue
		var blob_owner := _placeable_shadows
		var reveal_began:=MotionFrameProfile.begin()
		if _bridge!=null and not source.is_empty():
			_bridge.observe(source,point,"position",true)
			stats.position_events+=1
		MotionFrameProfile.finish("world_motion_visibility_observe_ms",reveal_began)
		if blob_owner != null and blob_owner == _placeable_shadows and is_instance_valid(motion) \
				and motion.call("position_change_is_current", value):
			var shadow_began:=MotionFrameProfile.begin()
			blob_owner.support_updated(id)
			MotionFrameProfile.finish("world_motion_visibility_blob_support_ms",shadow_began)
			if shadow_began>0:MotionFrameProfile.count("count_motion_visibility_blob_support",1)
func can_seed_creature_departure(id: int, instance: Node3D) -> bool:
	if not is_instance_valid(instance) or _bridge == null or not _scope_current(_scope) or not _references.has(id):
		return false
	return _bridge.can_seed_creature_departure(id,_references[id],instance)

func can_rebind_actor_shell(id: int, proof: Dictionary, instance: Node3D) -> bool:
	return _bridge != null and _scope_current(_scope) and _references.get(id) == proof.old_lifetime \
		and _bridge.can_rebind_actor_shell(id,proof.old_lifetime,instance)

func rebind_actor_shell(lease: Dictionary) -> bool:
	if _bridge == null or not _scope_current(_scope): return false
	var id: int = lease.id
	var proof: Dictionary = lease.proof
	if _references.get(id) != proof.old_lifetime or not Lifetime.matches(_known(id),proof.new_lifetime): return false
	if not _bridge.rebind_actor_shell(id,proof.old_lifetime,proof.new_lifetime,lease.instance): return false
	_references[id] = proof.new_lifetime.duplicate(true)
	return true

func accepted_world(data: Dictionary) -> Dictionary:
	if not _ensure_connection():return _issue("accepted-world-connection-unavailable")
	# Connection16 is a connection initialization fact. An unavailable area,
	# clock or map must not defer it or turn it into an area-local default.
	var ui: Variant=data.get("ui")
	if not _initializer_seen and ui is Dictionary:
		var initial: Variant=ui.get("gameMasterPermission")
		if initial is Dictionary and initial.get("source")=="native_connection_start_16":
			if _fields.initialize_connection_permission(initial).available:_initializer_seen=true
	var client:=_live_client();var world: Variant=client.get("world");var area: Variant=data.get("area")
	if not world is Node or world.get("closed")==true or world.get("retiring")==true or not area is Dictionary:return _issue("accepted-native-world-unavailable")
	var controlled: Variant=data.get("controlledId");var controlled_source:=_known(int(controlled)) if LocalFields.uint(controlled) else {}
	var scope:=Scope.scope_value({"connection_epoch":_connection,"area_generation":client.get("epoch"),"area_id":area.get("id"),"controlled_id":controlled,"controlled_lifetime":Lifetime.token(controlled_source)})
	var width: Variant=area.get("width");var height: Variant=area.get("height");var fields: Variant=area.get("fields")
	if scope.is_empty():return _issue("accepted-native-controlled-lifetime-scope-unavailable")
	if not Scope.Tiles._integer(width,1,65536) or not Scope.Tiles._integer(height,1,65536) or width*height>65536:return _issue("accepted-native-area-dimensions-unavailable")
	if not fields is Dictionary:return _issue("accepted-native-area-fields-unavailable")
	var flags: Variant=fields.get("8")
	if not Scope.Tiles._integer(flags,-2147483648,4294967295):return _issue("accepted-native-area-field8-unavailable")
	if world.get("generation")!=scope.area_generation or world.get("area_id")!=scope.area_id or world.get("controlled_id")!=scope.controlled_id:return _issue("accepted-native-world-scope-mismatch")
	var area_scope: Array=[_connection,scope.area_generation,scope.area_id]
	_fields.bind(controlled_source);_fields.controlled_changed(scope.controlled_id,scope.controlled_lifetime)
	# Raw-only recordings and disabled native clocks cannot complete a fade.
	# Retain fresh setters for later, but never blank the previously working
	# world with a partial reveal path or substitute GUI/OS time.
	var timing:=_fade_timing()
	if timing.get("available")!=true:return _issue("native-primary-world-clock-unavailable/reveal-not-applied")
	var fresh_tiles: bool=(int(flags)&3)==0 or _area_scope==area_scope and not _states.is_empty()
	if not fresh_tiles:
		for item in _pending:
			var frame: Dictionary=item.frame
			if frame.kind=="raw-tile-visibility" and Scope.wire_scope(frame)==scope:fresh_tiles=true;break
	if not fresh_tiles:return _issue("fresh-native-map-history-unavailable/reveal-not-applied")
	var fresh_world: bool=_world==null or _world.get_ref()!=world
	var rebound: bool=_scope!=scope or fresh_world
	if rebound:
		_retire_world();_world=weakref(world);_scope=scope
		if _area_scope!=area_scope:
			# Exact native area loader850120 first sets every map state0. This
			# is not the server UI automap's sticky snapshot or inferred LOS.
			_states=[];_states.resize(int(width)*int(height));_states.fill(0);_area_scope=area_scope
		_width=int(width);_height=int(height);_flags=int(flags)
		_bridge=Bridge.new()
		var bridge_ports := {"scope_current":_scope_current,"scope_current_reads_only":true,"scope_current_is_pure":_ports.get("scope_current_is_pure") == true,"tile_center":_tile_center,"stock_tile_grid":true,"tab_reveal_phase_changed":_tab_reveal_phase_changed,"player_info":_player_info,"creature_fields":_creature_fields,"native_shadow_detail":_shadow_detail,"fade_timing":_fade_timing,"tile_fog":_tile_fog}
		if bridge_ports.scope_current_is_pure:
			bridge_ports.checked_scope = _checked_scope
			bridge_ports.scene_fade_timing = _fade_timing
			bridge_ports.fade_perception = _fade_perception
			bridge_ports.fade_creature_state = _fade_creature_state
			bridge_ports.fade_objects = _known_objects
			bridge_ports.checked_fade_state = _checked_fade_state
		var placeable_shadows: bool = _ports.get("stock_placeable_shadowblobs") == true
		var creature_shadows: bool = _ports.get("stock_creature_shadowblobs") == true
		var late_option: Variant = _ports.get("stock_late_creature_shadowblobs")
		_late_creature_scope_enabled = (late_option.call() == true
			if late_option is Callable and late_option.is_valid() else late_option == true)
		if placeable_shadows or creature_shadows or _late_creature_scope_enabled or _ports.get("shadowblob") is Callable:
			bridge_ports.shadowblob = _shadowblob
		var bound: Dictionary=_bridge.configure(world,scope,{"width":_width,"height":_height,"flags":_flags,"states":_states},bridge_ports)
		if not bound.available:_bridge.close();_bridge=null;return bound
		_scope = _bridge._scope
		if placeable_shadows or creature_shadows:
			_placeable_shadows = PlaceableShadows.new()
			var initial_mode: Variant = _shadow_detail()
			_placeable_shadows.configure(world, _bridge, _scope_current.bind(scope.duplicate(true)),
				creature_shadows, placeable_shadows, initial_mode if initial_mode is int else -1)
		if placeable_shadows or creature_shadows or _late_creature_scope_enabled:
			for owner in [world.get("effects"), world.get("placeable_lights")]:
				if is_instance_valid(owner):
					_link(owner.get("assets"), "completed", _shadowblob_asset_ready)
		if not world.get_meta(&"alloy_world_output", false):
			_issue("native-draw-collected-tile-owner-unavailable/fog-kept-at-default1")
		_link(world,"instance_ready",_ready_signal);_link(world,"instance_state_changed",_state_signal);_link(world,"instance_removed",_removed_signal)
		_link(world.get("effects"),"native_reveal_written",_programmed_reveal_written)
		var motion: Variant=world.get("motion")
		if is_instance_valid(motion) and motion.has_method("position_change_is_current"):_link(motion,"positions_changed",_motion_signal.bind(weakref(motion)))
		var terrain: Variant=world.get("terrain")
		if is_instance_valid(terrain) and not world.get_meta(&"alloy_world_output", false):
			_link(terrain,"tile_published",_tile_signal)
		stats.area_bindings+=1
	var objects: Variant=data.get("objects")
	if not objects is Array:return _issue("accepted-native-object-boundary-unavailable")
	if rebound:
		# One cold scope bind visits the canonical World subset (including
		# unloaded actors), never a full-world scan on ordinary frames.
		stats.world_scans+=1
		var entry_reason := "area-entry" if fresh_world else "mode"
		for wanted in world.get("desired").values():
			if wanted is Dictionary and wanted.get("object") is Dictionary:_observe(wanted.object,entry_reason)
	else:
		if int(flags)!=_flags:_flags=int(flags);_bridge.set_area_flags(_flags)
		for source in objects:
			if source is Dictionary:_observe(source,"position" if _references.has(int(source.get("id",-1))) else "create")
	for value in data.get("removedObjectIds",[]):
		var id:=int(value)
		if _references.has(id):_bridge.remove(id,_references[id]);_references.erase(id)
	_drain()
	if rebound:
		for id in world.get("instances"):
			var source:=_known(int(id));_ready_signal(int(id),source,world.get("instances")[id])
		if _late_creature_scope_enabled and _scope_current(scope):
			_notify_stock_creature_shadow_scope(world, scope.area_generation, true)
	stats.accepted_worlds+=1;return {"available":true,"bound":true,"scope":_scope.duplicate(true),"fog_available":_fog_available()}
func position_changed(id: int,native_position: Array,explicit_setter: bool=true) -> void:
	if _bridge==null or not _scope_current(_scope):return
	var source:=_known(id)
	if source.is_empty():return
	_bridge.observe(source,native_position,"position",explicit_setter);stats.position_events+=1
func receive_movement(message: Dictionary) -> Dictionary:
	if _bridge==null or not _scope_current(_scope) or message.get("kind")!="movement" or message.get("connection")!=_connection or message.get("generation")!=_scope.area_generation or message.get("areaId")!=_scope.area_id or not message.get("records") is Array:return _issue("native-movement-visibility-scope-unavailable")
	var observed:=0
	for record in message.records:
		if not record is Dictionary or not LocalFields.uint(record.get("id")) or not record.get("changes") is Dictionary:return _issue("native-movement-record-unavailable")
		if not record.changes.has("position"):continue
		# The existing World.observe_movement already admitted this record.
		# Canonical received DTO may still lag until raw-world-end; resolve its
		# lifetime now, but read its native local position from the motion owner.
		var id:=int(record.id)
		var source:=_known(id)
		if source.is_empty() or not Lifetime.matches(source,_references.get(id)):continue
		# A received row can echo an earlier local setter. Only a change
		# in the admitted position establishes a second move here.
		position_changed(id,_native_position(source),false);observed+=1
	return {"available":true,"observed":observed,"source":"existing-admitted-movement-native-position-boundary"}
func advance() -> Dictionary:
	if _bridge == null: return {"available":false}
	# The stock bridge checks both its controlled entity and this session's
	# client and UI lifetime before consulting the clock.
	if not _bridge._checked_scope.is_valid() and not _scope_current(_scope):
		return {"available":false}
	return _bridge.advance()

func creature_wind_phase(id: int, instance: Node3D) -> int:
	var world := _world_current()
	if world == null or _bridge == null or not _references.has(id):
		return -1
	if not is_instance_valid(instance) or world.get("instances").get(id) != instance:
		return -1
	return _bridge.creature_wind_phase(id, _references[id], instance)
func _shadowblob_asset_ready(job: int, bundle: Dictionary) -> void:
	if _placeable_shadows != null:
		_placeable_shadows.asset_ready(job, bundle)

func _notify_stock_creature_shadow_scope(world: Node3D, generation: int, available: bool) -> void:
	var callback: Variant = _ports.get("stock_creature_shadow_scope_changed")
	if callback is Callable and callback.is_valid():
		callback.call(world, generation, available)

func set_stock_creature_shadow_scope(world: Node3D, generation: int, supported: bool) -> bool:
	if not _late_creature_scope_enabled or _bridge == null or not _scope_current(_scope) \
		or _world_current() != world or _scope.area_generation != generation:
		return false
	if supported:
		if _placeable_shadows != null:
			return _late_creature_shadows
		var mode: Variant = _shadow_detail()
		if not mode is int or mode not in [0, 1, 2]:
			return false
		_placeable_shadows = PlaceableShadows.new()
		_placeable_shadows.configure(world, _bridge, _scope_current.bind(_scope.duplicate(true)), true, false)
		_late_creature_shadows = true
		_placeable_shadows.change_mode(mode, _references)
		return true
	if _late_creature_shadows:
		# Restore the installed model's authored primary caster flags before
		# the acknowledged scope is withdrawn. Keep the user's setting.
		_placeable_shadows.change_mode(2, _references)
		_placeable_shadows.close()
		_placeable_shadows = null
		_late_creature_shadows = false
	return false

func shadow_detail_changed(_detail: Variant=null) -> void:
	if _bridge==null or not _scope_current(_scope):return
	var world:=_world_current()
	if _placeable_shadows != null and _detail is int:
		_placeable_shadows.change_mode(_detail, _references)
	# Explicit user option change only, never a per-frame installed-world scan.
	for id in world.get("instances"):
		if not _references.has(id):continue
		var source := _known(int(id))
		if _placeable_shadows != null and _placeable_shadows.accepts(source):continue
		_observe(source,"mode")
func receive_connection_permission(permission: bool) -> Dictionary:
	return _fields.receive_connection_permission(permission) if _ensure_connection() else {"available":false}
func snapshot() -> Dictionary:
	var limitations := ["native-D0-shadowblob-owner","native-render-owner-virtual8","positive-DM-AI-getter-and-GUI-owner"]
	var fog_available := _fog_available()
	if not fog_available: limitations.insert(2, "draw-collected-tile-owner")
	return {"closed":_closed,"connection":_connection,"scope":_scope.duplicate(true),"pending":_pending.size(),"units":_units,"tile_count":_states.size(),"tiles":_states.duplicate(),"references":_references.size(),"stats":stats.duplicate(),"issues":_issues.duplicate(),"fields":_fields.snapshot() if _fields!=null else {},"bridge":_bridge.snapshot() if _bridge!=null else {},"fog_available":fog_available,"limitations":limitations}
func cleanup_connection() -> void:
	_retire_world()
	if _fields!=null:_fields.close()
	_fields=null;_connection=-1;_states=[];_area_scope=[];_pending.clear();_units=0;_serials.clear();_initializer_seen=false
func close() -> void:
	cleanup_connection();_closed=true;_client=null;_ports.clear()
