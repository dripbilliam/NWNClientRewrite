extends RefCounted
# Boundary-driven presentation state/spatial membership, not an entity store.
# Root supplies canonical tiles, desired entities, actual instances and clock.
const Tiles = preload("res://systems/native_data/native_tile_visibility.gd")
const Query = preload("res://systems/native_data/native_tile_query.gd")
const Fade = preload("res://systems/native_render/visibility/reveal_fade.gd")
const Alpha = preload("res://systems/native_render/visibility/alpha_program.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const GoreModel = preload("res://systems/native_render/actor_gore_model.gd")
const Template = preload("res://systems/native_render/model_template.gd")
const FrameProfile = preload("res://systems/native_render/frame_profile.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
const MAX_ENTITIES := 8192
const MISSING_RECORD := {}
signal tab_reveal_phase_changed(id: int,lifetime: Array,instance: Node3D,phase: int)
var _world: WeakRef
var _scope: Dictionary = {}
var _callbacks: Dictionary = {}
var _scope_current_reads_only := false
var _scope_current_is_pure := false
var _tiles: Array = [] # Aliases Root's existing canonical tile state.
var _width := 0
var _height := 0
var _flags := 0
var _stock_tile_grid := false
var _stock_axis_bounds := {}
var _records: Dictionary = {}
var _buckets: Dictionary = {}
var _active: Dictionary = {}
# CNWCItem +0x26c. Settled items with a position write still have an AI
# visit, without becoming fades or requesting a new snapshot delta.
var _item_positions: Dictionary = {}
var _active_order: Array = []
var _active_order_dirty := false
var _active_order_added := false
var _profiling_advance := false
var _fade_batch_available := false
var _publish_alpha: Callable
var _publish_checked_alpha: Callable
var _stock_fade_inputs := false
var _resolve_alpha: Callable
var _resolve_alpha_facts: Callable
var _resolve_checked_facts: Callable
var _resolve_effect_word: Callable
var _serial := -1
var _order := 0
var _closed := true
var _issues: Array = []
var stats := {"raw_events":0,"stale_events":0,"scope_rejections":0,"tile_operations":0,"object_notifications":0,"position_updates":0,"item_position_queries":0,"item_position_reveals":0,"query_transitions":0,"fade_steps":0,"fade_order_rebuilds":0,"fade_order_filters":0,"fade_native_batches":0,"fade_native_steps":0,"fade_native_targets":0,"fade_native_target_refreshes":0,"fade_native_terminal_reads":0,"publications":0,"disclosure_presentation_fades":0,"publication_failures":0,"unavailable":0,"retired":0}

static func scope_value(value: Variant, read_only: bool = false) -> Dictionary:
	if not value is Dictionary: return {}
	var connection: Variant = value.get("connection_epoch")
	if not (connection is String and not connection.is_empty()) and not Tiles._integer(connection,0,4294967295): return {}
	var result := {"connection_epoch":connection if connection is String else int(connection)}
	for key in ["area_generation","area_id","controlled_id"]:
		if not Tiles._integer(value.get(key),0,4294967295): return {}
		result[key] = int(value[key])
	var normalized: Array = []
	if not valid_scope_token(value.get("controlled_lifetime"), normalized): return {}
	result.controlled_lifetime = normalized
	if read_only:
		for row: Array in normalized:
			row.make_read_only()
		normalized.make_read_only()
		result.make_read_only()
	return result

# Scope admission needs detached, normalized rows. A physical creature
# checking a live token needs only the same validation, without a copy.
static func valid_scope_token(token: Variant, normalized: Variant = null) -> bool:
	const KEYS := ["nativeLifetime","disclosureLifetime"]
	if not token is Array or token.size() != 2: return false
	for index in 2:
		var row: Variant = token[index]
		var key: String = KEYS[index]
		if not row is Array or row.size() != 3 or row[0] != key or not row[1] is bool: return false
		if row[1]:
			if not Tiles._integer(row[2],0,4294967295): return false
			if normalized != null: normalized.append([key,true,int(row[2])])
		elif row[2] == null:
			if normalized != null: normalized.append([key,false,null])
		else: return false
	# Missing native identity is unavailable, never an invented lifetime0.
	return token[0][1]

static func wire_scope(frame: Variant) -> Dictionary:
	if not frame is Dictionary or frame.get("kind") != "raw-tile-visibility" or not Tiles._integer(frame.get("connection"),0,4294967295): return {}
	return scope_value({"connection_epoch":frame.connection,"area_generation":frame.get("generation"),"area_id":frame.get("areaId"),"controlled_id":frame.get("actorId"),"controlled_lifetime":frame.get("lifetime")})

func _issue(reason: String, id: int = -1) -> Dictionary:
	stats.unavailable += 1
	if _issues.size() < 64: _issues.append({"reason":reason,"id":id})
	return {"available":false,"accepted":false,"reason":reason}

func configure(world: Node, scope: Variant, area: Dictionary, callbacks: Dictionary) -> Dictionary:
	if not _closed: return _issue("visibility-owner-already-configured")
	var normalized := scope_value(scope,true)
	if not is_instance_valid(world) or normalized.is_empty(): return _issue("world-scope-unavailable")
	if not Tiles._integer(area.get("width"),1,Tiles.MAX_TILES) or not Tiles._integer(area.get("height"),1,Tiles.MAX_TILES) or area.width * area.height > Tiles.MAX_TILES or not Tiles._integer(area.get("flags"),-2147483648,4294967295): return _issue("native-area-fields-unavailable")
	if not area.get("states") is Array or area.states.size() != int(area.width) * int(area.height): return _issue("canonical-tiles-unavailable")
	for value in area.states:
		if not Tiles._integer(value,-2147483648,2147483647): return _issue("canonical-tile-state-unavailable")
	for key in ["scope_current","tile_center","target_alpha","publish"]:
		if not callbacks.get(key) is Callable or not callbacks[key].is_valid(): return _issue("required-callback-unavailable/" + key)
	if (int(area.flags) & 3) != 0 and (not callbacks.get("tile_fog") is Callable or not callbacks.tile_fog.is_valid()): return _issue("native-tile-fog-callback-unavailable")
	_world = weakref(world)
	_scope = normalized
	_width = int(area.width)
	_height = int(area.height)
	_flags = int(area.flags)
	_stock_tile_grid = callbacks.get("stock_tile_grid") == true
	_tiles = area.states
	_callbacks = callbacks.duplicate()
	_scope_current_reads_only = callbacks.get("scope_current_reads_only") == true
	_scope_current_is_pure = callbacks.get("scope_current_is_pure") == true
	var resolve_alpha: Variant = callbacks.get("target_alpha_word")
	if _scope_current_is_pure and resolve_alpha is Callable and resolve_alpha.is_valid():
		_resolve_alpha = resolve_alpha
		var facts: Variant = callbacks.get("target_alpha_facts")
		var effect: Variant = callbacks.get("target_effect_word")
		if facts is Callable and facts.is_valid() and effect is Callable and effect.is_valid() \
				and ClassDB.class_exists(&"NwnParticleKernel") \
				and ClassDB.class_has_method(&"NwnParticleKernel",&"scene_fade_resolve_batch") \
				and ClassDB.class_has_method(&"NwnParticleKernel",&"scene_fade_resolve_target"):
			_resolve_alpha_facts = facts
			_resolve_effect_word = effect
	var publish_alpha: Variant = callbacks.get("publish_alpha_word")
	if _scope_current_is_pure and publish_alpha is Callable and publish_alpha.is_valid():
		_publish_alpha = publish_alpha
		var checked: Variant = callbacks.get("publish_checked_alpha")
		if checked is Callable and checked.is_valid():
			_publish_checked_alpha = checked
			_stock_fade_inputs = _resolve_alpha_facts.is_valid() and callbacks.get("stock_fade_inputs") == true
			var checked_facts: Variant = callbacks.get("checked_alpha_facts")
			if _stock_fade_inputs and checked_facts is Callable and checked_facts.is_valid():
				_resolve_checked_facts = checked_facts
	_fade_batch_available = _scope_current_is_pure and ClassDB.class_exists(&"NwnParticleKernel") and ClassDB.class_has_method(&"NwnParticleKernel", &"scene_fade_step_batch")
	_serial = -1
	_order = 0
	_closed = false
	return {"available":true,"accepted":true,"scope":_scope.duplicate(true)}

func _current() -> bool:
	var world: Node = _world.get_ref() if _world != null else null
	if _closed or not is_instance_valid(world): return false
	# The owning bridge only compares the private, immutable scope.
	var scope := _scope if _scope_current_reads_only else _scope.duplicate(true)
	var accepted: Variant = _callbacks.scope_current.call(scope)
	return accepted is bool and accepted and not _closed

func _source_current(id: int, lifetime: Array, checked_motion_world: Node = null) -> bool:
	return not _current_source(id,lifetime,checked_motion_world).is_empty()

func _current_source(id: int, lifetime: Array, world: Node = null) -> Dictionary:
	if world == null:
		if not _current(): return MISSING_RECORD
		world = _world.get_ref()
	var desired: Variant = world.get(&"desired")
	if not desired is Dictionary: return MISSING_RECORD
	var row: Variant = desired.get(id)
	if not row is Dictionary: return MISSING_RECORD
	var source: Variant = row.get("object")
	if not source is Dictionary or source.get("replicationRemoved",false): return MISSING_RECORD
	# The expected IDs are uint32, exactly representable by JSON doubles.
	# Comparing to them also rejects fractional and non-finite values.
	var source_id: Variant = source.get("id")
	if id < 0 or id > 4294967295 or not (source_id is int or source_id is float) or source_id != id: return MISSING_RECORD
	var area_id: Variant = source.get("areaId")
	if (area_id is int or area_id is float) and area_id == _scope.area_id and Lifetime.matches(source,lifetime):
		return source
	return MISSING_RECORD

func _record_current(id: int, record: Dictionary) -> bool:
	return is_same(_records.get(id),record) and _source_current(id,record.lifetime)

func _instance(record: Dictionary) -> Node3D:
	var instance: Node3D = record.instance.get_ref() if record.instance is WeakRef else null
	return instance if is_instance_valid(instance) and instance.get("retired") != true else null

func _publish(id: int, record: Dictionary, command: Dictionary) -> bool:
	if not _record_current(id,record): return false
	var trace := Trace.begin("visibility.publish", id, record.lifetime[0][2], -1, -1,
		str(command.get("kind", "")), "native_scene_visibility.gd:_publish") if Trace.active else 0
	var accepted: Variant = _callbacks.publish.call(id,record.lifetime.duplicate(true),command.duplicate(true))
	if trace: Trace.end(trace, "applied" if accepted == true else "rejected")
	stats.publications += 1
	if not accepted is bool or not accepted:
		stats.publication_failures += 1
		_issue("native-visibility-command-unavailable/" + str(command.get("kind")),id)
		return false
	return _record_current(id,record)

func _publish_alpha_word(id: int, record: Dictionary, word: int, checked: bool = false) -> bool:
	if not _publish_alpha.is_valid():
		return _publish(id,record,{"kind":"set_alpha","scope":255,"alpha_word":word})
	# A native interpolating step has just checked the complete scope and
	# object lifetime. Only local stores separate that fence from the setter.
	var borrowed := checked and _publish_checked_alpha.is_valid()
	var accepted: Variant
	var trace := Trace.begin("visibility.publish", id, record.lifetime[0][2], -1, -1, "set_alpha",
		"native_scene_visibility.gd:_publish_alpha_word") if Trace.active else 0
	if borrowed:
		accepted = _publish_checked_alpha.call(id,record.lifetime,word)
	else:
		if not _record_current(id,record):
			if trace: Trace.end(trace, "invalidated")
			return false
		accepted = _publish_alpha.call(id,record.lifetime,word)
	if trace: Trace.end(trace, "applied" if accepted == true else "rejected")
	stats.publications += 1
	if accepted != true:
		stats.publication_failures += 1
		_issue("native-visibility-command-unavailable/set_alpha",id)
		return false
	# Both bridge paths revalidate after the setter. The checked bridge
	# also guarantees source validity, but a nested callback might have
	# replaced this record even if the lifetime matches again.
	return is_same(_records.get(id),record) if borrowed else _record_current(id,record)

func _target(id: int, record: Dictionary, revealed: int) -> Variant:
	var revision: int = record.revision
	if _resolve_alpha.is_valid():
		var word: Variant = _resolve_alpha.call(id,record.lifetime,revealed)
		if not _record_current(id,record) or record.revision != revision: return null
		return word if word is int and word >= 0 and word <= Alpha.UINT32_MAX else null
	var result: Variant = _callbacks.target_alpha.call(id,record.lifetime.duplicate(true),revealed)
	if not _record_current(id,record) or record.revision != revision: return null
	if not result is Dictionary or result.get("available") != true or not Tiles._integer(result.get("alpha_word"),0,4294967295): return null
	return int(result.alpha_word)

func _update_active(id: int, record: Dictionary) -> void:
	# A synchronous opacity callback can retire or replace the record.
	if not is_same(_records.get(id),record): return
	if not record.get("disclosure_fade_pending",false) and (record.opacity_pending != null or record.fade.status != record.fade.desired):
		if not _active.has(id):
			_active[id] = true
			_active_order_dirty = true
			_active_order_added = true
	elif _active.erase(id):
		_active_order_dirty = true

func _notify_tab_reveal_phase(id: int,record: Dictionary) -> void:
	var instance:=_instance(record)
	if instance!=null:tab_reveal_phase_changed.emit(id,record.lifetime,instance,int(record.fade.status))

func observe_programmed_reveal(id: int,lifetime: Array,instance: Node3D,setter: StringName,value: int,installed_current: bool=false) -> void:
	var record: Dictionary=_records.get(id,{})
	if record.is_empty() or record.lifetime!=lifetime or not _record_current(id,record):return
	if value not in [0,1]:return
	var awaiting_visual: bool = record.get("disclosure_fade_pending",false)
	if _instance(record)!=instance:
		if not awaiting_visual or not installed_current or not is_instance_valid(instance):return
		record.instance=weakref(instance)
	if setter in [&"block765760",&"immediate765c80",&"chunk9693d0"] and record.erase("disclosure_fade_pending"):
		# The earlier effect callback already owns this model’s first paint.
		record.disclosure_model=instance.get_instance_id()
	match setter:
		&"block765760":
			record.revision+=1
			record.field108=value
		&"immediate765c80":
			_immediate(id,record,value==1,false)
		&"chunk9693d0":
			_immediate(id,record,false,false)
			_set_target(id,record,false)

func _immediate(id: int, record: Dictionary, revealed: bool, publish_render: bool=true, initial_opacity: Variant = null) -> void:
	if record.field104 == 1: return
	var was_hidden: bool=record.fade.status==0
	record.revision += 1
	var target_revision: int = record.revision
	record.fade.status = int(revealed)
	record.fade.desired = int(revealed)
	var alpha: Variant = initial_opacity if initial_opacity != null else _target(id,record,int(revealed))
	if not _record_current(id,record) or record.revision != target_revision: return
	if alpha == null:
		record.opacity_pending = int(revealed)
		record.opacity_pending_publish = publish_render
		record.fade.opacity_word = null
		_issue("immediate-target-alpha-unavailable",id)
	else:
		record.opacity_pending = null
		record.fade.opacity_word = alpha
		if publish_render and _instance(record) != null: _publish_alpha_word(id,record,alpha)
	_update_active(id,record)
	if _record_current(id,record) and was_hidden!=(record.fade.status==0):_notify_tab_reveal_phase(id,record)

func _set_target(id: int, record: Dictionary, revealed: bool) -> void:
	if not _record_current(id,record) or record.field104 == 1 or record.field108 != 0: return
	record.revision += 1
	# A later authoritative tile transition can recover a source whose
	# first disclosure had no alpha target, without replaying its intro.
	if record.fade.status != int(revealed) and record.fade.opacity_word == null and record.opacity_pending == null:
		record.opacity_pending = int(record.fade.status == 1)
		record.opacity_pending_publish = false
	record.fade.desired = int(revealed)
	record.fade.expiry_enabled = 0
	record.fade.expiry_ms = 0
	if _record_current(id,record): _update_active(id,record)

func _begin_ready_disclosure(id: int, record: Dictionary) -> bool:
	if not record.get("disclosure_fade_pending",false):
		return false
	var visual := _instance(record)
	if visual == null:
		return false
	record.erase("disclosure_fade_pending")
	if visual.get_meta("native_fade_blocked",false)==true:record.field108=1
	if record.field104 == 1 or record.field108 != 0:
		record.disclosure_model=visual.get_instance_id()
		_keep_disclosure_opacity(id,record,int(record.fade.status))
		return true
	var query := Query.read(_flags,_width,_height,_tiles,record.position)
	if not query.available:
		return false
	var revealed: bool = query.revealed and (record.kind == 5 or record.position != [0.0,0.0,0.0])
	if record.kind == 5:
		record.prior_query230 = int(query.revealed)
	var revision: int = record.revision
	var target: Variant = _target(id,record,int(revealed))
	if not _record_current(id,record) or record.revision != revision or _instance(record) != visual:
		return true
	record.disclosure_model = visual.get_instance_id()
	if target == null or not is_finite(Alpha.scalar(int(target))):
		# An admitted remote body can ramp its existing render opacity without
		# inventing a native target. Treat this as a one-time publication event.
		var started := target == null and revealed and _start_disclosure_presentation(id,record,visual)
		if not _record_current(id,record) or record.revision != revision or _instance(record) != visual:
			return true
		if started:
			stats.disclosure_presentation_fades += 1
		else:
			_issue("first-disclosure-target-unavailable",id)
		_keep_disclosure_opacity(id,record,1)
		return true
	# Stock has a model before its Add/area-entry setters. The confirmed
	# target and the actual installed binding can now start the fade.
	var was_hidden: bool = record.fade.status == 0
	# Creature Add calls immediate(0) before scheduling the reveal (14077fc89).
	# Resolve that hidden word after the scene hooks. Perception or local
	# creature fields can yield 0.5 there, while a 0.5 effect alone cannot.
	var initial_opacity: Variant = 0 if revealed else int(target)
	if revealed and record.kind == 5:
		initial_opacity = null
	if revealed and record.kind == 5 and visual.has_meta(&"native_disclosure_handoff_opacity"):
		if not _current_disclosure_visual(id,visual):
			return true
		var handoff: Variant = _disclosure_handoff(visual)
		if handoff != null:
			initial_opacity = Alpha.word(Alpha.scalar(int(target)) * float(handoff))
	_immediate(id,record,false,true,initial_opacity)
	if _record_current(id,record) and record.revision == revision + 1:
		if visual.get_meta("native_disclosure_retained_rig",false):
			# The native visibility layer just took the carried opacity. End
			# the renderer disclosure ramp so the two fades cannot multiply.
			visual.start_renderer_disclosure_fade(1.0,1.0)
			if not _record_current(id,record) or record.revision != revision + 1:
				return true
		_set_target(id,record,revealed)
		if was_hidden and _record_current(id,record):_notify_tab_reveal_phase(id,record)
	return true

func _start_disclosure_presentation(id: int,record: Dictionary,visual: Node3D) -> bool:
	if record.kind != 5 or id == _scope.controlled_id or visual.is_queued_for_deletion() \
			or visual.get_meta("native_fade_blocked",false) == true \
			or not visual.has_method("start_renderer_disclosure_fade"):
		return false
	if not _current_disclosure_visual(id,visual):
		return false
	var world: Node = _world.get_ref()
	if not world.get_meta(&"alloy_world_output", false) and not visual.is_visible_in_tree(): return false
	if visual.has_meta(GoreModel.UNLOADED) or visual.has_meta(GoreModel.PREPARED) \
			or visual.has_meta(GoreModel.BODY_PARTS_REVISION) or visual.has_meta(GoreModel.REBUILD_REVISION):
		return false
	var source: Dictionary = world.desired[id].object
	var body_revision := GoreModel.body_parts_revision(source)
	if body_revision != 0:
		# The first binding for a new disclosure can already contain a full
		# body update. Programmed in-place replacements stay excluded above.
		var admission: Variant = source.get("nativeAddAnimation")
		var appearance: Variant = admission.get("fullBodyAppearance") if admission is Dictionary else null
		if body_revision < 1 or not appearance is Dictionary or GoreModel.sequence(appearance.get("sequence")) < 1:
			return false
	var handoff: Variant = _disclosure_handoff(visual)
	return handoff != null and visual.call(&"start_renderer_disclosure_fade",1.0,float(handoff)) is Tween

func _current_disclosure_visual(id: int,visual: Node3D) -> bool:
	var world: Node = _world.get_ref()
	var installed: Variant = world.get("installed")
	var instances: Variant = world.get("instances")
	return not visual.is_queued_for_deletion() and visual.get_parent() == world \
		and installed is Dictionary and installed.has(id) and installed[id] == world.desired[id].get("key") \
		and instances is Dictionary and instances.get(id) == visual

func _disclosure_handoff(visual: Node3D) -> Variant:
	var handoff: Variant = visual.get_meta(&"native_disclosure_handoff_opacity",0.0)
	if not (handoff is float or handoff is int) or not is_finite(float(handoff)) or handoff < 0.0 or handoff > 1.0:
		return null
	return float(handoff)

func _keep_disclosure_opacity(id: int,record: Dictionary,status: int) -> void:
	record.fade.status=status
	record.fade.desired=status
	record.fade.opacity_word=null
	record.opacity_pending=null
	_update_active(id,record)
	_notify_tab_reveal_phase(id,record)

func _center(index: int, x: int, y: int) -> Variant:
	if not _current(): return null
	var center: Variant = _callbacks.tile_center.call(index,x,y)
	return center if _current() and Tiles.contains_native_xy(center,center).available else null

func _keys(position: Array) -> Variant:
	if absf(float(position[0]) / 10.0) >= 2147483647.0 or absf(float(position[1]) / 10.0) >= 2147483647.0: return null
	var x := floori(float(position[0]) / 10.0)
	var y := floori(float(position[1]) / 10.0)
	if _stock_tile_grid:
		return _stock_grid_keys(float(position[0]),float(position[1]),x,y)
	var keys: Array = []
	for tx in range(x - 1,x + 2):
		for ty in range(y - 1,y + 2):
			if tx < 0 or ty < 0 or tx >= _width or ty >= _height: continue
			var index := ty * _width + tx
			var center: Variant = _center(index,tx,ty)
			if center == null: return null
			if Tiles.contains_native_xy(center,position).contains: keys.append(index)
	return keys

func _stock_grid_bounds(index: int) -> Vector2:
	var retained: Variant = _stock_axis_bounds.get(index)
	if retained is Vector2: return retained
	# Runtime's admitted centers are exact integers in this grid. Match the
	# original f32 rounding of half-width and of both inclusive endpoints.
	var center := float(index * 10 + 5)
	var half := float(PackedFloat32Array([5.0001])[0])
	var limits := PackedFloat32Array([center - half,center + half])
	var bounds := Vector2(limits[0],limits[1])
	_stock_axis_bounds[index] = bounds
	return bounds

func _stock_grid_keys(px: float, py: float, x: int, y: int) -> Array:
	var keys: Array = []
	# Preserve controller's x-major/y-minor candidate order and its inclusive
	# membership on both sides of a southwest or northeast seam.
	for tx in range(maxi(0,x - 1),mini(_width,x + 2)):
		var bx := _stock_grid_bounds(tx)
		if px < bx.x or px > bx.y: continue
		for ty in range(maxi(0,y - 1),mini(_height,y + 2)):
			var by := _stock_grid_bounds(ty)
			if py >= by.x and py <= by.y: keys.append(ty * _width + tx)
	return keys

func _unindex(id: int, record: Dictionary) -> void:
	for key in record.tiles:
		if _buckets.has(key):
			_buckets[key].erase(id)
			if _buckets[key].is_empty(): _buckets.erase(key)
	record.tiles.clear()

# Only the internal synchronous movement caller accepts this immutable
# receipt. Public observers retain the full query and event result.
const QUIET_MOTION := {"available":true, "accepted":true, &"_quiet_motion":true}

func observe_object(source: Dictionary, native_position: Variant, instance: Node3D = null, reason: String = "position",
		motion_position: bool = false, checked_motion_world: Node = null, quiet_receipt: bool = false) -> Dictionary:
	if checked_motion_world != null and not (motion_position and reason == "position" and native_position is Vector3):
		checked_motion_world = null
	return _observe_object(source, native_position, instance, reason, checked_motion_world, motion_position, quiet_receipt)

# A stock bridge also checks the session immediately before a received
# position. The wire observer still gets a full receipt and no setter flag.
func _observe_object(source: Dictionary, native_position: Variant, instance: Node3D, reason: String,
		checked_world: Node, motion_position := false, quiet_receipt := false) -> Dictionary:
	if checked_world != null and (not _scope_current_is_pure or not _stock_tile_grid \
			or _closed or _world == null or _world.get_ref() != checked_world):
		checked_world = null
	if checked_world == null and not _current(): return _issue("scope-retired")
	if not Tiles._integer(source.get("id"),0,4294967295) or not Tiles._integer(source.get("nativeLifetime"),0,4294967295): return _issue("native-object-lifetime-unavailable")
	var id := int(source.id)
	if not Tiles._integer(source.get("areaId"),0,4294967295) or int(source.areaId) != int(_scope.area_id): return _issue("object-area-mismatch",id)
	if source.get("staticState") is Dictionary: return {"available":true,"accepted":false,"reason":"native-clientarea-static-geometry-not-cnwc-object"}
	if not Tiles._integer(source.get("objectType"),0,255): return _issue("native-object-type-unavailable",id)
	var kind := int(source.objectType)
	if kind not in [5,6,9,10]: return {"available":true,"accepted":false,"reason":"native-object-type-not-in-tile-notifications"}
	if reason not in ["create","area-entry","position","mode"]: return _issue("unproven-reveal-entry",id)
	# Recheck both the incoming lifetime and the currently disclosed row even
	# when the session was checked already. A new lifetime gets a fresh token.
	var current: Dictionary = _records.get(id,MISSING_RECORD) if checked_world != null else MISSING_RECORD
	var token: Array = current.lifetime if not current.is_empty() and Lifetime.matches(source,current.lifetime) else Lifetime.token(source)
	if not _source_current(id,token,checked_world): return _issue("canonical-object-lifetime-changed",id)
	var position: Array
	if motion_position and reason == "position" and native_position is Vector3:
		# Color stores independent binary32 channels even on a wide-real build.
		# This keeps the original narrowing, finite check and signed-zero values.
		var point: Vector3 = native_position
		var coordinates := Color(point.x,point.y,point.z)
		if not is_finite(coordinates.r) or not is_finite(coordinates.g) or not is_finite(coordinates.b):
			return _issue("native-client-position-unavailable",id)
		position = [coordinates.r,coordinates.g,coordinates.b]
	else:
		if not native_position is Array or native_position.size() < 3: return _issue("native-client-position-unavailable",id)
		var px: Variant = native_position[0]
		var py: Variant = native_position[1]
		var pz: Variant = native_position[2]
		if not (px is int or px is float) or not (py is int or py is float) or not (pz is int or pz is float):
			return _issue("native-client-position-unavailable",id)
		var coordinates := Color(float(px),float(py),float(pz))
		if not is_finite(coordinates.r) or not is_finite(coordinates.g) or not is_finite(coordinates.b):
			return _issue("native-client-position-unavailable",id)
		position = [coordinates.r,coordinates.g,coordinates.b]
	var keys: Variant = null
	if not current.is_empty() and current.tiles.size() == 1 and is_same(token,current.lifetime):
		# A single tile still contains an interior point unless it touches a
		# neighbor's inclusive edge (140850120). Use those exact f32 bounds.
		# A seam or crossing still runs the full ordered candidate search.
		var tile: int = current.tiles[0]
		var x := tile % _width
		@warning_ignore("integer_division")
		var y := tile / _width
		if position[0] > _stock_grid_bounds(x-1).y and position[0] < _stock_grid_bounds(x+1).x \
				and position[1] > _stock_grid_bounds(y-1).y and position[1] < _stock_grid_bounds(y+1).x:
			keys = current.tiles
	if keys == null: keys = _keys(position)
	if keys == null: return _issue("native-tile-center-unavailable",id)
	if _records.has(id) and _records[id].lifetime != token: _retire(id)
	var retained := _records.has(id)
	if not retained:
		if _records.size() >= MAX_ENTITIES: return _issue("presentation-member-bound",id)
		_order += 1
		_records[id] = {"lifetime":token,"kind":kind,"order":_order,"position":position,"tiles":[],"instance":null,"prior_query230":1,"field104":0,"field108":0,"revision":0,"opacity_pending":null,"fade":{"status":1,"desired":1,"opacity_word":Alpha.ONE_WORD,"expiry_enabled":0,"expiry_ms":0,"start_day":0,"start_ms":0}}
	var record: Dictionary = _records[id]
	# _source_current already checked this lifetime. The stock grid and the
	# retained position/index writes run without external callbacks. Leave
	# generic scope/tile providers and all event-bearing paths fully fenced.
	var recheck := not (_scope_current_is_pure and _stock_tile_grid and retained and reason == "position")
	if recheck and not _record_current(id,record): return _issue("canonical-object-lifetime-changed",id)
	if record.tiles != keys:
		_unindex(id,record)
		record.tiles = keys
		for key in keys:
			if not _buckets.has(key): _buckets[key] = {}
			_buckets[key][id] = true
	# A state signal and accepted-world snapshot can describe the same
	# position write. 14079cbb4 also dispatches on a repeated XYZ when the
	# generic update's bit 0 is present. Older captures only have coordinates.
	var moved_prop := false
	var entry_boundary := reason in ["create","area-entry"]
	if kind == 6 or kind == 9 or kind == 10:
		var previous: int = record.get("reveal_position_revision",0)
		var received: Variant = source.get("nativeRevealPositionRevision")
		var fresh := Tiles._integer(received,1,Tiles.MAX_SAFE_SERIAL) and int(received) > previous
		if fresh: record.reveal_position_revision = int(received)
		moved_prop = reason == "position" and (motion_position or (retained and (fresh or record.position != position)))
		# A changed, non-null area calls the same virtual setter at
		# 14083ef34. Coalesce it with a position in the same snapshot.
		# A mode rebind only seeds the last observed revision.
		if kind == 6 and (moved_prop or (not retained and entry_boundary) or (fresh and reason == "position")):
			_item_positions[id] = record
	record.position = position
	var opening_disclosure: bool = not retained and entry_boundary and id != _scope.controlled_id and kind in [5,9,10]
	if opening_disclosure:
		record.disclosure_fade_pending = true
	var awaiting_visual: bool = record.get("disclosure_fade_pending",false)
	# An ordinary pose update may still see the old model while its new
	# desired key is preparing. Only the guarded entry/ready owner can bind it.
	if is_instance_valid(instance) and (not awaiting_visual or entry_boundary):
		var previous: Variant = record.instance
		if not previous is WeakRef or previous.get_ref() != instance:
			record.instance = weakref(instance)
	stats.position_updates += 1
	if kind == 6 and reason == "position":
		# The virtual setter at 14083f170 only stores XYZ and marks dirty.
		return {"available":true,"accepted":true,"id":id,"reason":"item-position-observed"}
	var query := Query.read(_flags,_width,_height,_tiles,position)
	if not query.available: return _issue("native-area-query-unavailable",id)
	if opening_disclosure and _begin_ready_disclosure(id,record):
		if not _record_current(id,record): return _issue("object-retired-during-native-entry",id)
		return {"available":true,"accepted":true,"id":id,"query":query,"reason":"native-existing-entry-boundary"}
	if kind == 5:
		var next := int(query.revealed)
		var prior: int = record.prior_query230
		if prior != next:
			if Trace.active: Trace.event("visibility.reveal", id, int(source.nativeLifetime), -1, -1, str(next), "native_scene_visibility.gd:_observe_object", "changed")
			recheck = true
			_immediate(id,record,prior != 1,not awaiting_visual)
			_set_target(id,record,prior != 1)
			if _record_current(id,record): record.prior_query230 = next
			stats.query_transitions += 1
	elif moved_prop and query.revealed:
		# 140766813 / 140766823. No zero-vector exclusion or prior-query
		# latch here. CNWCItem overrides this slot at 14083f170.
		recheck = true
		var revision: int = record.revision
		_immediate(id,record,false,not awaiting_visual)
		if record.revision == revision + 1:
			_set_target(id,record,true)
	elif reason in ["create","area-entry","mode"]:
		var revealed: bool = query.revealed and position != [0.0,0.0,0.0]
		_immediate(id,record,revealed and kind == 6,not awaiting_visual)
		_set_target(id,record,revealed)
	if recheck and not _record_current(id,record): return _issue("object-retired-during-native-entry",id)
	# A retained creature with no reveal transition reached here using only
	# direct fields and the stock tile query. Any setter re-enables recheck.
	if quiet_receipt and checked_world != null and kind == 5 and not recheck:
		return QUIET_MOTION
	return {"available":true,"accepted":true,"id":id,"query":query,"reason":"native-existing-entry-boundary"}

func stable_actor_shell(id: int, lifetime: Array, instance: Node3D) -> bool:
	var record: Dictionary = _records.get(id,{})
	if record.is_empty() or record.kind != 5 or record.lifetime != lifetime or _instance(record) != instance:
		return false
	return record.field104 == 0 and record.field108 == 0 and record.opacity_pending == null \
		and not record.get("disclosure_fade_pending",false) \
		and record.prior_query230 == 1 and record.fade.status == 1 and record.fade.desired == 1 \
		and record.fade.opacity_word == Alpha.ONE_WORD and record.fade.expiry_enabled == 0

func can_seed_creature_departure(id: int, lifetime: Array, instance: Node3D) -> bool:
	if not stable_actor_shell(id,lifetime,instance) or not _source_current(id,lifetime):
		return false
	# The fully revealed ordinary shell has a known one-to-zero alpha interval.
	# An outstanding disclosure fade or nonzero hidden target needs its own state.
	return instance.renderer_disclosure_opacity() == 1.0 and _target(id,_records[id],0) == 0

# Position updates can observe a shell while its replacement is loading.
# Only the exact instance accepted by model_ready may cross a disclosure.
func can_rebind_actor_shell(id: int, lifetime: Array, instance: Node3D) -> bool:
	return is_instance_valid(instance) and not instance.is_queued_for_deletion() \
		and stable_actor_shell(id,lifetime,instance) and _records[id].get("ready_instance",0) == instance.get_instance_id()

func rebind_actor_shell(id: int, old_lifetime: Array, new_lifetime: Array, instance: Node3D) -> bool:
	if not can_rebind_actor_shell(id,old_lifetime,instance) or not _source_current(id,new_lifetime): return false
	var record: Dictionary = _records[id]
	record.lifetime = new_lifetime.duplicate(true)
	record.revision += 1
	return true

func bind_instance(id: int, lifetime: Array, instance: Node3D) -> Dictionary:
	if not _records.has(id) or _records[id].lifetime != lifetime or not is_instance_valid(instance): return _issue("instance-lifetime-unavailable",id)
	var record: Dictionary = _records[id]
	if not _record_current(id,record): return _issue("instance-scope-retired",id)
	record.ready_instance = instance.get_instance_id()
	if _instance(record) == instance and record.get("disclosure_model",0) == instance.get_instance_id():
		return {"available":true,"accepted":true}
	record.instance = weakref(instance)
	var started := _begin_ready_disclosure(id,record)
	if not started and Tiles._integer(record.fade.opacity_word,0,4294967295):
		_publish_alpha_word(id,record,int(record.fade.opacity_word))
	if not _record_current(id,record): return _issue("instance-retired-during-publication",id)
	if not started: _notify_tab_reveal_phase(id,record)
	return {"available":true,"accepted":true}

func creature_wind_phase(id: int, lifetime: Array, instance: Node3D) -> int:
	var record: Dictionary = _records.get(id, {})
	if record.is_empty() or record.kind != 5 or record.lifetime != lifetime:
		return -1
	if not is_instance_valid(instance) or _instance(record) != instance or not _record_current(id, record):
		return -1
	return int(record.fade.status)

func set_area_flags(flags: Variant) -> Dictionary:
	if not _current() or not Tiles._integer(flags,-2147483648,4294967295): return _issue("native-area-flags-unavailable")
	if (int(flags) & 3) != 0 and (not _callbacks.get("tile_fog") is Callable or not _callbacks.tile_fog.is_valid()): return _issue("native-tile-fog-callback-unavailable")
	_flags = int(flags)
	# No speculative re-evaluation: Root dispatches actual mode766140 boundaries.
	return {"available":true,"accepted":true}

func set_native_gates(id: int, lifetime: Array, field104: Variant, field108: Variant) -> Dictionary:
	if not _records.has(id) or _records[id].lifetime != lifetime or not Tiles._integer(field104,-2147483648,4294967295) or not Tiles._integer(field108,-2147483648,4294967295): return _issue("native-fade-gate-unavailable",id)
	if not _record_current(id,_records[id]): return _issue("native-fade-gate-scope-retired",id)
	_records[id].field104 = int(field104)
	_records[id].field108 = int(field108)
	_records[id].revision += 1
	return {"available":true,"accepted":true}

func _tile_objects(event: Dictionary, center: Array) -> void:
	var candidates: Array = _buckets.get(int(event.tile_index),{}).keys()
	var trace := Trace.begin("visibility.tile", -1, -1, _scope.controlled_id, _scope.controlled_lifetime[0][2],
		str(event.tile_index), "native_scene_visibility.gd:_tile_objects") if Trace.active else 0
	candidates.sort_custom(func(a,b):return int(_records[a].order) < int(_records[b].order))
	for id in candidates:
		var record: Dictionary = _records.get(id, MISSING_RECORD)
		if record.is_empty() or not _source_current(id,record.lifetime): continue
		if not Tiles.contains_native_xy(center,record.position).contains: continue
		stats.object_notifications += 1
		var notification := Trace.begin("visibility.target", id, record.lifetime[0][2], -1, -1,
			str(event.tile_index), "native_scene_visibility.gd:_set_target") if trace else 0
		var before: int = record.fade.desired if notification else -1
		_set_target(id,record,bool(event.revealed))
		if notification:
			var result := "unchanged" if before == record.fade.desired else "changed"
			Trace.end(notification, result if is_same(_records.get(id), record) else "invalidated")
	if trace: Trace.end(trace, "checked")

func receive(event: Dictionary) -> Dictionary:
	if not _current(): return _issue("scope-retired")
	if scope_value(event.get("scope")) != _scope:
		stats.scope_rejections += 1
		return _issue("event-scope-mismatch")
	if not Tiles._integer(event.get("serial"),0,Tiles.MAX_SAFE_SERIAL): return _issue("event-serial-unavailable")
	var serial := int(event.serial)
	if serial <= _serial:
		stats.stale_events += 1
		return {"available":true,"accepted":false,"reason":"stale-event"}
	# Projection delivery.scope is optional display evidence, not scope authority;
	# the complete typed connection/area/actor lifetime was checked above.
	var plan := Tiles.project({"previous":_tiles,"width":_width,"height":_height,"change":event.get("change"),"delivery":{"scope":str(_scope.connection_epoch),"serial":serial}})
	if not plan.available: return _issue("malformed-tile-event/" + str(plan.reason))
	# Validate all needed native centers BEFORE any callback/store. This preserves
	# whole-event retry when not yet ready; a retired scope is discarded by Root.
	var centers: Dictionary = {}
	for operation in plan.operations:
		if operation.suppress_object_updates != 0 or centers.has(operation.tile_index): continue
		var center: Variant = _center(int(operation.tile_index),int(operation.x),int(operation.y))
		if center == null: return _issue("native-tile-center-unavailable")
		centers[operation.tile_index] = center.duplicate()
	for operation in plan.operations:
		var center: Array = centers.get(operation.tile_index,[])
		var objects := func(value: Dictionary) -> void: _tile_objects(value,center)
		var fog := func(value: Dictionary) -> void:
			var accepted: Variant = _callbacks.tile_fog.call(value)
			if accepted != true: _issue("native-tile-fog-publication-failed")
		var result := Tiles.apply_operation(_tiles,operation,{"objects":objects,"fog_enabled":(_flags & 3) != 0,"fog":fog,"is_current":_current})
		if not result.available: return _issue("tile-delivery-interrupted/" + str(result.reason))
		stats.tile_operations += 1
	_serial = serial
	stats.raw_events += 1
	return {"available":true,"accepted":true,"operations":plan.operations.size(),"warnings":plan.warnings,"serial":serial}

func receive_wire(frame: Dictionary) -> Dictionary:
	var scope := wire_scope(frame)
	if scope.is_empty(): return _issue("wire-scope-or-native-lifetime-unavailable")
	return receive({"scope":scope,"serial":frame.get("serial"),"change":frame.get("change")})

# 14083cc05 follows the item's fade at 14083cb8d. Re-read the tile at
# this boundary because mask updates can land between the setter and AI.
func _finish_item_position(id: int, record: Dictionary) -> void:
	if not is_same(_item_positions.get(id),record) or not _record_current(id,record): return
	# Clear before callbacks. A setter during the immediate reveal must
	# remain pending for the next visit, even when it repeats the same XYZ.
	_item_positions.erase(id)
	stats.item_position_queries += 1
	var query := Query.read(_flags,_width,_height,_tiles,record.position)
	if not query.available:
		_issue("native-area-query-unavailable",id)
		return
	if not query.revealed: return
	# 140766813 passes true only for the item. No origin exclusion.
	var revision: int = record.revision
	_immediate(id,record,true)
	if record.revision == revision + 1 and is_same(_records.get(id),record):
		stats.item_position_reveals += 1
		_set_target(id,record,true)

func _visits_with_items(fades: Array) -> Array:
	# Sort only the sparse union. The cached fade list is shared with
	# any outer visit and must survive the one-shot item update intact.
	var visits := fades.duplicate()
	for id in _item_positions:
		if not _active.has(id): visits.append(id)
	if visits.size() > fades.size() and visits.size() > 1:
		visits.sort_custom(func(a,b):return int(_records[a].order) < int(_records[b].order))
	return visits

func _fade_batch_input(record: Dictionary) -> int:
	if record.is_empty() or record.opacity_pending != null: return -1
	var fade: Dictionary = record.fade
	var desired: int = fade.desired
	if fade.expiry_enabled != 0 or fade.status == desired or fade.status > 3 or (desired != 0 and desired != 1): return -1
	var word: Variant = fade.opacity_word
	# The usual [0,1] f32 words sort as integers. Preserve exceptional words
	# and pending or terminal work in the scalar transition owner.
	if not word is int or word < 0 or word > Alpha.ONE_WORD: return -1
	return word | (desired << 32)

func advance(existing_timing: Dictionary) -> void:
	if not _current(): return
	_advance_checked(existing_timing)

func _advance_checked(existing_timing: Dictionary) -> void:
	if _active_order_dirty:
		var ordered: Array
		var count := _active.size()
		# Removing members preserves the admission order of every survivor.
		# Bound the scan after mass retirements. A reactivation or reused ID
		# always takes the original sort, even if the count did not increase.
		if not _active_order_added and count > 1 and _active_order.size() <= count * 2:
			ordered = []
			for id in _active_order:
				if _active.has(id): ordered.append(id)
			stats.fade_order_filters += 1
		else:
			ordered = _active.keys()
			if count > 1:
				ordered.sort_custom(func(a,b):return int(_records[a].order) < int(_records[b].order))
		ordered.make_read_only()
		_active_order = ordered
		_active_order_dirty = false
		_active_order_added = false
		stats.fade_order_rebuilds += 1
	# A nested advance may replace the cache. This pass retains its starting
	# IDs and resolves each record again after any earlier callbacks.
	var fades := _active_order
	var with_items := not _item_positions.is_empty()
	var ids := _visits_with_items(fades) if with_items else fades
	if ids.is_empty(): return
	# Nested work is already charged to the callback that reentered advance.
	var profile := FrameProfile.enabled and not _profiling_advance
	var began := 0
	var target_usec := 0
	var calculation_usec := 0
	var publication_usec := 0
	var target_requests := 0
	var calculations := 0
	var publication_attempts := 0
	var alpha_write_attempts := 0
	if profile: _profiling_advance = true
	var batch_inputs := PackedInt64Array()
	var batch_steps := PackedInt64Array()
	var batch_clock: Variant = existing_timing.get("snapshot_us")
	var native_steps := 0
	var native_targets := 0
	var plan_targets := _resolve_alpha_facts.is_valid()
	var stride := 2 if plan_targets else 1
	if _fade_batch_available and fades.size() > 1 and batch_clock is int and batch_clock >= 0:
		if profile: began = Time.get_ticks_usec()
		batch_inputs.resize(ids.size() * stride)
		var eligible := 0
		for index in ids.size():
			var record: Dictionary = _records.get(ids[index], MISSING_RECORD)
			var input := _fade_batch_input(record)
			var offset := index * stride
			batch_inputs[offset] = input
			if plan_targets:
				var facts: int = record.get("fade_target_facts",-1)
				batch_inputs[offset + 1] = facts
				if input >= 0 and facts >= 0: eligible += 1
			elif input >= 0: eligible += 1
		if eligible > 1:
			var method := &"scene_fade_resolve_batch" if plan_targets else &"scene_fade_step_batch"
			var result: Variant = ClassDB.class_call_static(&"NwnParticleKernel", method, batch_inputs, batch_clock)
			if result is PackedInt64Array and result.size() == batch_inputs.size():
				batch_steps = result
				stats.fade_native_batches += 1
		if profile: calculation_usec += Time.get_ticks_usec() - began
	# Only the stock bridge can lend its just-validated scope. No script
	# callbacks run in the batch arithmetic. Consume this once per row.
	var checked_world: Node = _world.get_ref() if _resolve_checked_facts.is_valid() else null
	for index in ids.size():
		var id: int = ids[index]
		var record: Dictionary = _records.get(id, MISSING_RECORD)
		if record.is_empty(): continue
		var source := _current_source(id,record.lifetime,checked_world)
		checked_world = null
		if source.is_empty(): _retire(id); continue
		if with_items and not _active.has(id):
			_finish_item_position(id,record)
			continue
		if record.opacity_pending != null:
			# Target resolution and publication below can both reenter.
			source = MISSING_RECORD
			var pending_revision: int = record.revision
			if profile:
				target_requests += 1
				began = Time.get_ticks_usec()
			var pending: Variant = _target(id,record,int(record.opacity_pending))
			if profile: target_usec += Time.get_ticks_usec() - began
			if pending == null or record.revision != pending_revision: continue
			record.fade.opacity_word = pending
			record.opacity_pending = null
			if record.get("opacity_pending_publish",true) and _instance(record) != null:
				if profile:
					publication_attempts += 1
					alpha_write_attempts += 1
					began = Time.get_ticks_usec()
				_publish_alpha_word(id,record,pending)
				if profile: publication_usec += Time.get_ticks_usec() - began
			if not _record_current(id,record): continue
		# Stock actors and models store retired as a plain field. Other instances may
		# implement a getter, so they require the regular target lookup.
		var visual: Node3D = record.instance.get_ref() if record.instance is WeakRef else null
		var present := is_instance_valid(visual)
		var checked_facts := _resolve_checked_facts.is_valid() and not source.is_empty()
		if present:
			if checked_facts:
				var script: Script = visual.get_script()
				checked_facts = script == GoreModel.Actor or script == Template.Placement or script == Template.Instance
			present = visual.get(&"retired") != true
		var target_revision: int = record.revision
		var first: Variant = null
		var planned_word := -1
		var native_terminal := false
		if record.fade.status != record.fade.desired:
			if profile:
				target_requests += 1
				began = Time.get_ticks_usec()
			var attempted_facts := false
			var input := _fade_batch_input(record) if plan_targets else -1
			if input >= 0:
				var facts: Variant
				if checked_facts:
					facts = _resolve_checked_facts.call(id,record.lifetime,int(record.fade.desired),source)
				else:
					facts = _resolve_alpha_facts.call(id,record.lifetime,int(record.fade.desired))
				# A successful stock facts read includes the bridge's live scope,
				# lifetime and perception checks. It only reads constructor data
				# and effect membership. A live effect selector below can reenter.
				if _stock_fade_inputs and facts is int and facts >= 0:
					if not is_same(_records.get(id),record): continue
				elif not _record_current(id,record): continue
				if record.revision != target_revision: continue
				record.fade_target_facts = -1
				if facts is int and facts >= 0:
					var offset := index * stride
					# Re-read after preceding publications. Changed perception,
					# effects, placement or clock invalidate the prior plan.
					var step := -1
					var current_input := _fade_batch_input(record)
					var current_clock: Variant = existing_timing.get("snapshot_us")
					if not batch_steps.is_empty() and batch_steps[offset] >= 0 \
							and batch_inputs[offset+1] == facts and batch_inputs[offset] == current_input \
							and current_clock == batch_clock:
						first = batch_steps[offset]
						step = batch_steps[offset+1]
						native_targets += 1
					else:
						# A lone, cold or changed row can still advance with
						# the same native target and clock arithmetic.
						var resolved: Variant
						if current_input >= 0 and current_clock is int and current_clock >= 0:
							resolved = ClassDB.class_call_static(&"NwnParticleKernel",&"scene_fade_resolve_batch",
								PackedInt64Array([current_input, facts]),current_clock)
						if resolved is PackedInt64Array and resolved.size() == 2:
							first = resolved[0]
							step = resolved[1]
						else:
							first = ClassDB.class_call_static(&"NwnParticleKernel",&"scene_fade_resolve_target",facts)
						if first is int and first >= 0:
							stats.fade_native_target_refreshes += 1
						else:
							# Keep the live effect read at its original row.
							first = null
							var effect: Variant = _resolve_effect_word.call(id,record.lifetime)
							if not _record_current(id,record) or record.revision != target_revision: continue
							if effect is int and effect >= 0 and effect <= Alpha.UINT32_MAX: first = effect
							attempted_facts = true
					if not attempted_facts and first != null:
						record.fade_target_facts = facts
						if step >= 0: planned_word = step & Alpha.UINT32_MAX
						native_terminal = step == -2
			if first == null and not attempted_facts: first = _target(id,record,int(record.fade.desired))
			if profile: target_usec += Time.get_ticks_usec() - began
			# A successful typed target already checked this exact revision.
			if (first == null or not _resolve_alpha.is_valid()) and (not _record_current(id,record) or record.revision != target_revision): continue
			if first == null: _issue("fade-target-alpha-unavailable",id); continue
		if profile and not native_terminal:
			calculations += 1
			began = Time.get_ticks_usec()
		var native_word := planned_word
		if not plan_targets and not batch_steps.is_empty() and batch_steps[index] >= 0 and first != null and first <= Alpha.ONE_WORD:
			# Earlier synchronous callbacks may have changed the record, clock,
			# or target. The native result has no side effects until this check.
			var input := batch_inputs[index]
			var current_clock: Variant = existing_timing.get("snapshot_us")
			if current_clock is int and current_clock == batch_clock and input == _fade_batch_input(record):
				var rising := (input >> 32) == 1
				var opacity := input & Alpha.UINT32_MAX
				if (rising and opacity < first) or (not rising and first < opacity):
					native_word = batch_steps[index]
		# The batched path never needs to allocate a scalar result.
		var output: Dictionary = MISSING_RECORD
		if native_word < 0:
			var targets: Array = [] if first == null else [first]
			if not native_terminal:
				output = Fade.update(record.fade,existing_timing,targets,present)
				if profile: calculation_usec += Time.get_ticks_usec() - began
			else:
				stats.fade_native_terminal_reads += 1
			if native_terminal or (not output.available and output.reason == "second_target_unavailable"):
				if profile:
					target_requests += 1
					began = Time.get_ticks_usec()
				var second: Variant = _target(id,record,int(record.fade.desired))
				if profile: target_usec += Time.get_ticks_usec() - began
				if second == null: continue
				if not _resolve_alpha.is_valid() and (not _record_current(id,record) or record.revision != target_revision): continue
				targets.append(second)
				if profile:
					calculations += 1
					began = Time.get_ticks_usec()
				output = Fade.update(record.fade,existing_timing,targets,present)
				if profile: calculation_usec += Time.get_ticks_usec() - began
			if not output.available: _issue(str(output.reason),id); continue
		elif profile:
			calculation_usec += Time.get_ticks_usec() - began
		# No callbacks run between a checked native target and its step.
		if (planned_word < 0 or not _stock_fade_inputs) and not _record_current(id,record): continue
		var was_hidden: bool=record.fade.status==0
		var bookkeeping_current := false
		if native_word >= 0:
			# There is no callback here before publication. A successful
			# publisher already checked the record after its last callback.
			bookkeeping_current = _scope_current_is_pure
			record.fade.status = 2 if record.fade.desired == 1 else 3
			record.fade.opacity_word = native_word
			if present:
				if profile:
					publication_attempts += 1
					alpha_write_attempts += 1
					began = Time.get_ticks_usec()
				bookkeeping_current = _publish_alpha_word(id,record,native_word,true) and bookkeeping_current
				if profile: publication_usec += Time.get_ticks_usec() - began
			native_steps += 1
		else:
			record.fade = output.state
			var commands: Array = output.commands
			if profile and not commands.is_empty(): began = Time.get_ticks_usec()
			for command in commands:
				var is_alpha: bool = command.kind == "set_alpha"
				if profile:
					publication_attempts += 1
					if is_alpha: alpha_write_attempts += 1
				var accepted := _publish_alpha_word(id,record,int(command.alpha_word)) if is_alpha else _publish(id,record,command)
				if not accepted: break
			if profile and not commands.is_empty(): publication_usec += Time.get_ticks_usec() - began
		if bookkeeping_current or _record_current(id,record):
			_update_active(id,record)
			if was_hidden!=(record.fade.status==0):
				_notify_tab_reveal_phase(id,record)
			elif bookkeeping_current and present and _resolve_checked_facts.is_valid():
				# A successful checked publication revalidated the world after
				# the setter. The next ID still needs its own source and token.
				checked_world = _world.get_ref()
		stats.fade_steps += 1
		if with_items and record.kind == 6:
			checked_world = null
			_finish_item_position(id,record)
	stats.fade_native_steps += native_steps
	stats.fade_native_targets += native_targets
	if profile:
		_profiling_advance = false
		FrameProfile.count("count_visibility_fade_active_rows",fades.size())
		if target_requests > 0:
			FrameProfile.record("visibility_fade_target_lookup_ms",target_usec / 1000.0)
			FrameProfile.count("count_visibility_fade_target_requests",target_requests)
		if calculations > 0:
			FrameProfile.record("visibility_fade_calculation_ms",calculation_usec / 1000.0)
			FrameProfile.count("count_visibility_fade_calculations",calculations)
		if native_steps > 0: FrameProfile.count("count_visibility_fade_native_steps", native_steps)
		if native_targets > 0: FrameProfile.count("count_visibility_fade_native_targets", native_targets)
		if publication_attempts > 0:
			FrameProfile.record("visibility_fade_publication_ms",publication_usec / 1000.0)
			FrameProfile.count("count_visibility_fade_publication_attempts",publication_attempts)
			FrameProfile.count("count_visibility_fade_alpha_write_attempts",alpha_write_attempts)

func _retire(id: int) -> void:
	if not _records.has(id): return
	_unindex(id,_records[id])
	_records.erase(id)
	_item_positions.erase(id)
	if _active.erase(id): _active_order_dirty = true
	stats.retired += 1

func remove(id: int, lifetime: Array) -> Dictionary:
	if not _records.has(id): return {"available":true,"accepted":false,"reason":"already-retired"}
	if _records[id].lifetime != lifetime: return {"available":true,"accepted":false,"reason":"stale-lifetime-removal"}
	_retire(id)
	return {"available":true,"accepted":true}

func snapshot() -> Dictionary:
	var entries: Array = []
	for id in _records:
		var record: Dictionary = _records[id]
		entries.append({"id":id,"lifetime":record.lifetime.duplicate(true),"kind":record.kind,"position_native":record.position.duplicate(),"tiles":record.tiles.duplicate(),"prior_query230":record.prior_query230,"fade":record.fade.duplicate(true),"instance_present":_instance(record) != null,"opacity_pending":record.opacity_pending})
	return {"closed":_closed,"scope":_scope.duplicate(true),"last_serial":_serial,"active_fades":_active.size(),"members":entries,"stats":stats.duplicate(),"issues":_issues.duplicate(true),"clock":"caller existing native snapshot/world timing only","source":"fresh raw mask0x200; no sticky automap replay or guessed LOS"}

func close() -> void:
	if _closed: return
	_closed = true
	_records.clear()
	_buckets.clear()
	_stock_axis_bounds.clear()
	_active.clear()
	_item_positions.clear()
	_active_order = []
	_active_order_dirty = false
	_active_order_added = false
	_callbacks.clear()
	_publish_alpha = Callable()
	_publish_checked_alpha = Callable()
	_stock_fade_inputs = false
	_resolve_alpha = Callable()
	_resolve_alpha_facts = Callable()
	_resolve_checked_facts = Callable()
	_resolve_effect_word = Callable()
	_tiles = [] # Do not clear the caller's canonical Array.
	_world = null
