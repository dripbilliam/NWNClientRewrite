extends "res://systems/visual_world.gd"
# Direct-native resources and event lifetime owner. The retained phase/selection
# logic operates on private original models, without staged JSON/GLB assets.
const Assets=preload("res://systems/native_data/asset_service.gd")
const Definition=preload("res://systems/native_data/visual_definition.gd")
const NativeModel=preload("res://systems/native_render/effect_model.gd")
const StockShadowModel=preload("res://systems/native_render/native_stock_gob_shadow_source.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const EffectClock = preload("res://systems/visual_clock.gd")
const EffectPhases = preload("res://systems/visual_phases.gd")
const EffectColor = preload("res://systems/native_data/visual_color_program.gd")
const Routing=preload("res://systems/native_data/object_visual_route.gd")
const AreaDefinition=preload("res://systems/native_data/area_visual_definition.gd")
const PersistentAreaVisuals = preload("res://systems/native_render/area_effect_visuals.gd")
const PresentationLifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
const ActorGoreProgram=preload("res://systems/native_data/actor_gore_program.gd")
const GoreModel=preload("res://systems/native_render/actor_gore_model.gd")
const ActorProgramMaterial=preload("res://systems/native_render/actor_program_material.gd")
const FootstepRandom=preload("res://systems/native_render/particle_random.gd")
const FootstepPlacement=preload("res://systems/native_render/footstep_surface_placement.gd")
const ACTOR_PROGRAM_TOUCHED := &"native_actor_program_touched"
const TYPE5_STOP_RECEIPT := &"native_type5_stop_receipt"
const DEVELOPMENT_RASTER_TYPES := [3, 2033, 2073, 2022]
signal native_reveal_written(id: int,lifetime: Array,instance: Node3D,setter: StringName,value: int)
var reuse_selection_inputs:=not OS.get_cmdline_user_args().has("--effect-inputs=reference")
var type_scoped_phase_selection := true
var _effect_highlight_writer:=Callable()
var selection_owner_projections:=0
var selection_presentation_projections:=0
var world
var high_quality_visuals := true
var _focused_carried_lights := false
var assets
var tables: Dictionary={}
var _visual_loader := Definition.new()
var _appearance_table: Dictionary
var _targetable: Dictionary = {}
var persistent_area_visuals := PersistentAreaVisuals.new()
var persistent_area_table_requested := false
var jobs: Dictionary={}
var bundles: Dictionary={}
var requested: Dictionary={}
var _development_model_requests: Dictionary={}
var records: Dictionary={}
var _stock_shadow_area_models: Dictionary={}
var _stock_shadow_no_caster_models: Dictionary={}
var _stock_shadow_projectile_models: Dictionary={}
var queue: Array=[]
var last_serial:=-1
var known: Dictionary={}
var controlled_id:=-1
var removed_states: Dictionary={}
var world_scope: Dictionary={}
var pivots: Dictionary={}
var owner_scene: Dictionary={}
var world_audio
var _footstep_random := FootstepRandom.new()
var _footstep_profiles: Dictionary = {}
var _footstep_rigs: Node
var client_dummies
var projectiles
var casts
var blood
var parries
var special_attacks
var equipped_attacks
var attack_sounds
var creature_voices
var script_sounds
var history: Array=[]
var delivery:={"received":0,"stale":0,"overflow":0,"prepared":0}
var player_effect_history: Array[Dictionary] = []
var _arriving_loops: Dictionary = {}
var perception_visuals
# Active selected-view programs in activation order. Keys are receipt
# lifetimes, independent of the actor ID or the shared model resource.
var alloy_view_lights: Dictionary = {}
var actor_gore_profiles: Dictionary={}
var actor_chunk_requests: Array[Dictionary]=[]
var chunk_model: Dictionary = {}
var chunk_job := -1
var actor_gore_waiters: Array[Dictionary]=[]
var actor_program_materials: Dictionary={}
var actor_program_waiters: Dictionary={}
func _selection_view_gate() -> bool:
	var reference: WeakRef=world.get_meta("native_focus_light_owner") if world.has_meta("native_focus_light_owner") else null
	var owner=reference.get_ref() if reference!=null else null
	if not is_instance_valid(owner): diagnose("visual.native-view-light-sample-unavailable","Missing native scene focus owner",0); return false
	owner.set_controlled(host(world.controlled_id))
	return owner.view_gate()
func tables_ready() -> bool:
	# Blood/voice controllers may add rules tables to this shared cache. Their
	# arrival must not stop ordinary effects that already have their dependencies.
	return tables.has("visualeffects") and tables.has("progfx") and tables.has("appearance")
func configure(owner) -> void:
	world=owner; client=self; world_scope={"ticket":world.generation}; process_priority=45
	persistent_area_visuals.configure(self)
	phase_admissions.clear()
	phase_admission_cache_enabled=get_script().resource_path=="res://systems/native_render/effect_world.gd"
	# This owner uses the canonical type reader and ordered stock selector.
	if get_script().resource_path=="res://systems/native_render/effect_world.gd" and compiled_selection_available:
		compiled_selection=true
	perception_visuals=preload("res://systems/native_render/perception_visuals.gd").new();perception_visuals.configure(world,_apply_perception_visual,_remove_perception_visual)
	assets=Assets.new(); add_child(assets); assets.configure(world.catalog); assets.cache_directory=world.cache_path; assets.maximum_workers=2; assets.completed.connect(prepared)
	for name in ["visualeffects","progfx","appearance","footstepsounds","prioritygroups"]: jobs[assets.request(name,2017,"2da") ]={"kind":"table","name":name}
	world_audio=preload("res://systems/native_render/effect_audio.gd").new(); add_child(world_audio); world_audio.configure(self)
	_footstep_random.seed_value(Time.get_ticks_usec())
	var combat: Variant = world.get("combat")
	if is_instance_valid(combat) and is_instance_valid(combat.rigs):
		_footstep_rigs = combat.rigs
		_footstep_rigs.animation_event.connect(_authored_footstep)
		if world.get_meta(&"alloy_world_output", false) and _footstep_rigs.has_signal(&"footfall"):
			_footstep_rigs.footfall.connect(_footfall)
	client_dummies=preload("res://systems/native_render/client_dummies.gd").new(); add_child(client_dummies); client_dummies.configure(self)
	projectiles=preload("res://systems/native_render/projectile_world.gd").new(); add_child(projectiles); projectiles.configure(self)
	attack_sounds=preload("res://systems/native_render/attack_sound_world.gd").new(); attack_sounds.configure(self,combat.engine if is_instance_valid(combat) else null)
	if is_instance_valid(combat): combat.attack_audio_ready = attack_sounds.ready
	casts=preload("res://systems/native_render/cast_visual_world.gd").new(); casts.configure(self)
	blood=preload("res://systems/native_render/blood_world.gd").new(); blood.configure(self)
	if world.has_signal("instance_removed"): world.instance_removed.connect(retire_actor_gore_profile)
	if not world.get_meta(&"alloy_world_output", false) and world.has_signal("instance_ready"):
		world.instance_ready.connect(rebind_actor_program_texture)
	parries=preload("res://systems/native_render/parry_world.gd").new(); parries.configure(self)
	special_attacks=preload("res://systems/native_render/special_attack_world.gd").new(); special_attacks.configure(self)
	equipped_attacks=preload("res://systems/native_render/equipped_attack_world.gd").new(); equipped_attacks.configure(self)
	creature_voices=preload("res://systems/native_render/creature_voice_world.gd").new(); creature_voices.configure(self)
	script_sounds=preload("res://systems/native_render/script_sound_world.gd").new(); script_sounds.configure(self)
func footstep_tables_pending() -> bool:
	for job: Dictionary in jobs.values():
		if job.kind == "table" and job.name in ["appearance","footstepsounds","prioritygroups"]: return true
	return false

func _authored_footstep(id: int, name: String, _serial: int) -> void:
	if name.nocasecmp_to("snd_footstep") == 0: _footfall(id)

func _footfall(id: int) -> void:
	if closed or not is_instance_valid(world) or world.closed or world.retiring: return
	var instance: Node3D = world.instances.get(id)
	if not is_instance_valid(instance) or instance.is_queued_for_deletion() or not instance.is_inside_tree():
		return
	var desired: Dictionary = world.desired.get(id, {})
	var source: Dictionary = desired.get("object", {})
	if source.get("objectType") != 5 or source.get("areaId") != world.area_id or source.get("replicationRemoved", false) \
			or world.installed.get(id) != desired.get("key"):
		return
	var appearance: Dictionary = source.get("appearance", {})
	var appearance_id := int(appearance.get("appearance", 65535)) & 65535
	var footstep_type := int(appearance.get("field8A4", -1))
	var soft := (int(source.get("replicated", {}).get("associateState", 0)) & 2) != 0
	var skip := bool(instance.get_meta(&"native_fade_blocked", false))
	if world.get_meta(&"alloy_world_output", false):
		# Withdrawn gameplay clocks can still advance. Only the current CX
		# body may submit a contact, whether authored or detected by the gait.
		if world_scope.get("ticket") != world.generation or not world.alloy_placement_current(id, instance): return
		var rigs: Variant = instance.get("rigs")
		if not is_instance_valid(rigs) or not rigs.has_method("alloy_actor_bound") or not rigs.alloy_actor_bound(id): return
		if not tables.has_all(["appearance","footstepsounds","prioritygroups"]) or _footstep_profiles.is_empty() \
				or not is_instance_valid(world.surface) or world.surface.table.is_empty():
			rigs.fail_alloy_footfall(id, "Missing Alloy footstep tables for actor " + str(id))
			return
		var kind := Definition.query(tables.appearance, appearance_id, "FootstepType", "integer")
		var category := Definition.query(tables.appearance, appearance_id, "SizeCategory", "integer")
		var error: String = ClassDB.class_call_static(&"NwnAlloy", &"actor_footstep", world.generation, id,
			footstep_type, int(kind.value) if kind.found else -1, int(category.value) if category.found else 0,
			int(soft), int(skip), world.surface.material_at(instance.global_position), self)
		if not error.is_empty(): rigs.fail_alloy_footfall(id, error)
		return
	if skip or not tables.has("appearance") or not is_instance_valid(world.surface): return
	if soft:
		footstep_type = 3
	elif footstep_type == -1:
		footstep_type = int(Definition.query(tables.appearance,appearance_id,"FootstepType","integer").value)
	var position := instance.global_position
	var material: int = world.surface.material_at(position)
	_play_footstep_sound(id, appearance_id, footstep_type, position, material)
	_emit_footstep_visual(id, instance, footstep_type, position, material)
	if world.has_meta(&"native_snow_footsteps"):
		var tracks: Variant = world.get_meta(&"native_snow_footsteps")
		if is_instance_valid(tracks) and Definition.query(world.surface.table,material,"IsWater","integer").value != 1:
			var size := int(Definition.query(tables.appearance,appearance_id,"SizeCategory","integer").value)
			tracks.note_step(id,instance,footstep_type,size)

func _play_footstep_sound(id: int, appearance_id: int, footstep_type: int, position: Vector3, material: int) -> void:
	if _footstep_profiles.is_empty() or not tables.has("footstepsounds"):
		return
	var priority := 17
	if id != world.controlled_id:
		var size := int(Definition.query(tables.appearance,appearance_id,"SizeCategory","integer").value)
		priority = 18 if size >= 1 and size <= 3 else 16
	_step_sound(footstep_type, priority, "", material, position)

# CX selected the row, group and any weather column. Only its request for
# an ordinary step consults the game's own surface and sound variation.
func play_actor_step(id: int, row: int, priority: int, column: String, material: int) -> bool:
	if closed or not is_instance_valid(world) or world_scope.get("ticket") != world.generation \
			or not world.get_meta(&"alloy_world_output", false) or not tables.has("footstepsounds"): return false
	var instance: Node3D = world.instances.get(id)
	if not world.alloy_placement_current(id, instance) or not instance.rigs.alloy_actor_bound(id): return false
	return _step_sound(row, priority, column, material, instance.global_position)

func _step_sound(row: int, priority: int, column: String, material: int, position: Vector3) -> bool:
	var ordinary := column.is_empty()
	if ordinary:
		column = Definition.query(world.surface.table,material,"Name","string").value
		# A blank surface skips rand(), but the table can still supply its default.
		if not column.is_empty(): column += str(_footstep_random.next() % 3)
	var cell := Definition.query(tables.footstepsounds,row,column,"string")
	if not ordinary and not cell.found: return false
	var resource: String = cell.value
	if resource.is_empty(): return false
	var profile: Dictionary = _footstep_profiles.get(priority, {})
	if profile.is_empty() or int(profile.volume) == 0: return false
	return world_audio.one_shot(resource,[position.x,-position.z,position.y],0.0,priority,0,profile.volume,0,profile.distance_range,profile.voice_limits) >= 0

func _emit_footstep_visual(id: int, instance: Node3D, footstep_type: int, position: Vector3, material: int) -> void:
	if footstep_type in [-1, 9, 10] or not world.has_method("footstep_scene_hit"):
		return
	var movement: Dictionary = world.motion.objects.get(id, {})
	if movement.is_empty():
		return
	var memory: Dictionary = movement.get("footstep_surface", {})
	var wet := int(Definition.query(world.surface.table,material,"IsWater","integer").value) == 1
	var visual := Definition.query(world.surface.table,material,"Visual","string")
	if visual.found:
		var facing: Vector3 = movement.orientation
		var forward := Vector3(facing.x, facing.z, -facing.y)
		var animation: int = world.combat.visual_animation(id, int(movement.animation))
		var height_step := float(world.surface.definition.get("transition", 0.0))
		var hit := Callable(world, "footstep_scene_hit").bind(instance)
		var placed := FootstepPlacement.place(position, forward, animation, wet, height_step, hit, memory, _footstep_random)
		create_footstep_visual(str(visual.value), placed)
	# Stock writes IsWater after the visual selection even on a blank Visual.
	memory.wet = wet
	movement.footstep_surface = memory

func _load_footstep_profiles(table: Dictionary) -> void:
	for priority in [16, 17, 18]:
		var volume := int(Definition.query(table,priority,"Volume","integer").value) & 255
		var near := float(Definition.query(table,priority,"MaxVolumeDist","integer").value)
		var far := float(Definition.query(table,priority,"MinVolumeDist","integer").value)
		var max_playing := int(Definition.query(table,priority,"MaxPlaying","integer").value) & 255
		var interrupt := int(Definition.query(table,priority,"Interrupt","integer").value)
		_footstep_profiles[priority] = {"volume":volume,"distance_range":Vector2(near,far),
			"voice_limits":Vector2i(max_playing,interrupt)}

# Keep the controlled character's loop transitions separate from the short
# shared audio/effect history. Never include actor names or inventory contents.
func record_player_effect(effect_id: int, event: String, slot: int = -1) -> void:
	if closed or not entries.has(effect_id) or not records.has(effect_id): return
	var entry: Dictionary = entries[effect_id]
	if entry.get("actor") != controlled_id or entry.get("privateToken",0) != 0 or entry.get("areaVisual",false) or entry.get("transient",false): return
	var row: Dictionary = records[effect_id]
	var runtime = entry.runtime
	var binding: Variant = entry.get("binding")
	var item := {"ticks_ms":Time.get_ticks_msec(), "event":event, "effect":effect_id,
		"visual":entry.visual, "actor":entry.actor, "lifetime":row.lifetime,
		"host":binding.get_instance_id() if is_instance_valid(binding) else 0,
		"slot":slot, "transform":row.get("definition",{}).has("effect_channels")}
	if runtime is Runtime and is_instance_valid(runtime):
		item.attached = runtime.state.attached114
		item.missing_slots = runtime.pending_geometry
		item.phase = runtime.state.programPhaseFa
	if player_effect_history.size() >= 128: player_effect_history.pop_front()
	player_effect_history.append(item)

func command(value: Dictionary) -> void:
	if closed: return
	if value.kind == "visual-status": record_player_effect(value.effectId, value.stage)
	if value.kind=="world-audio-resource":
		var job: int=assets.request(str(value.name),4,"wave-native-v1")
		if job<0: world_audio.resource_ready(int(value.resourceId),{"error":assets.failure}); return
		jobs[job]={"kind":"audio","id":int(value.resourceId)}; return
	if history.size()>=128: history.pop_front()
	history.append(value.duplicate(true))
func prepared(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var job: Dictionary=jobs[id]; jobs.erase(id)
	if not _development_model_requests.is_empty(): _request_development_model_updates()
	if job.kind == "chunk-actor":
		if id != chunk_job: return
		chunk_job = -1
		chunk_model = result
		return
	if job.kind=="projectile-table":
		var name := str(job.get("name","spells"))
		if str(result.get("error","")).is_empty():
			projectiles.accept_table(name,result.value)
			if name == "baseitems": tables[name] = result.value
		else: diagnose("projectile.table-unavailable",str(result.error),0)
		if name == "baseitems" and attack_sounds != null: attack_sounds.table_finished(name)
		return
	if job.kind=="audio": world_audio.resource_ready(int(job.id),result); return
	if job.kind=="actor-program-material":
		actor_program_materials[job.name]=result
		var waiting: Dictionary=actor_program_waiters.get(job.name,{})
		actor_program_waiters.erase(job.name)
		for request: Dictionary in waiting.values():
			var outcome:=publish_actor_program_texture(request.lease,job.name,result)
			if not outcome.available: diagnose("visual.actor-program-unavailable",str(outcome.reason),request.effect)
		return
	if job.kind=="table":
		if str(result.get("error","")).is_empty():
			tables[job.name]=result.value
			if job.name == "prioritygroups": _load_footstep_profiles(result.value)
		else:
			if job.name == "vfx_persistent": tables[job.name] = {}
			diagnose("visual.table-unavailable",str(job.name)+": "+str(result.error),0)
		if attack_sounds != null: attack_sounds.table_finished(job.name)
	elif job.kind=="model":
		if requested.get(job.name) != id or _development_model_requests.has(job.name): return
		var development: bool = job.get("development", false)
		if development:
			var error := str(result.get("error", ""))
			var candidate: Variant = result.get("value")
			var rig: Variant = candidate.get("rig_asset") if candidate is Dictionary else null
			if error.is_empty() and (not rig is Dictionary or rig.is_empty()): error = "Prepared effect rig unavailable"
			if not error.is_empty():
				if bundles.has(job.name): diagnose("visual.development-model-kept", str(job.name) + ": " + error, 0)
				else: bundles[job.name] = {"error":error}
				return
		bundles[job.name] = result
		if development: _reload_resident_effect_surfaces(job.name, result)
# A client-area message reattaches the controlled creature. Its loop list is
# updated by deltas and the server need not send a second add on travel.
# Carry only the accepted gameplay records, never a runtime, model or CX ID.
func controlled_loops_for_travel() -> Dictionary:
	if closed: return {}
	var actor := int(world.controlled_id)
	if not world.desired.has(actor) or removed_states.get(actor, false): return {}
	var source: Dictionary = world.desired[actor].object
	var owner := PresentationLifetime.token(source)
	if not owner[0][1] or not owner[1][1]: return {}
	var active: Array = []
	var pending: Array = []
	for entry in _member_entries(actor, 0):
		if entry.actor != actor or entry.privateToken != 0 or entry.areaVisual or entry.transient: continue
		if not _bound(entry) or not _live_loop(entry): continue
		var row: Dictionary = records[entry.id]
		if not row.has("presentation_lifetime") or row.get("bodyPartsReceipt", {}).get("disclosure") != owner[1][2]: continue
		active.append({"record":row.record, "receipt":row.bodyPartsReceipt})
	for event in queue:
		if event.kind == "loop" and event.id == actor and event.lifetime == owner[0][2] \
				and event.get("bodyPartsReceipt", {}).get("disclosure") == owner[1][2]:
			pending.append(event)
	if active.is_empty() and pending.is_empty(): return {}
	return {"actor":actor, "owner":owner, "active":active, "pending":pending}

func accept_controlled_loops(transfer: Dictionary) -> void:
	if transfer.is_empty(): return
	# Move the records into the destination world. The player can arrive
	# in a delta after the area commit, without another server effect add.
	if not closed:
		_arriving_loops = transfer.duplicate()
	transfer.clear()
	_resolve_arriving_loops([], [])

func _resolve_arriving_loops(objects: Array, removed: Array) -> void:
	if _arriving_loops.is_empty(): return
	var actor: int = _arriving_loops.actor
	# NetworkWorld can report OBJECT_INVALID until GameObjectUpdate/2.
	# 0xffffffff is a valid player ID. It must still match the previous owner.
	if closed or actor in removed or world.controlled_id not in [-1, 0x7f000000, actor]:
		_arriving_loops.clear()
		return
	for row in objects:
		if int(row.id) == actor and row.get("replicationRemoved", false):
			_arriving_loops.clear()
			return
	if not world.desired.has(actor): return
	var owner: Array = _arriving_loops.owner
	if not PresentationLifetime.matches(world.desired[actor].object, owner):
		_arriving_loops.clear()
		return
	if world.controlled_id != actor: return
	var active: Array = _arriving_loops.active
	var pending: Array = _arriving_loops.pending
	_arriving_loops.clear()
	# Keep server order, including multiple copies of an effect. The existing
	# visual-remove handler consumes one eligible reservation at a time.
	controlled_id = actor
	for row in active:
		reserve(actor, owner[0][2], row.record, false, 0, row.receipt)
	if not pending.is_empty():
		pending.append_array(queue)
		queue = pending

func receive_raw(message: Dictionary) -> void:
	if closed: return
	var serial:=int(message.get("serial",-1))
	if serial<=last_serial: delivery.stale+=1; return
	last_serial=serial
	for event in message.get("events",[]):
		if event.kind=="projectile": projectiles.receive(event); delivery.received+=1; continue
		if queue.size()>=512: delivery.overflow+=1; continue
		queue.append(event.duplicate(true)); delivery.received+=1
func host(id: int,_token: int=0) -> Node3D:
	if _token!=0: return client_dummies.host(id,_token) if is_instance_valid(client_dummies) else null
	return world.instances.get(id) if world.desired.has(id) else null
func observe_perception(objects: Array,controlled: int,removed: Array=[]) -> void:
	_resolve_arriving_loops(objects, removed)
	if not closed and perception_visuals!=null:perception_visuals.receive(objects,controlled)
func begin_received_perception(objects: Array,controlled: int) -> void:
	if not closed and perception_visuals!=null:perception_visuals.begin_received(objects,controlled)
func received_perception_step() -> bool:
	return true if closed or perception_visuals==null else perception_visuals.received_step()
func cancel_received_perception() -> void:
	if perception_visuals!=null:perception_visuals.cancel_received()
func _apply_perception_visual(id: int,lifetime: int,visual: int) -> int:
	var before:=next_effect
	reserve(id,lifetime,{"visualId":visual,"sourceId":0x7f000000,"bodyPart":0,"delivery":{"instant":0,"sourcePart":0,"targetPart":0,"point":[0,0,0]}},false)
	return next_effect if next_effect>before else 0
func _remove_perception_visual(id: int,effect_id: int) -> void:
	# The handler owns this exact instance; a server-sent visual6 is independent.
	if entries.has(effect_id):super.receive({"kind":"visual-remove","actorId":id,"visualId":6,"effectId":effect_id})
func configure_effect_highlight_writer(writer: Callable) -> void:
	_effect_highlight_writer=writer
func color_highlight_command(effect_id: int,actor_id: int,token: int,value: Variant) -> Dictionary:
	var began:=Timing.begin()
	var result:=_effect_renderer_target(effect_id,actor_id,token)
	if result.available:result=_write_effect_highlight(actor_id,result.instance,value)
	Timing.finish("effect_color_highlight_publish_ms",began)
	if not result.available:diagnose("visual.color-renderer-unavailable",str(result.reason),effect_id)
	return result
func _write_effect_highlight(actor_id: int,instance: Node3D,value: Variant) -> Dictionary:
	var actor: Dictionary=world.desired[actor_id].object
	if int(actor.get("objectType",0))!=5:return {"available":false,"reason":"Unsupported stock type 6 target object"}
	const EMPTY := {}
	var appearance_id:=int(actor.get("appearance",EMPTY).get("appearance",65535))&65535
	var table: Dictionary = tables.get("appearance", EMPTY)
	if not is_same(table, _appearance_table):
		_appearance_table = table
		_targetable.clear()
	if not _targetable.has(appearance_id):
		var targetable := Definition.query(table,appearance_id,"Targetable","integer")
		_targetable[appearance_id] = targetable.found and int(targetable.value) != 0
	# Creature SetHilite routes Targetable models to AnimBase +0x78. The
	# alternate +0x318/+0x31c typed item route needs its own model proof.
	if not _targetable[appearance_id]:
		return {"available":false,"reason":"Stock type 6 alternate item model unavailable"}
	if not _effect_highlight_writer.is_valid():
		return {"available":false,"reason":"Current effect target has no admitted highlight owner"}
	_mark_actor_program_touched(instance)
	if _effect_highlight_writer.call(actor_id,instance,value)!=true:
		return {"available":false,"reason":"Current effect target has no admitted highlight owner"}
	return {"available":true}

func _effect_renderer_target(effect_id: int,actor_id: int,token: int,allow_predecessor: bool=false) -> Dictionary:
	if closed or not entries.has(effect_id) or not _bound(entries[effect_id]):return {"available":false,"reason":"Effect lifetime retired"}
	var effect_entry: Dictionary=entries[effect_id]
	if int(effect_entry.actor)!=actor_id or int(effect_entry.privateToken)!=token:return {"available":false,"reason":"Alpha target does not match owning effect"}
	var instance:=host(actor_id,token)
	if not is_instance_valid(instance) or token!=0 or not world.desired.has(actor_id):return {"available":false,"reason":"Current target model is not admitted"}
	var installed_key:=str(world.installed.get(actor_id,""))
	var desired_key:=str(world.desired[actor_id].key)
	var predecessor:=installed_key!=desired_key
	if predecessor and (not allow_predecessor or not _alpha_predecessor(effect_entry,instance,installed_key)):return {"available":false,"reason":"Current target model is not admitted"}
	if instance.get("retired")==true:return {"available":false,"reason":"Effect renderer is retired"}
	return {"available":true,"instance":instance,"entry":effect_entry,"installed_key":installed_key,"desired_key":desired_key,"predecessor":predecessor,"alpha_lease":effect_entry.get("alpha_lease")}

func _alpha_predecessor(entry: Dictionary,instance: Node3D,installed_key: String) -> bool:
	# An existing program can keep publishing to its proven body while the
	# desired costume waits. Starting or rebinding still needs current art.
	var lease: Variant=entry.get("alpha_lease")
	return lease!=null and not installed_key.is_empty() and not instance.is_queued_for_deletion() \
		and entry.get("binding")==instance and lease.model==instance \
		and lease.key==installed_key and records[int(entry.id)].has("presentation_lifetime")

func _alpha_target_current(effect_id: int,actor_id: int,token: int,target: Dictionary) -> bool:
	var instance: Node3D=target.instance
	var entry: Dictionary=target.entry
	if closed or not is_instance_valid(instance) or not is_same(entries.get(effect_id),entry) or not _bound(entry) or host(actor_id,token)!=instance or instance.get("retired")==true or not world.desired.has(actor_id):
		return false
	var installed_key:=str(world.installed.get(actor_id,""))
	return installed_key==target.installed_key and str(world.desired[actor_id].key)==target.desired_key \
		and (not target.predecessor or (is_same(entry.get("alpha_lease"),target.alpha_lease) and _alpha_predecessor(entry,instance,installed_key)))

func alpha_commands(effect_id: int,actor_id: int,token: int,commands: Array) -> Dictionary:
	return _publish_alpha_commands(effect_id,actor_id,token,commands,false)

func update_alpha_commands(effect_id: int,actor_id: int,token: int,commands: Array) -> Dictionary:
	return _publish_alpha_commands(effect_id,actor_id,token,commands,false,true)

func stop_alpha_commands(effect_id: int,actor_id: int,token: int,commands: Array) -> Dictionary:
	var entry: Variant=entries.get(effect_id)
	var lease: Variant=entry.get("alpha_lease") if entry is Dictionary else null
	var result:=_publish_alpha_commands(effect_id,actor_id,token,commands,true)
	# A later phase must earn its own lease through ordinary publication.
	# A reentrant replacement can already have received a different lease.
	if lease!=null and int(entry.actor)==actor_id and int(entry.privateToken)==token and is_same(entries.get(effect_id),entry) and is_same(entry.get("alpha_lease"),lease):
		_record_type5_stop_receipt(entry,lease,result)
		entry.erase("alpha_lease")
	return result

func _record_type5_stop_receipt(entry: Dictionary,lease: Dictionary,result: Dictionary) -> void:
	if closed or not is_instance_valid(world) or world.get("closed")==true or world.get("retiring")==true or int(entry.privateToken)!=0:
		return
	var actor_id:=int(entry.actor)
	var instance: Variant=lease.model
	# A failed stop can still explain opacity on this exact incumbent.
	if not is_instance_valid(instance) or instance.is_queued_for_deletion() or instance.get("retired")==true or host(actor_id)!=instance:
		return
	var wanted: Dictionary=world.desired.get(actor_id,{})
	var lifetime: Variant=records.get(int(entry.id),{}).get("presentation_lifetime")
	if not PresentationLifetime.matches(wanted.get("object",{}),lifetime) or (not lifetime[0][1] and not lifetime[1][1]):
		return
	instance.set_meta(TYPE5_STOP_RECEIPT,{
		"effect_id":int(entry.id),"visual_id":int(entry.visual),"target_id":actor_id,
		"outcome":"published" if result.available else "rejected","reason":str(result.get("reason","")),
		"installed_matches_desired":world.installed.has(actor_id) and world.installed[actor_id]==wanted.get("key"),
		"presentation_lifetime":lifetime.duplicate(true)
	})

func _publish_alpha_commands(effect_id: int,actor_id: int,token: int,commands: Array,stopping: bool,updating: bool=false) -> Dictionary:
	var target:=_effect_renderer_target(effect_id,actor_id,token,stopping or updating)
	if not target.available:return target
	var instance: Node3D=target.instance
	var effect_entry: Dictionary=target.entry
	var model_indices: Array=instance.call("renderer_alpha_model_indices") if instance.has_method("renderer_alpha_model_indices") else [0]
	for command in commands:
		if not _alpha_target_current(effect_id,actor_id,token,target):return {"available":false,"reason":"Target changed during alpha publication"}
		var accepted:=true
		match str(command.kind):
			"set_alpha":
				_mark_actor_program_touched(instance)
				accepted=instance.has_method("set_renderer_alpha") and instance.call("set_renderer_alpha",preload("res://systems/native_render/visibility/alpha_program.gd").scalar(int(command.alpha_word)),model_indices)
			"set_vector_channel":
				_mark_actor_program_touched(instance)
				var vector: Array=[]
				for bits in command.vector_words:vector.append(preload("res://systems/native_render/visibility/alpha_program.gd").scalar(int(bits)))
				accepted=instance.has_method("set_renderer_vector") and instance.call("set_renderer_vector",int(command.channel),vector,model_indices)
			"clear_vector_channel":
				_mark_actor_program_touched(instance)
				accepted=instance.has_method("set_renderer_vector") and instance.call("set_renderer_vector",int(command.channel),null,model_indices)
			"set_visible":
				_mark_actor_program_touched(instance)
				# Type5 attach 9689f0 and zero-minimum stop 96f7a0/96fa90
				# each call 765c80 after updating the fade block.
				var lifetime:=PresentationLifetime.token(world.desired[actor_id].object)
				accepted=instance.has_method("set_presentation_draw_enabled") and instance.call("set_presentation_draw_enabled",bool(command.value),model_indices)
				if accepted and _alpha_target_current(effect_id,actor_id,token,target):
					native_reveal_written.emit(actor_id,lifetime,instance,&"immediate765c80",int(bool(command.value)))
			"set_blocked":
				_mark_actor_program_touched(instance)
				var lifetime:=PresentationLifetime.token(world.desired[actor_id].object)
				_set_effect_blocked(actor_id, instance, bool(command.value), effect_id)
				native_reveal_written.emit(actor_id,lifetime,instance,&"block765760",int(bool(command.value)))
			"refresh_visibility":pass # The mesh gate above retains root/selection membership.
			_:accepted=false
		if not accepted:return {"available":false,"reason":"Unsupported native alpha command: "+str(command.kind)}
		var lease: Variant=effect_entry.get("alpha_lease")
		var binding_changed: bool=not stopping and not target.predecessor and command.kind!="refresh_visibility" \
			and (lease==null or lease.model!=instance or lease.key!=target.installed_key)
		if (stopping or target.predecessor or binding_changed) and not _alpha_target_current(effect_id,actor_id,token,target):return {"available":false,"reason":"Target changed during alpha publication"}
		if binding_changed:
			effect_entry.alpha_lease={"model":instance,"key":target.installed_key}
	return {"available":true,"attachment_scope":"base model; child propagation remains explicit","scene_detach_parity":false}
var _waiting_effect_resumes: Dictionary = {}

func _resume_bound_owners() -> void:
	# A cancellation can arrive between unloading a model and installing
	# its replacement. Resume only the same disclosed actor once bound.
	for actor: int in _waiting_effect_resumes.keys():
		if closed: return
		var token: Variant = _waiting_effect_resumes.get(actor)
		if token == null: continue
		var source: Variant = world.desired.get(actor)
		if source == null or not PresentationLifetime.matches(source.object, token) or not actor_effects.has(actor) and indexed_membership:
			_waiting_effect_resumes.erase(actor)
			continue
		var current: Node3D = host(actor)
		if is_instance_valid(current) and current == world.instances.get(actor):
			_set_effect_blocked(actor, current, false, -1)

func _effect_owner_blocked(actor: int) -> bool:
	var block: Variant = blocked_effect_owners.get(actor)
	if block == null: return false
	var source: Variant = world.desired.get(actor)
	if source == null or not PresentationLifetime.matches(source.object, block.lifetime):
		blocked_effect_owners.erase(actor)
		return false
	return true

func _set_effect_blocked(actor: int, instance: Node3D, blocked: bool, effect_id: int) -> void:
	# 0x140765760 stores the object flag before notifying other effects.
	# Only the explicit program command sets it. Ordinary hidden objects
	# and offscreen models do not suspend their clocks.
	_waiting_effect_resumes.erase(actor)
	instance.set_meta("native_fade_blocked", blocked)
	if not world.desired.has(actor): return
	if blocked:
		blocked_effect_owners[actor] = {"lifetime":PresentationLifetime.token(world.desired[actor].object), "effect":effect_id}
	else:
		blocked_effect_owners.erase(actor)
	phase_admissions.erase(actor)
	for entry in _member_entries(actor, 0):
		if closed or instance != world.instances.get(actor) or _effect_owner_blocked(actor) != blocked: break
		if entry.actor != actor or entry.privateToken != 0 or entry.areaVisual \
				or not is_same(entries.get(entry.id), entry) or not _bound(entry): continue
		var runtime := entry.runtime as Runtime
		if runtime == null or (int(runtime.state.visualF8) & 65535) == 355: continue
		if blocked:
			runtime.suspend_presentation()
			# A stop writer may synchronously remove the blocker before
			# suspend clears D8. In that case finish restoring this row.
			if closed or runtime.closed or not is_same(entries.get(entry.id), entry) \
					or instance != world.instances.get(actor) or _effect_owner_blocked(actor) or not _bound(entry): continue
		if not runtime.closed:
			if not runtime.state.startedF0: runtime.clock.start()
			if not runtime.closed and is_same(entries.get(entry.id), entry): runtime.place_models()
	phase_admissions.erase(actor)

func retire_actor_gore_profile(actor_id: int) -> void:
	if not actor_gore_profiles.has(actor_id): return
	var object_value: Variant=object(actor_id)
	var profile: Dictionary=actor_gore_profiles[actor_id]
	if object_value==null or int(object_value.get("nativeLifetime",0))!=profile.lifetime or PresentationLifetime.token(object_value)!=profile.presentation:
		actor_gore_profiles.erase(actor_id)
func active_actor_texture(actor_id: int) -> String:
	if closed or not actor_gore_profiles.has(actor_id): return ""
	retire_actor_gore_profile(actor_id)
	if not actor_gore_profiles.has(actor_id): return ""
	return actor_gore_profiles[actor_id].state.texture

func rebind_actor_program_texture(actor_id: int,_object: Dictionary,instance: Node3D) -> void:
	var began:=Timing.begin()
	retire_actor_gore_profile(actor_id)
	if not actor_gore_profiles.has(actor_id):
		Timing.finish("instance_ready_effect_texture_ms",began)
		return
	var profile: Dictionary=actor_gore_profiles[actor_id]
	if profile.model!=instance.get_instance_id():
		profile.model=instance.get_instance_id()
		profile.materials.clear()
	var result:=request_actor_program_texture(actor_id,instance,profile,0)
	if not result.available: diagnose("visual.actor-program-unavailable",str(result.reason),0)
	Timing.finish("instance_ready_effect_texture_ms",began)
func request_actor_program_texture(actor_id: int,model: Node3D,profile: Dictionary,effect_id: int) -> Dictionary:
	var name:=str(profile.state.texture).to_lower()
	if name.is_empty(): return {"available":true}
	var lease:=GoreModel.capture(world,actor_id,model)
	if lease.is_empty(): return {"available":false,"reason":"Texture override target retired before preparation"}
	if actor_program_materials.has(name): return publish_actor_program_texture(lease,name,actor_program_materials[name])
	if not actor_program_waiters.has(name):
		var job: int=assets.request(name,2072,"programmed-material")
		if job<0: return {"available":false,"reason":assets.failure}
		jobs[job]={"kind":"actor-program-material","name":name}
		actor_program_waiters[name]={}
	actor_program_waiters[name][actor_id]={"lease":lease,"effect":effect_id}
	return {"available":true}
func publish_actor_program_texture(lease: Dictionary,name: String,record: Dictionary) -> Dictionary:
	if not GoreModel.current(world,lease) or not actor_gore_profiles.has(lease.actor): return {"available":true}
	var profile: Dictionary=actor_gore_profiles[lease.actor]
	if str(profile.state.texture).to_lower()!=name: return {"available":true}
	if not str(record.get("error","")).is_empty(): return {"available":false,"reason":record.error}
	var model: Node3D=lease.expected.get_ref()
	_mark_actor_program_touched(model)
	if not ActorProgramMaterial.replace(model,world.pool,record,profile.materials):
		return {"available":false,"reason":"Actor model has no supported private stock texture receiver"}
	return {"available":true}
func actor_gore_program(effect_id: int,actor_id: int,token: int,type: int,program: Dictionary,active: bool) -> Dictionary:
	if closed or token!=0 or not entries.has(effect_id): return {"available":false,"reason":"Actor program lifetime is unavailable"}
	var entry: Dictionary=entries[effect_id]
	if int(entry.actor)!=actor_id or int(entry.privateToken)!=token or not _bound(entry):
		return {"available":false,"reason":"Actor program target has retired"}
	var actor: Dictionary=world.desired[actor_id].object
	if type in [8,9]:
		if not active: return {"available":true}
		var request:={"effect":effect_id,"actor":actor_id,"type":type,"lifetime":PresentationLifetime.token(actor),
			"receipt":records[effect_id].get("bodyPartsReceipt",{})}
		if not actor_gore_waiters.any(func(waiting):return waiting.actor==actor_id):
			var outcome:=apply_actor_gore_request(request)
			if not outcome.get("waiting",false): return outcome
		if actor_gore_waiters.size()>=512: return {"available":false,"reason":"Programmed model admission queue is full"}
		actor_gore_waiters.append(request)
		return {"available":true}
	var model:=host(actor_id)
	if not is_instance_valid(model) or model.get("retired")==true or str(world.installed.get(actor_id,""))!=str(world.desired[actor_id].key):
		return {"available":false,"reason":"Actor program target model has not been admitted"}
	var creature:=int(actor.objectType)==5
	retire_actor_gore_profile(actor_id)
	var profile: Dictionary=actor_gore_profiles.get(actor_id,{})
	var state: Dictionary=profile.get("state",ActorGoreProgram.empty())
	if type==1:
		var alloy := bool(world.get_meta(&"alloy_world_output", false))
		if profile.is_empty():
			if not active: return {"available":true}
			profile={"lifetime":int(actor.get("nativeLifetime",0)),"presentation":PresentationLifetime.token(actor),"state":state}
			if not alloy:
				profile.model=model.get_instance_id()
				profile.materials={}
			actor_gore_profiles[actor_id]=profile
		elif not alloy and profile.model!=model.get_instance_id():
			profile.model=model.get_instance_id()
			profile.materials.clear()
		if active:
			ActorGoreProgram.activate(state,program,creature)
		else:
			if not alloy: ActorProgramMaterial.restore(profile.materials)
			var previous:=ActorGoreProgram.deactivate(state,int(program.id))
			if previous!=0: ActorGoreProgram.activate(state,state.rows[previous],creature)
		if alloy:
			_mark_actor_program_touched(model)
			world.alloy_program_texture.emit(actor_id,model,not active,state.texture)
			return {"available":true}
		return request_actor_program_texture(actor_id,model,profile,effect_id)
	return {"available":false,"reason":"Unknown actor appearance program"}

func apply_actor_gore_request(request: Dictionary) -> Dictionary:
	var actor_id:=int(request.actor)
	if closed or world.closed or world.retiring or not world.desired.has(actor_id): return {"available":true}
	var actor: Dictionary=world.desired[actor_id].object
	if PresentationLifetime.token(actor)!=request.lifetime: return {"available":true}
	var receipt: Dictionary=request.receipt
	var revision:=GoreModel.body_parts_revision(actor)
	var expired_write:=false
	if not receipt.is_empty():
		var received_revision:=GoreModel.sequence(receipt.get("revision"))
		var disclosure:=GoreModel.sequence(receipt.get("disclosure"))
		if received_revision<0 or disclosure<0 or disclosure!=GoreModel.sequence(actor.get("clientKnownLifetime")):
			return {"available":true}
		if received_revision>revision: return {"waiting":true}
		expired_write=received_revision<revision
	var model:=host(actor_id)
	var model_exists: bool=is_instance_valid(model) and not model.is_queued_for_deletion() and model.get("retired")!=true
	var model_current: bool=model_exists and world.installed.get(actor_id)==world.desired[actor_id].key
	if not model_exists or not expired_write and not model_current:
		if not receipt.is_empty() and not world.failed_objects.has(actor_id): return {"waiting":true}
		return {"available":false,"reason":"Actor program target model has not been admitted"}
	var creature:=int(actor.objectType)==5
	retire_actor_gore_profile(actor_id)
	var state: Dictionary=actor_gore_profiles.get(actor_id,{}).get("state",ActorGoreProgram.empty())
	var violence: int=blood.gore() if is_instance_valid(blood) else 1
	if int(request.type)==8:
		if not ActorGoreProgram.unload_admitted(violence,creature,state): return {"available":true}
		if expired_write or model.has_meta(GoreModel.UNLOADED): return {"available":true}
		var lease:=GoreModel.capture(world,actor_id,model,true)
		# An authored DeleteModel may follow ChunkModel while the latter
		# waits for its c_dummy asset. Keep their physical order.
		for index in range(actor_chunk_requests.size()-1,-1,-1):
			var pending: Dictionary=actor_chunk_requests[index]
			if int(pending.lease.actor)==actor_id and GoreModel.current(world,pending.lease):
				pending.unload=true
				return {"available":true}
		return publish_gore_model(lease,{})
	var appearance_id:=int(actor.get("appearance",{}).get("appearance",65535))&65535
	var table: Dictionary=tables.get("appearance",{})
	var size:=int(Definition.query(table,appearance_id,"sizecategory","integer").value)
	var blood_color:=str(Definition.query(table,appearance_id,"bloodcolr","string").value)
	var row:=ActorGoreProgram.chunk_visual(violence,int(world.area_id)>0,creature,size,blood_color,state)
	if row<0: return {"available":true}
	# Stock admits the standalone area visual before attempting c_dummy. A
	# newer body publication can obsolete the write while the visual continues.
	var lease:=GoreModel.capture(world,actor_id,model,true) if not expired_write else {}
	if not expired_write and lease.is_empty(): return {"available":false,"reason":"Chunk target retired before its model could be captured"}
	var impact: Array=lease.impact if not lease.is_empty() else GoreModel.impact(model,actor_id,world)
	# ChunkModel 9693d0 hides its current actor before the standalone
	# visual and before c_dummy resolution. Plain UnloadModel does not.
	if not lease.is_empty():
		_mark_actor_program_touched(model)
		native_reveal_written.emit(actor_id,lease.lifetime,model,&"chunk9693d0",0)
	var area_effect:=create_area_visual({"visualId":row,"position":impact})
	if not expired_write: actor_chunk_requests.append({"effect":request.effect,"lease":lease})
	if area_effect==0: return {"available":false,"reason":"The standalone chunk visual could not be admitted"}
	return {"available":true}
func publish_gore_model(lease: Dictionary,bundle: Dictionary) -> Dictionary:
	var prepared:=GoreModel.prepare(world,lease,bundle)
	if prepared.has("error"): return {"available":false,"reason":prepared.error}
	var replacement: Node3D=prepared.model
	if not world.publish_programmed_actor_model(lease,replacement,prepared.native_models):
		if is_instance_valid(replacement) and not replacement.is_queued_for_deletion(): replacement.retire()
		return {"available":false,"reason":"Actor presentation changed before replacement publication"}
	return {"available":true}
func advance_actor_gore_waiters() -> void:
	if actor_gore_waiters.is_empty(): return
	var pending:=actor_gore_waiters
	actor_gore_waiters=[]
	var waiting_actors:={}
	for request in pending:
		var id:=int(request.actor)
		if waiting_actors.has(id):
			actor_gore_waiters.append(request)
			continue
		var outcome:=apply_actor_gore_request(request)
		if outcome.get("waiting",false):
			waiting_actors[id]=true
			actor_gore_waiters.append(request)
		elif not outcome.available:
			diagnose("visual.actor-program-unavailable",str(outcome.reason),request.effect)
func ensure_chunk_model() -> bool:
	if closed: return false
	if not world.get_meta(&"alloy_world_output", false):
		return ensure_models({ActorGoreProgram.DUMMY_MODEL:true})
	# Only the gameplay rig is needed here. A regular effect with the same
	# resref has a different material owner and must not share this request.
	if not chunk_model.is_empty(): return true
	if chunk_job >= 0: return false
	var name: String = assets.alloy_primary_model(ActorGoreProgram.DUMMY_MODEL)
	if name.is_empty(): return false
	chunk_job = assets.request(name, 2002, "actor-model", {"relevant_tracks":true, "alloy_actor_materials":true})
	if chunk_job >= 0: jobs[chunk_job] = {"kind":"chunk-actor"}
	return false

func advance_gore_models() -> void:
	advance_actor_gore_waiters()
	if actor_chunk_requests.is_empty(): return
	var alloy := bool(world.get_meta(&"alloy_world_output", false))
	if not ensure_chunk_model():
		if (chunk_job < 0 if alloy else not requested.has(ActorGoreProgram.DUMMY_MODEL)):
			var reason := "Cannot request the original c_dummy replacement model"
			if alloy: reason += ": " + str(assets.failure)
			for request in actor_chunk_requests:
				diagnose("visual.actor-program-unavailable",reason,request.effect)
			actor_chunk_requests.clear()
		return
	var pending:=actor_chunk_requests
	actor_chunk_requests=[]
	var dummy: Dictionary = chunk_model if alloy else bundles[ActorGoreProgram.DUMMY_MODEL]
	var published: Dictionary={}
	for request: Dictionary in pending:
		var original: Dictionary=request.lease
		var lease:=original
		var id:=int(lease.actor)
		var owned: Dictionary=published.get(id,{})
		if not owned.is_empty() and original.expected.get_ref()==owned.source and original.lifetime==owned.lifetime and original.key==owned.key and original.body_parts_revision==owned.body_parts_revision:
			# Only a publication completed by this queue can advance another
			# request's model pointer. An outside appearance change stays stale.
			lease=GoreModel.capture(world,id,owned.replacement,true)
		if not GoreModel.current(world,lease): continue
		if not str(dummy.get("error","")).is_empty():
			diagnose("visual.actor-program-unavailable",str(dummy.error),request.effect)
		else:
			var outcome:=publish_gore_model(lease,dummy)
			if not outcome.available: diagnose("visual.actor-program-unavailable",str(outcome.reason),request.effect)
		if request.get("unload",false):
			var unloading:=GoreModel.capture(world,id,host(id),true)
			if unloading.get("lifetime")==lease.lifetime and unloading.get("key")==lease.key and unloading.get("body_parts_revision")==lease.body_parts_revision:
				var outcome:=publish_gore_model(unloading,{})
				if not outcome.available: diagnose("visual.actor-program-unavailable",str(outcome.reason),request.effect)
		var replacement:=host(id)
		if is_instance_valid(replacement) and replacement!=lease.expected.get_ref():
			published[id]={"source":original.expected.get_ref(),"replacement":replacement,"lifetime":lease.lifetime,"key":lease.key,"body_parts_revision":lease.body_parts_revision}
func _bound(entry: Dictionary) -> bool:
	if int(entry.privateToken)!=0: return is_instance_valid(client_dummies) and client_dummies.has(int(entry.actor),int(entry.privateToken))
	var received: Variant = world.desired.get(int(entry.actor))
	var record: Variant = records.get(int(entry.id))
	if received == null or record == null: return false
	var source: Dictionary = received.object
	if int(source.get("nativeLifetime",0))!=int(record.lifetime):return false
	return not record.has("presentation_lifetime") or PresentationLifetime.matches(source,record.presentation_lifetime)
func _selection_entries(actor: int,token: int) -> Array:
	# The canonical filter has no authored hooks. Project the shared owner's
	# current lifetime once for this invocation, before any runtime state getter
	# or selector callback. Nothing survives a phase, selection or nested call.
	# Custom owners keep their imperative _bound calls and observable ordering.
	if not reuse_selection_inputs or get_script().resource_path!="res://systems/native_render/effect_world.gd":return super._selection_entries(actor,token)
	if token!=0 and is_instance_valid(client_dummies) and (not client_dummies.get_script() is GDScript or client_dummies.get_script().resource_path!="res://systems/native_render/client_dummies.gd"):return super._selection_entries(actor,token)
	# This filter only reads sealed canonical dictionaries. The returned
	# selected array still snapshots references before any selector callback.
	var members:=_member_entries(actor,token,false)
	var selected: Array=[]
	if members.is_empty():return selected
	selection_owner_projections+=1
	var source: Dictionary={}
	var lifetime:=0
	if token!=0:
		if not is_instance_valid(client_dummies) or not client_dummies.has(actor,token):return selected
	else:
		if not world.desired.has(actor):return selected
		source=world.desired[actor].object;lifetime=int(source.get("nativeLifetime",0))
	var presentation: Array=[]
	var presentation_ready:=false
	var singleton:=members.size()==1
	for entry in members:
		if entry.areaVisual or entry.actor!=actor or entry.privateToken!=token or entry.runtime==null:continue
		if token==0:
			var record: Variant=records.get(int(entry.id))
			if record==null:continue
			if int(record.lifetime)!=lifetime:continue
			if record.has("presentation_lifetime"):
				if singleton:
					selection_presentation_projections+=1
					if not PresentationLifetime.matches(source,record.presentation_lifetime):continue
				else:
					if not presentation_ready:
						presentation=PresentationLifetime.token(source);presentation_ready=true;selection_presentation_projections+=1
					if record.presentation_lifetime!=presentation:continue
		selected.append(entry)
	return selected
func _competing_entries(current: Dictionary) -> Array:
	if not reuse_selection_inputs or get_script().resource_path!="res://systems/native_render/effect_world.gd":return super._competing_entries(current)
	if int(current.privateToken)!=0 and is_instance_valid(client_dummies) and (not client_dummies.get_script() is GDScript or client_dummies.get_script().resource_path!="res://systems/native_render/client_dummies.gd"):return super._competing_entries(current)
	# No bound callbacks occur in the canonical projection. The same ordered
	# fresh input walk is valid for competing removal as for normal selection.
	return _selection_entries(int(current.actor),int(current.privateToken))

func stock_selected_projection_source(world_id: int, generation: int) -> Dictionary:
	if closed or not is_instance_valid(world) or not world.is_inside_tree() or world.get_instance_id() != world_id:
		return {"available": false}
	if world.closed or world.retiring or world.generation != generation or world_scope.get("ticket") != generation:
		return {"available": false}
	var actor: int = world.controlled_id
	if actor >= 0:
		if not is_instance_valid(host(actor)): return {"available": false}
		for entry: Dictionary in _selection_entries(actor, 0):
			var state: Dictionary = entry.runtime.state
			if state.programType10d != 4 or state.finishedF4 or not state.attached114 or not state.shadow108:
				continue
			# Stock returns the first qualifying entry's Gob, even if that
			# particular entry has no Gob. Do not advance to a later result.
			var model: NativeModel = state.proceduralB8
			if not is_instance_valid(model): break
			var source := model.stock_projection_light()
			return {"available": true, "effect": model, "light": source.light} if source.available else source
	return {"available": true, "effect": null, "light": null}

func _type_scoped_phase_selection() -> bool:
	# Custom presentation owners and dummy hooks keep their generic call order.
	if not type_scoped_phase_selection or get_script().resource_path != "res://systems/native_render/effect_world.gd":
		return false
	if not is_instance_valid(client_dummies): return true
	var script: Script = client_dummies.get_script()
	return script is GDScript and script.resource_path == "res://systems/native_render/client_dummies.gd"

func stock_reveal_effect_absent(actor: int) -> bool:
	if closed or not indexed_membership or get_script().resource_path != "res://systems/native_render/effect_world.gd":
		return false
	# Pending and live public effects share this bucket. Even an attached
	# non-Type5 runtime can change program in place without a membership edit.
	var tokens: Variant = actor_effects.get(actor)
	return tokens == null or not tokens.has(0) or tokens[0].is_empty()

static func _mark_actor_program_touched(instance: Node3D) -> void:
	# Effect callbacks can publish before returning failure, and retiring an
	# effect's record does not recreate its physical material or reveal state.
	if not instance.has_meta(ACTOR_PROGRAM_TOUCHED):
		instance.set_meta(ACTOR_PROGRAM_TOUCHED,true)

func can_retain_actor_shell(id: int, instance: Node3D, old_lifetime: Array) -> bool:
	# Called before the old disclosure is withdrawn. There is no equivalent
	# effect reset after that boundary because publications require this key.
	if closed or not is_instance_valid(world) or world.closed or world.retiring:
		return false
	if not is_instance_valid(instance) or instance.is_queued_for_deletion() or instance.get("retired") == true or world.instances.get(id) != instance:
		return false
	var wanted: Dictionary = world.desired.get(id,{})
	var source: Dictionary = wanted.get("object",{})
	if source.get("objectType") != 5 or source.get("replicationRemoved",false) or not PresentationLifetime.matches(source,old_lifetime):
		return false
	if not wanted.has("key") or not world.installed.has(id) or world.installed[id] != wanted.key:
		return false
	if not stock_reveal_effect_absent(id) or actor_gore_profiles.has(id) or instance.has_meta(ACTOR_PROGRAM_TOUCHED) \
			or instance.has_meta(GoreModel.PREPARED) or instance.has_meta(GoreModel.UNLOADED) or instance.get_meta("native_fade_blocked",false):
		return false
	# Other actors' beams can read this Actor's original source Parts.
	for record: Dictionary in records.values():
		if record.record.get("sourceId") == id: return false
	for event: Dictionary in queue:
		if _effect_event_mentions_actor(event,id): return false
	for request in actor_gore_waiters:
		if request.actor == id: return false
	for request in actor_chunk_requests:
		if request.lease.actor == id: return false
	# Local side owners can carry the old physical binding or nativeLifetime
	# even when the public effect bucket is empty.
	if is_instance_valid(casts):
		if casts.records.has(id) or casts.cast_states.has(id): return false
		for entry: Dictionary in casts.releases:
			if entry.id == id: return false
	if is_instance_valid(equipped_attacks) and equipped_attacks.records.has(id): return false
	if is_instance_valid(special_attacks) and special_attacks.records.has(id): return false
	if is_instance_valid(blood):
		if blood.owners.has(id): return false
		for entry: Dictionary in blood.queue:
			if entry.id == id: return false
	if is_instance_valid(parries):
		for entry: Dictionary in parries.queue:
			if entry.source.id == id or entry.target.id == id: return false
	if is_instance_valid(creature_voices):
		if creature_voices.records.has(id): return false
		for entry: Dictionary in creature_voices.queue:
			if entry.id == id: return false
	if is_instance_valid(projectiles):
		for entry: Dictionary in projectiles.active.values():
			if entry.targetId == id or entry.sourceId == id: return false
		for entry: Dictionary in projectiles.queue:
			if _effect_event_mentions_actor(entry.event,id): return false
	return true

static func _effect_event_mentions_actor(event: Dictionary,id: int) -> bool:
	if event.get("id") == id: return true
	if event.kind == "loop":
		for change: Dictionary in event.changes:
			if change.get("target") == id: return true
	elif event.kind in ["instant","projectile"]:
		var packet: Dictionary = event.message.get("header",event.message)
		return packet.get("sourceId") == id or packet.get("targetId") == id
	return false

func _advance_bound_duration(entry: Dictionary, delta: float) -> int:
	# The public owner already admitted every member of this lifetime. Check
	# the current actor, disclosure and model once, before any effect callback.
	if not indexed_membership or not reuse_selection_inputs: return DurationStep.DECLINED
	var actor: int = entry.actor
	var cached: Variant = phase_admissions.get(actor)
	if cached == null or cached.selection_candidates == null:
		return DurationStep.DECLINED
	if removed_states.get(actor, false) or cached.selected.size() != actor_effects[actor][0].size():
		return DurationStep.DECLINED
	var pivot: Node3D = world.instances.get(actor)
	if pivot == null or entry.binding != pivot: return DurationStep.DECLINED
	var runtime := entry.runtime as Runtime
	if runtime == null or runtime.pending_geometry or not runtime._ordinary_phase_host_read or runtime._target_id != actor or runtime._target_token != 0:
		return DurationStep.DECLINED
	var state := runtime.state
	if state.target54 != actor or state.programPhaseFa != 2 or not state.updateProgramD8 \
			or not state.attached114 or is_instance_valid(state.proceduralB8):
		return DurationStep.DECLINED
	var received: Variant = world.desired.get(actor)
	if received == null: return DurationStep.DECLINED
	var source: Dictionary = received.object
	if not is_same(cached.lifetime, source.get("nativeLifetime")) \
			or not is_same(cached.disclosure, source.get("clientKnownLifetime", source.get("disclosureLifetime"))):
		return DurationStep.DECLINED
	var clock: EffectClock = runtime.clock
	# 0x140972090 has exactly two ticking program types. A passive duration
	# with no timer or observable selection still advances its own clock.
	if runtime._duration_type != 5 and runtime._duration_type != 6:
		# Never extend a shared admission past an arbitrary sound writer.
		# Even an empty SoundDuration usually has a live +0x118 handle.
		if state.sound118 != null and (not is_instance_valid(world_audio) \
				or world_audio.get_script() != Runtime.NativeEffectAudio \
				or runtime.phase.clock_sound_position != world_audio.move_visual_clock):
			return DurationStep.DECLINED
		if not clock.advance_passive(delta, pivot): return DurationStep.DECLINED
		if not cached.selection_candidates.is_empty() and _needs_selection(cached.selection_candidates, _selection_type(state)):
			return DurationStep.UPDATED
		return DurationStep.PASSIVE

	var phase: EffectPhases = runtime.phase
	if not clock.started or clock.closed or phase.disposed or not is_same(clock.runtime, phase) \
			or not phase.clock_sound_position.is_valid() or not phase.clock_host_position.is_valid() \
			or (int(state.programsD0[1]) & 65535) != runtime._duration_id:
		return DurationStep.DECLINED
	# Commit exactly once. No fallback or replay after invoking a writer.
	clock.last_native_quiet = false
	var step := clock.begin_step(delta)
	if runtime._duration_type == 6:
		var rgb := EffectColor.sample(state, runtime.color_first, runtime.color_second, runtime._color_period)
		_publish_duration_color(entry.id, actor, pivot, received, rgb)
		# 0x1409722df adds to the *live* counter after the model callback.
		state.programRemainingCc = (int(state.programRemainingCc) + step) & 0xffffffff
	else:
		runtime.update_bound_alpha(step)
	if phase.disposed or clock.closed: return DurationStep.UPDATED
	# Keep the three model slots, positional sound and retirement after the
	# program, including any timers armed by its synchronous callback.
	var timers: Array = state.modelRemaining5c
	if state.programPhaseFa == 2 and not state.retiringE8 \
			and timers[0] == 0 and timers[1] == 0 and timers[2] == 0 \
			and (state.sound118 == null or (is_instance_valid(pivot) and is_instance_valid(world_audio) \
				and world_audio.get_script() == Runtime.NativeEffectAudio and phase.clock_sound_position == world_audio.move_visual_clock)):
		if state.sound118 != null: world_audio.move_visual_clock(int(state.sound118), pivot.global_position)
		clock.frames += 1
		# After a callback, only a still-live, completely attached owner can
		# have no selection work for any type. Phase 2 cannot be retired.
		if cached.selection_candidates.is_empty() and is_same(phase_admissions.get(actor), cached) \
				and is_same(entries.get(entry.id), entry) and is_same(runtime, entry.runtime) \
				and is_same(world.desired.get(actor), received) and is_same(source, received.object) \
				and is_same(cached.lifetime, source.get("nativeLifetime")) \
				and is_same(cached.disclosure, source.get("clientKnownLifetime", source.get("disclosureLifetime"))):
			return DurationStep.SETTLED
		return DurationStep.UPDATED
	phase.finish_program_step(step, pivot, true)
	clock.finish_step()
	return DurationStep.UPDATED

func _passive_followers(first: Dictionary, ids: Array, next: int, delta: float) -> int:
	# The owner and all its public members were admitted at the start of
	# this run. Reuse that proof only until the next possible side effect.
	# No reordering across actors, callbacks, status changes or phase edges.
	var actor: int = first.actor
	var cached: Variant = phase_admissions.get(actor)
	if cached == null or cached.selection_candidates == null: return 0
	# An unrelated view-gated light need not split a run of passive
	# effects. The lead already proved no action for its own live type.
	# Other types need a new proof unless every candidate was settled.
	var proven_type: int = -1 if cached.selection_candidates.is_empty() else _selection_type(first.runtime.state)
	var pivot: Node3D = first.binding
	var sound_writer: Callable
	if is_instance_valid(world_audio) and world_audio.get_script() == Runtime.NativeEffectAudio:
		sound_writer = world_audio.move_visual_clock
	var index := next
	while index < ids.size():
		var entry: Variant = entries.get(ids[index])
		if entry == null or entry.actor != actor or entry.privateToken != 0 or entry.removed \
				or entry.transient or entry.areaVisual or entry.binding != pivot: break
		var runtime := entry.runtime as Runtime
		if runtime == null or runtime.pending_geometry or not runtime._ordinary_phase_host_read or runtime._target_id != actor or runtime._target_token != 0: break
		var state := runtime.state
		if state.target54 != actor or not state.attached114 \
				or not state.updateProgramD8 or is_instance_valid(state.proceduralB8) \
				or not _duration_status_current(entry, state): break
		if state.sound118 != null and runtime.phase.clock_sound_position != sound_writer: break
		if proven_type >= 0 and _selection_type(state) != proven_type: break
		var clock: EffectClock = runtime.clock
		if not clock.advance_passive(delta, pivot): break
		index += 1
	return index - next

func _publish_duration_color(id: int, actor: int, pivot: Node3D, received: Dictionary, rgb: Vector3) -> void:
	# The same actor, effect record and live host were just validated. No
	# callback intervenes before this check. Retain the renderer and model
	# gates, including targetability, and never cache a write across programs.
	var started := Timing.begin()
	var result: Dictionary
	if closed or str(world.installed.get(actor, "")) != str(received.key):
		result = {"available":false, "reason":"Current target model is not admitted"}
	elif pivot.get("retired") == true:
		result = {"available":false, "reason":"Effect renderer is retired"}
	else:
		result = _write_effect_highlight(actor, pivot, rgb)
	Timing.finish("effect_color_highlight_publish_ms", started)
	if not result.available: diagnose("visual.color-renderer-unavailable", str(result.reason), id)

func _phase_admission(actor: int,token: int) -> Variant:
	if token!=0 or not indexed_membership or not reuse_selection_inputs: return null
	var received: Variant=world.desired.get(actor)
	if received==null:
		phase_admissions.erase(actor)
		return null
	var source: Dictionary=received.object
	var lifetime: Variant=source.get("nativeLifetime")
	var disclosure: Variant=source.get("clientKnownLifetime",source.get("disclosureLifetime"))
	var cached: Variant=phase_admissions.get(actor)
	if cached!=null and is_same(cached.lifetime,lifetime) and is_same(cached.disclosure,disclosure):
		if Timing.enabled: Timing.count("count_effect_phase_admission_reused",1)
		return cached
	if (lifetime!=null and not (lifetime is int or lifetime is float)) or (disclosure!=null and not (disclosure is int or disclosure is float)):
		phase_admissions.erase(actor)
		return null
	# Membership and runtime assignment evict this actor before any callbacks.
	# A cache hit still checks both received lifetime fields. The cached arrays
	# retain physical order, and their state dictionaries remain live.
	var selected:=_selection_entries(actor,token)
	cached={"selected":selected,"states":_selection_states(selected),"lifetime":lifetime,"disclosure":disclosure,
		"selection_candidates":_selection_candidates(selected)}
	phase_admissions[actor]=cached
	return cached

# An attached, ungated scope-zero entry cannot produce a selector action.
# Keep the other states live: a light with a view gate must still arbitrate
# its own type, even when the rest of the actor's effects are settled.
# Runtime attachment and scope writes evict this list before any callbacks.
func _selection_candidates(selected: Array) -> Variant:
	var candidates := []
	for entry in selected:
		var runtime = entry.runtime
		if runtime.get_script() != Runtime: return null
		var state: Dictionary = runtime.state
		var visual := int(state.visualF8) & 65535
		if not state.attached114 or state.scope10c or state.field110 or visual == 182 or (visual >= 242 and visual <= 244):
			candidates.append(state)
	return candidates

func _selection_snapshot(actor: int,token: int) -> Dictionary:
	# This private schema has no custom bound/property providers. Subclasses
	# keep the general path so overridden lifetime hooks cannot be bypassed.
	if get_script().resource_path!="res://systems/native_render/effect_world.gd": return {}
	compiled_snapshot_calls+=1
	if not compiled_snapshot_available: return {"error":"Native visual snapshot is unavailable"}
	var live_dummies:=is_instance_valid(client_dummies)
	return ClassDB.class_call_static("NwnParticleKernel","visual_snapshot",_member_entries(actor,token),actor,token,world.desired,records,client_dummies.entries if live_dummies else {},not live_dummies or client_dummies.closed)
func anchor(id: int,_token: int,part: String) -> Node3D:
	if _token!=0: return client_dummies.anchor(id,_token,part) if is_instance_valid(client_dummies) else null
	var instance:=host(id)
	if not is_instance_valid(instance): return null
	if instance.get("rigs")!=null: return instance.rigs.node_for(id,0,part)
	for node in instance.get("parts") if instance.get("parts") is Array else []:
		if str(node.get_meta("native_part_name","")).to_lower()==part.to_lower(): return node
	return instance if part=="root" else null
func descriptor(id: int,token: int=0) -> Dictionary:
	if token!=0: return client_dummies.descriptor(id,token) if is_instance_valid(client_dummies) else {}
	var instance:=host(id)
	if instance==null or str(world.installed.get(id,""))!=str(world.desired[id].key): return {}
	var object: Dictionary=world.desired[id].object; var parts: Array=[]; var name:=""
	if instance.has_meta(GoreModel.UNLOADED):
		return {"type":int(object.objectType),"parts":parts,"loadedName":name}
	if instance.get("rigs")!=null:
		var rig: Dictionary=instance.rigs.entities[id]
		for index in rig.model_parts[0]: parts.append(rig.authored_names[int(index)])
		name=str(instance.model_names[0])
	else:
		for node in instance.get("parts") if instance.get("parts") is Array else []: parts.append(str(node.get_meta("native_part_name","")))
		name=str(instance.get_meta("native_model_name",""))
	return {"type":int(object.objectType),"parts":parts,"loadedName":name}
func reserve(actor_id: int,lifetime: int,record: Dictionary,transient: bool,token: int=0,body_parts_receipt: Dictionary={}) -> void:
	if entries.size()>=512: delivery.overflow+=1; diagnose("visual.capacity","Native physical effect list reached its admission bound",0); return
	next_effect+=1
	super.receive({"kind":"visual-reserve","effectId":next_effect,"actorId":actor_id,"privateToken":token,"visualId":record.visualId,"transient":transient})
	records[next_effect]={"actor":actor_id,"lifetime":lifetime,"privateToken":token,"area":false,"record":record,"definition":{}}
	if token==0 and world.desired.has(actor_id):records[next_effect].presentation_lifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd").token(world.desired[actor_id].object)
	if token==0 and not body_parts_receipt.is_empty():records[next_effect].bodyPartsReceipt=body_parts_receipt
	if not transient: record_player_effect(next_effect, "reserved")
var next_effect:=0
func object(id: int) -> Variant: return world.desired[id].object if world.desired.has(id) else null
func request_persistent_area_table() -> void:
	if closed or persistent_area_table_requested or tables.has("vfx_persistent"):
		return
	persistent_area_table_requested = true
	var job: int = assets.request("vfx_persistent", 2017, "2da")
	if job >= 0:
		jobs[job] = {"kind":"table", "name":"vfx_persistent"}
	else:
		tables["vfx_persistent"] = {}

func ensure_models(resources: Dictionary) -> bool:
	for name: String in resources:
		if not requested.has(name): _request_effect_model(name, false)
	return resources.keys().all(func(name):return bundles.has(name))

func _request_effect_model(name: String, development: bool) -> bool:
	var options := {"stock_dynamic_shadow_topology":true,"stock_effect_shadow_source_revision":1} if StockShadowModel.prepares(world.pool) else {}
	var job: int = assets.request(name, 2002, "actor-model", options)
	if job < 0: return false
	requested[name] = job
	jobs[job] = {"kind":"model", "name":name, "development":development}
	return true

func refresh_development_models(resources: Dictionary) -> void:
	# Allow the normal asset service to prepare a complete immutable bundle
	# before admitting it to future instances and compatible resident surfaces.
	if closed or not is_instance_valid(assets): return
	for name: String in requested:
		if _development_model_changed(name, resources):
			_development_model_requests[name] = true
	_request_development_model_updates()

func _development_model_changed(name: String, resources: Dictionary) -> bool:
	if _changed_model_source(name, resources): return true
	var bundle: Dictionary = bundles.get(name, {})
	for source: Dictionary in bundle.get("animation_sources", []):
		if _changed_model_source(str(source.get("name", "")), resources): return true
	for field in ["textures", "emitter_textures"]:
		for raster: String in bundle.get(field, {}):
			for type in DEVELOPMENT_RASTER_TYPES:
				var alias: String = world.catalog.resolve_resource_alias(raster, type)
				if type in resources.get(raster, []) or type in resources.get(alias, []): return true
	return false

func _changed_model_source(name: String, resources: Dictionary) -> bool:
	var resref := name.to_lower()
	if 2002 in resources.get(resref, []): return true
	var alias: String = world.catalog.resolve_resource_alias(resref, 2002)
	return alias != resref and 2002 in resources.get(alias, [])

func _request_development_model_updates() -> void:
	for name: String in _development_model_requests.keys():
		if not _request_effect_model(name, true): return
		_development_model_requests.erase(name)
func route(event: Dictionary) -> bool:
	var receipt: Dictionary=event.get("bodyPartsReceipt",{})
	if not receipt.is_empty() and world.desired.has(int(event.id)):
		var disclosure:=GoreModel.sequence(receipt.get("disclosure"))
		var current:=GoreModel.sequence(world.desired[int(event.id)].object.get("clientKnownLifetime"))
		# NativeLifetime can survive D/A. A newer disclosure must wait for
		# its own snapshot rather than binding to the retained old proxy.
		if disclosure>=0 and disclosure>current: return false
		# An older loop belongs to a retired disclosure of this same proxy.
		# In particular a D identifies only the visual, so routing it against
		# the new owner could remove that owner's first matching loop.
		if event.kind=="loop" and disclosure>=0 and disclosure<current:
			delivery.stale+=1
			return true
	if event.kind=="loop":
		for change in event.changes:
			if change.action=="A": reserve(int(event.id),int(event.lifetime),{"visualId":change.visualId,"sourceId":change.get("target",0x7f000000),"bodyPart":0,"networkTransform":change.get("visualTransform"),"delivery":{"instant":0,"sourcePart":change.get("field8",0),"targetPart":0,"point":[0,0,0]}},false,0,receipt)
			elif change.action=="D": super.receive({"kind":"visual-remove","actorId":event.id,"visualId":change.visualId})
	elif event.kind=="instant":
		var packet: Dictionary=event.message; var visual:=int(packet.visualId)&65535; var target:=int(packet.targetId); var source:=int(packet.get("sourceId",0x7f000000))
		var type:=Routing.type_name(str(Definition.query(tables.visualeffects,visual,"Type_FD","string").value)); var special:=type in ["P","B"] or visual==999
		if special and int(event.get("sourceLifetime",0))>0 and not world.desired.has(source): return false
		if special and int(event.get("sourceLifetime",0))>0 and int(world.desired[source].object.get("nativeLifetime",0))!=int(event.sourceLifetime): delivery.stale+=1; return true
		var needs_dummy: bool=(not special and target==0x7f000000) or special and (not Routing.valid(object(source)) or not Routing.valid(object(target)))
		if needs_dummy and not ensure_models({"c_dummy":true}): return false
		Routing.deliver(packet,{"visualType":func(id):return Definition.query(tables.visualeffects,id,"Type_FD","string"),"object":object,"renderObject":func(actor):return actor,"createDummy":client_dummies.create,
			"add":func(actor,record):reserve(int(actor.id),int(event.lifetime),record,true,int(actor.get("privateToken",0)),receipt)})
	elif event.kind=="area":
		create_area_visual(event.message)
	return true
func create_area_visual(message: Dictionary) -> int:
	if closed or not tables.has("visualeffects"): return 0
	var loader := AreaDefinition.new()
	var definition := loader.prepare(message,tables.visualeffects,int(high_quality_visuals))
	if definition.is_empty():
		diagnose("visual.native-area-definition-unavailable",loader.failure,0)
		return 0
	return _reserve_area_visual(definition)

func create_footstep_visual(resource: String, position: Vector3) -> int:
	if closed: return 0
	var definition := AreaDefinition.direct_model(resource, position)
	return 0 if definition.is_empty() else _reserve_area_visual(definition)

func _reserve_area_visual(definition: Dictionary) -> int:
	if entries.size() >= 512:
		delivery.overflow += 1
		return 0
	var allocation: Dictionary = client_dummies.allocate(true)
	if allocation.is_empty(): return 0
	next_effect += 1
	super.receive({"kind":"visual-reserve","effectId":next_effect,"actorId":allocation.id,"privateToken":allocation.token,"areaVisual":true,"visualId":definition.state.visual180,"transient":true})
	records[next_effect]={"actor":allocation.id,"privateToken":allocation.token,"lifetime":0,"area":true,"definition":definition,"record":{}}
	return next_effect
func _process(delta: float) -> void:
	var began:=Timing.begin(); advance(delta); Timing.finish("callback_effects",began)
func observe_source(id: int) -> void:
	var source: Variant = world.desired.get(id)
	if source != null:
		known[id]=int(source.object.get("nativeLifetime",0)); removed_states.erase(id)
	elif known.has(id): removed_states[id]=true

# The record pass only prepares missing definitions, retires obsolete records
# and detaches lost hosts. Runtime clocks and binding checks still run below.
func _records_settled() -> bool:
	if not reuse_selection_inputs or records.is_empty() or records.size() != entries.size() \
			or get_script().resource_path != "res://systems/native_render/effect_world.gd":
		return false
	var admitted := 0
	for actor in actor_effects:
		var tokens: Dictionary = actor_effects[actor]
		if tokens.size() != 1 or not tokens.has(0) or removed_states.get(actor, false):
			return false
		var members: Array = tokens[0]
		var received: Variant = world.desired.get(actor)
		var cached: Variant = phase_admissions.get(actor)
		if received != null and is_instance_valid(world.instances.get(actor)):
			if cached == null or cached.selection_candidates == null or cached.selected.size() != members.size():
				return false
			var source: Dictionary = received.object
			if known.get(actor) != int(source.get("nativeLifetime", 0)) \
					or not is_same(cached.lifetime, source.get("nativeLifetime")) \
					or not is_same(cached.disclosure, source.get("clientKnownLifetime", source.get("disclosureLifetime"))):
				return false
		else:
			# A waiting reservation cannot start before its host arrives. A
			# previously active one must still visit detach_models in order.
			for entry in members:
				if entry.runtime != null or not _bound(entry) or known.get(actor) != int(records[entry.id].lifetime):
					return false
		admitted += members.size()
	return admitted == records.size()

func advance(delta: float) -> void:
	if closed: return
	persistent_area_visuals.advance()
	advance_gore_models()
	var phase:=Timing.begin()
	casts.advance()
	Timing.finish("effect_cast_ms",phase)
	phase=Timing.begin()
	blood.advance()
	Timing.finish("effect_blood_ms",phase)
	phase=Timing.begin()
	parries.advance()
	Timing.finish("effect_parry_ms",phase)
	phase=Timing.begin()
	special_attacks.advance(delta)
	Timing.finish("effect_special_attack_ms",phase)
	phase=Timing.begin()
	equipped_attacks.advance()
	Timing.finish("effect_equipped_attack_ms",phase)
	phase=Timing.begin()
	creature_voices.advance()
	Timing.finish("effect_creature_voice_ms",phase)
	phase=Timing.begin()
	controlled_id=world.controlled_id; pivots=world.instances; owner_scene.camera=get_viewport().get_camera_3d()
	# Unresolved events can wait for a different character for many frames.
	# They still need source observation, but do not invalidate a prepared
	# character until routing actually changes membership or a lifetime.
	var indexed_sources: bool = indexed_membership and phase_admission_cache_enabled and (
			queue.is_empty() or get_script().resource_path == "res://systems/native_render/effect_world.gd")
	if indexed_sources:
		# Token zero is public. A waiting target may have no active effects yet.
		for id in actor_effects:
			if actor_effects[id].has(0): observe_source(id)
		for event in queue:
			if event.kind == "area" or int(event.id) == 0x7f000000: continue
			var target := int(event.id)
			if not actor_effects.has(target) or not actor_effects[target].has(0):
				observe_source(target)
	else:
		var sources: Dictionary={}
		for event in queue:
			if event.kind!="area" and int(event.id)!=0x7f000000: sources[int(event.id)]=true
		for record in records.values():
			if int(record.privateToken)==0: sources[int(record.actor)]=true
		for id in sources: observe_source(int(id))
	Timing.finish("effect_sources_ms",phase)
	phase=Timing.begin()
	var visual_tables_ready:=tables_ready()
	if visual_tables_ready and not queue.is_empty():
		var waiting: Array=[]
		for event in queue:
			var id:=int(event.id); var lifetime:=int(event.lifetime)
			if event.kind=="area" or event.kind=="instant" and (id==0x7f000000 or lifetime==0):
				if not route(event): waiting.append(event)
				continue
			if not known.has(id) or int(known[id])<lifetime: waiting.append(event); continue
			if removed_states.get(id,false) or int(known[id])!=lifetime: delivery.stale+=1; continue
			if not route(event): waiting.append(event)
		queue=waiting
	Timing.finish("effect_queue_ms",phase)
	phase=Timing.begin()
	var started:=0
	const NO_RECORDS := []
	var settled: bool = indexed_sources and _records_settled()
	if settled and Timing.enabled: Timing.count("count_effect_prepared_records_reused", records.size())
	for effect_id in NO_RECORDS if settled else records.keys():
		if not entries.has(effect_id):
			_forget_stock_shadow_model(effect_id)
			records.erase(effect_id)
			continue
		var row: Dictionary=records[effect_id]; var entry: Dictionary=entries[effect_id]
		if int(row.privateToken)==0 and row.has("presentation_lifetime") and world.desired.has(int(row.actor)) and not PresentationLifetime.matches(world.desired[int(row.actor)].object,row.presentation_lifetime):_forget(effect_id,"retired");continue
		if int(row.privateToken)==0 and (removed_states.get(row.actor,false) or known.has(row.actor) and int(known[row.actor])!=int(row.lifetime)): _forget(effect_id,"retired"); continue
		if int(row.privateToken)!=0 and not client_dummies.has(int(row.actor),int(row.privateToken)): _forget(effect_id,"retired"); continue
		if entry.runtime!=null and not row.area and host(int(row.actor),int(row.privateToken))==null: entry.runtime.detach_models()
		if not entry.definition.is_empty() or (not row.area and host(row.actor,int(row.privateToken))==null): continue
		if not visual_tables_ready and (not row.area or int(row.definition.state.visual180) != -1): continue
		if row.definition.is_empty():
			var hosts: Dictionary={}
			for actor_id in [int(row.actor),int(row.record.sourceId)]:
				var data:=descriptor(actor_id,int(row.privateToken) if actor_id==int(row.actor) else 0)
				if not data.is_empty(): hosts[actor_id]=data
			if not hosts.has(int(row.actor)): continue
			var actor: Dictionary=client_dummies.entries[row.actor].object if int(row.privateToken)!=0 else world.desired[row.actor].object
			var violence: int=blood.gore() if is_instance_valid(blood) else 2
			row.definition=_visual_loader.prepare(actor,row.record,tables,hosts,{"quality64":int(high_quality_visuals),"violence40":violence,"alloy":world.get_meta(&"alloy_world_output",false) and int(row.privateToken)==0})
			if row.definition.is_empty(): diagnose("visual.native-definition-unavailable",_visual_loader.failure,effect_id); _forget(effect_id,"failed"); continue
		if not ensure_models(row.definition.resources): continue
		if started>=2: continue
		if row.area:
			var model: Variant=row.definition.state.model
			if model!=null and not str(bundles[model.resource].get("error","")).is_empty(): diagnose("visual.area-model-unavailable",str(bundles[model.resource].error),effect_id); _forget(effect_id,"failed"); continue
		else:
			for index in 3:
				var model: Variant=row.definition.state.models88[index]
				if model!=null and not str(bundles[model.resource].get("error","")).is_empty(): row.definition.state.models88[index]=null; row.definition.state.retiredDc[index]=1
		entry.definition=row.definition; delivery.prepared+=1; started+=1
	Timing.finish("effect_records_ms",phase)
	phase=Timing.begin()
	if not _waiting_effect_resumes.is_empty(): _resume_bound_owners()
	super._process(delta)
	Timing.finish("effect_visual_update_ms",phase)
func _forget(id: int,reason: String) -> void:
	record_player_effect(id, reason)
	# Explicit cancellation can bypass the normal program stop. Do not
	# strand a live actor under the block of a discarded record.
	if not closed and not blocked_effect_owners.is_empty() and entries.has(id):
		var actor: int = entries[id].actor
		var block: Variant = blocked_effect_owners.get(actor)
		if block != null and block.effect == id and _effect_owner_blocked(actor):
			var current: Node3D = world.instances.get(actor)
			if is_instance_valid(current):
				var prior: Dictionary = entries[id]
				_set_effect_blocked(actor, current, false, id)
				if not is_same(entries.get(id), prior): return
			else:
				_waiting_effect_resumes[actor] = block.lifetime
				blocked_effect_owners.erase(actor)
	if entries.has(id) and reason=="failed": stats.failed+=1
	if records.has(id) and records[id].area and is_instance_valid(client_dummies): client_dummies.remove(int(records[id].actor))
	_forget_stock_shadow_model(id)
	records.erase(id); super._forget(id,reason)

func _forget_stock_shadow_model(id: int) -> void:
	_stock_shadow_area_models.erase(id)
	_stock_shadow_no_caster_models.erase(id)

func stock_shadow_no_caster_count() -> int:
	return _stock_shadow_no_caster_models.size()+_stock_shadow_projectile_models.size()

func stock_shadow_records_ready() -> bool:
	# Every ready ID belongs to one live physical model, and removing the
	# record or its model also removes that ID. Equal counts prove membership
	# without scanning effect records again during lighting.
	return not closed and queue.is_empty() and records.size()==_stock_shadow_area_models.size()+_stock_shadow_no_caster_models.size()

static func _stock_shadow_terminal_particles(model: Dictionary) -> bool:
	if model.get("classification_flags")!=1 or not model.has("model_bytes") or not model.has("raw_bytes"):return false
	var nodes: Array=model.get("nodes",[])
	var has_emitter:=false
	for index in nodes.size():
		var node: Dictionary=nodes[index]
		if not node.mesh.is_empty() or not node.light.is_empty() or node.has("reference"):return false
		if index==0:
			if node.flags!=1 or node.parent!=-1:return false
		elif node.parent<0 or node.parent>=index or nodes[node.parent].flags!=1:return false
		if node.flags==5:
			# PartEmitter has the nonprojecting Part slot. An authored chunk
			# could create a separate live Gob with its own shadow geometry.
			if node.get("emitter",{}).get("chunkname")!="":return false
			has_emitter=true
		elif node.flags!=1 or node.has("emitter"):return false
	return has_emitter

static func _stock_shadow_terminal_recipient(record: Dictionary,definition: Dictionary,resource: String) -> bool:
	var delivery: Dictionary=record.get("record",{})
	var state: Dictionary=definition.get("state",{})
	var instant: Variant=delivery.get("delivery",{}).get("instant")
	# An ordinary recipient plays impact, duration and cessation on the same
	# authored slot. Procedural effects and private dummies can add geometry.
	if record.get("privateToken",-1)!=0 or delivery.get("sourceId",0)!=Routing.INVALID \
		or not instant is int or instant not in [0,1] or state.get("durationFc",-1)!=1-int(instant) \
		or not definition.get("programs",{}).is_empty():
		return false
	var resources: Dictionary=definition.get("resources",{})
	var slots: Array=state.get("models88",[])
	return resources.size()==1 and resources.has(resource) and slots.size()==3 and slots.count(null)==2 and slots.any(func(slot): return slot!=null and slot.resource==resource)

func _capture_stock_shadow_model(effect_id: int,resource: String,instance: Node3D) -> void:
	if not StockShadowModel.prepares(world.pool):
		return
	var record: Dictionary=records.get(effect_id,{})
	var definition: Dictionary=record.get("definition",{})
	var area: bool=record.get("area",false)
	if area:
		var authored: Variant=definition.get("state",{}).get("model")
		if authored==null or authored.resource!=resource:
			return
	elif not _stock_shadow_terminal_recipient(record,definition,resource):
		return
	if _stock_shadow_area_models.has(effect_id) or _stock_shadow_no_caster_models.has(effect_id):
		# This record admits one model. A competing physical publication
		# cannot retain the first model's scoped readiness.
		_forget_stock_shadow_model(effect_id)
		return
	var source: Dictionary=instance.get_meta(StockShadowModel.SOURCE,{})
	var model: Dictionary=instance.bundle_data.value
	if source.is_empty() and _stock_shadow_terminal_particles(model):
		_stock_shadow_no_caster_models[effect_id]=instance.get_instance_id()
		return
	if not area or not source.get("fixed_effect",false) or source.get("flags")!=1 or source.get("shapes",[]).is_empty() \
		or source.get("world")!=world.get_instance_id() or source.get("generation")!=world.generation:
		return
	var nodes: Array=model.nodes
	if nodes.any(func(node):return node.has("emitter") or node.has("reference") or not node.get("light",{}).is_empty()):
		return
	_stock_shadow_area_models[effect_id]=instance.get_instance_id()
func capture_stock_shadow_projectile(id: int, token: int, model: Node3D) -> void:
	if closed or not StockShadowModel.prepares(world.pool) or not is_instance_valid(model) \
		or client_dummies.host(id,token)!=model or model.has_meta(StockShadowModel.SOURCE):
		return
	var model_id:=int(model.get_meta("visual_model_id",-1))
	var publication: Dictionary=models.get(model_id,{})
	if publication.get("model")!=model or publication.get("effect")!=id:
		return
	# A terminal emitter Part contributes no projector or light. Count its
	# live model independently of recipient and area record membership.
	if _stock_shadow_terminal_particles(model.bundle_data.value):
		_stock_shadow_projectile_models[model_id]=true
func register_carried_light(model: NativeModel) -> void:
	model.set_meta(&"native_carried_light", true)
	if _focused_carried_lights:
		model.set_focused_fixture_lights(true)

func set_focused_carried_lights(enabled: bool) -> void:
	if closed or _focused_carried_lights == enabled:
		return
	_focused_carried_lights = enabled
	for record: Dictionary in models.values():
		var model: NativeModel = record.model
		if is_instance_valid(model) and model.get_meta(&"native_carried_light", false):
			model.set_focused_fixture_lights(enabled)

func create_model(effect_id: int,resource: String,publishes_nameplate_height: bool=true):
	if not bundles.has(resource): return null
	var began:=Timing.begin(); Timing.count("count_effect_models_created",1)
	var instance:=NativeModel.new()
	instance.publishes_nameplate_height=publishes_nameplate_height
	add_child(instance)
	Timing.finish("effect_model_node_attach_ms",began)
	var load_began:=Timing.begin()
	var loaded:=instance.load_model(bundles[resource],world.pool)
	Timing.finish("effect_model_load_ms",load_began)
	if not loaded:
		diagnose("visual.native-model-failed",instance.failure,effect_id); instance.retire(); Timing.finish("effect_model_create",began); return null
	next_model+=1; instance.set_meta("visual_model_id",next_model); models[next_model]={"model":instance,"effect":effect_id,"resource":resource}
	_capture_stock_shadow_model(effect_id,resource,instance)
	Timing.finish("effect_model_create",began)
	return instance
func _reload_resident_effect_surfaces(resource: String, bundle: Dictionary) -> void:
	for record: Dictionary in models.values():
		if record.get("resource") != resource or not is_instance_valid(record.model): continue
		var reason: String = record.model.reload_development_surfaces(bundle, world.pool)
		if not reason.is_empty(): diagnose("visual.development-model-active-kept", resource + ": " + reason, record.effect)

func release_model(model) -> void:
	var id:=int(model.get_meta("visual_model_id",-1))
	var effect: int=models.get(id,{}).get("effect",-1)
	var physical: int=model.get_instance_id()
	if effect>=0 and (_stock_shadow_area_models.get(effect)==physical or _stock_shadow_no_caster_models.get(effect)==physical):
		_forget_stock_shadow_model(effect)
	_stock_shadow_projectile_models.erase(id)
	models.erase(id); model.retire()
func sample() -> Dictionary:
	return {"stats":stats.duplicate(true),"delivery":delivery.duplicate(),"entries":entries.size(),"models":models.size(),"pending":queue.size(),"jobs":jobs.size(),"resources":bundles.keys(),"persistent_area_visuals":persistent_area_visuals.snapshot(),"history":history.duplicate(true),"player_effect_history":player_effect_history.duplicate(true),"diagnostics":diagnostics.keys(),"dummies":client_dummies.sample() if is_instance_valid(client_dummies) else {},"projectiles":projectiles.snapshot() if is_instance_valid(projectiles) else {},"casts":casts.snapshot() if casts!=null else {},"blood":blood.snapshot() if blood!=null else {},"parries":parries.snapshot() if parries!=null else {},"special_attacks":special_attacks.snapshot() if special_attacks!=null else {},"equipped_attacks":equipped_attacks.snapshot() if equipped_attacks!=null else {},"attack_sounds":attack_sounds.snapshot() if attack_sounds!=null else {},"creature_voices":creature_voices.snapshot() if creature_voices!=null else {},"script_sounds":script_sounds.snapshot() if script_sounds!=null else {},"audio":world_audio.snapshot() if is_instance_valid(world_audio) else {}}
func detach_prepared_data() -> Dictionary:
	# Worker outputs/rule tables contain only decoded data. Definitions, live
	# effect records, physical models and audio/scene owners stay on this thread.
	# Child controllers may clear their aliases of these top-level maps during
	# close. A shallow retained container protects the immutable child graphs.
	var payload:={"bundles":bundles.duplicate(),"tables":tables.duplicate()}
	if not chunk_model.is_empty():
		payload.chunk_model = chunk_model
		chunk_model = {}
	if is_instance_valid(projectiles): payload.projectiles=projectiles.detach_prepared_data()
	if creature_voices!=null: payload.creature_voices=creature_voices.detach_prepared_data()
	_clear_visual_tables()
	bundles={}; tables={}; return payload
func _clear_visual_tables() -> void:
	_visual_loader = Definition.new()
	_appearance_table = {}
	_targetable.clear()
func close_controller(owner,phase: String) -> void:
	if not is_instance_valid(owner): return
	var began:=Timing.begin(); owner.close(); Timing.finish("retirement_effect_"+phase,began)
func close() -> void:
	_arriving_loops.clear()
	alloy_view_lights.clear()
	_waiting_effect_resumes.clear()
	blocked_effect_owners.clear()
	if closed: return
	persistent_area_visuals.close()
	close_controller(perception_visuals,"perception")
	close_controller(projectiles,"projectiles"); close_controller(casts,"casts")
	close_controller(blood,"blood"); close_controller(parries,"parries")
	close_controller(special_attacks,"special_attacks"); close_controller(equipped_attacks,"equipped_attacks")
	close_controller(attack_sounds,"attack_sounds")
	close_controller(creature_voices,"voices"); close_controller(script_sounds,"script_sounds")
	if is_instance_valid(_footstep_rigs) and _footstep_rigs.animation_event.is_connected(_authored_footstep):
		_footstep_rigs.animation_event.disconnect(_authored_footstep)
	if is_instance_valid(_footstep_rigs) and _footstep_rigs.has_signal(&"footfall") and _footstep_rigs.footfall.is_connected(_footfall):
		_footstep_rigs.footfall.disconnect(_footfall)
	_footstep_rigs = null
	if is_instance_valid(world) and world.has_signal("instance_removed") and world.instance_removed.is_connected(retire_actor_gore_profile):
		world.instance_removed.disconnect(retire_actor_gore_profile)
	if is_instance_valid(world) and world.has_signal("instance_ready") and world.instance_ready.is_connected(rebind_actor_program_texture):
		world.instance_ready.disconnect(rebind_actor_program_texture)
	var began:=Timing.begin(); super.close(); Timing.finish("retirement_effect_models",began)
	close_controller(client_dummies,"dummies"); close_controller(world_audio,"audio"); close_controller(assets,"assets")
	began=Timing.begin()
	for profile in actor_gore_profiles.values():
		if profile.has("materials"): ActorProgramMaterial.restore(profile.materials)
	_stock_shadow_area_models.clear()
	_stock_shadow_no_caster_models.clear()
	_stock_shadow_projectile_models.clear()
	_clear_visual_tables()
	chunk_model = {}
	chunk_job = -1
	records.clear(); queue.clear(); bundles.clear(); tables.clear(); jobs.clear(); requested.clear(); _development_model_requests.clear(); pivots={}; known.clear(); actor_gore_profiles.clear(); actor_chunk_requests.clear();actor_gore_waiters.clear()
	actor_program_materials.clear(); actor_program_waiters.clear()
	Timing.finish("retirement_effect_data_clear",began)
