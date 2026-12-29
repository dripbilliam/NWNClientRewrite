extends "res://tools/alloy/pose_pixels_check.gd"

const Effects := preload("res://systems/native_render/effect_world.gd")
var _fx: Effects
var _serial := 0

const PETRIFY := 351
const ICE := 465

const CHEST := 742
const DOOR := 741
const SCENERY := 743

func _ready_actor(id: int, source: Dictionary, instance: Node3D) -> void:
	if id != SCENERY:
		super._ready_actor(id, source, instance)
		return
	# A ClientArea placement can carry a server effect without being a selection target.
	var eligible := Interaction.eligible(source, _world.area_id)
	_registry.register_native(id, {"id":id, "type":source.objectType, "eligible":eligible}, instance)
	_check(source.has("staticState") and not eligible and not _registry._owner_pickable(id)
			and not _registry.native_owners.has(id) and not _registry.native_bounds.has(id)
			and instance.find_children("*", "CollisionObject3D", true, false).is_empty(), "Static chest became selectable")

func _prepare_pose_world(generation: int, area_id: int = AREA_ID) -> void:
	super._prepare_pose_world(generation, area_id)
	_world.pool.cooperative_templates = not OS.get_cmdline_user_args().has("--model-template=packed")

func _props() -> bool:
	var rows := [
		{"id":DOOR, "objectType":10, "areaId":AREA_ID, "nativeLifetime":1, "clientKnownLifetime":1,
			"replicated":{"position":[4,5,0], "orientation":[0,1,0], "doorType":0, "genericType":0,
				"doorOpenState":0, "animation":22}},
		{"id":CHEST, "objectType":9, "areaId":AREA_ID, "nativeLifetime":2, "clientKnownLifetime":2,
			"replicated":{"position":[7,5,0], "orientation":[0,1,0], "appearance":7, "field264":true, "animation":76}}]
	if not await _admit_props(rows): return false
	for id in [DOOR, CHEST]:
		var instance = _world.instances[id]
		instance.set_process(false)
		instance.rigs.set_process(false)
		instance.rigs._update(0.0)
	return true

func _admit_props(rows: Array) -> bool:
	_world.receive_delta(rows, [], WIZARD_ID)
	var stream := World.Objects.new()
	var keys := {}
	for row: Dictionary in rows:
		if not _check(_world.desired.has(row.id), "Missing gameplay disclosure " + str(row.id)): return false
		keys[row.id] = _world.desired[row.id].key
	stream.publication_keys = keys
	stream.admission_parent = _world
	stream.entry_publication_allowed = _world.can_publish_entry_object.bind(-1)
	_world.add_child(stream)
	stream.configure(_catalog, _world.pool, rows, AREA_ID, "")
	_world.batches.append({"owner":stream, "actors":false, "keys":keys})
	var deadline := Time.get_ticks_msec() + 15000
	while not stream.done and Time.get_ticks_msec() < deadline:
		await process_frame
	if not _check(stream.done and stream.stats.errors.is_empty(), "Props " + str(stream.stats.errors)): return false
	for attempt in 20:
		_world._profile_process(0.0)
		if _world.batches.is_empty(): break
		await process_frame
	return _check(_world.instances.has_all(keys.keys()) and _world.stats.errors.is_empty(),
			"Door/chest admission " + str(_world.stats.errors))

func _event(id: int, visual: int, action: String, stale := false) -> bool:
	var source: Dictionary = _world.desired[id].object
	_serial += 1
	var before := int(_fx.delivery.stale)
	_fx.receive_raw({"serial":_serial, "events":[{"kind":"loop", "id":id,
		"lifetime":source.nativeLifetime, "bodyPartsReceipt":{
			"revision":source.get("nativeBodyPartsRevision", 0),
			"disclosure":int(source.clientKnownLifetime) - int(stale)},
		"changes":[{"action":action, "visualId":visual}]}]})
	_fx.advance(0.016)
	if not _check(int(_fx.delivery.stale) == before + int(stale), "Disclosure was not honored"): return false
	if not stale and action == "A":
		var program := 1050 if visual == PETRIFY else 1060
		var entry: Dictionary = _fx.entries.get(_fx.next_effect, {})
		if not _check(entry.get("visual") == visual and is_instance_valid(entry.get("runtime"))
				and entry.binding == _world.instances[id] and entry.runtime.current_program() == program
				and entry.runtime.definition.alloy_actor_texture and entry.runtime.models.is_empty()
				and entry.runtime.definition.programs[str(program)].type.value == 1,
				"Missing installed effect " + str(visual)): return false
	return _clean()

func _clean() -> bool:
	for profile: Dictionary in _fx.actor_gore_profiles.values():
		if not _check(not profile.has("materials"), "Duplicate material owner"): return false
	return _check(_fx.queue.is_empty() and "actor_program_materials" not in _fx
			and "actor_program_waiters" not in _fx and not _fx.has_method("rebind_actor_program_texture")
			and not _fx.has_method("request_actor_program_texture") and not _fx.has_method("publish_actor_program_texture")
			and not _fx.assets.has_method("programmed_material")
			and _presenter._fault.is_empty(), "Legacy actor texture work or native error " + _presenter._fault)

func _expect(id: int, expected := "") -> bool:
	var actor = _world.instances[id]
	for anchor in actor.meshes:
		if not _check(anchor.layers == 0 and anchor.material_override == null, "Godot material is still connected"): return false
	if not _check(actor.actor_alpha != null and "endpoints" not in actor.actor_alpha and not actor.actor_alpha.has_method("enroll")
			and _fx.active_actor_texture(id).to_lower() == expected,
			"Actor " + str(id) + " program " + _fx.active_actor_texture(id) + ", wanted " + expected): return false
	return _clean() and _ok(ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, id, expected))

func _populate() -> bool:
	_world.catalog = _catalog
	var other := _creature(WIZARD_ID)
	other.id = TRANSFER_ID
	other.nativeLifetime = TRANSFER_ID
	other.clientKnownLifetime = TRANSFER_ID
	other.replicated.position = [15,5,0]
	other.appearance.equipment.append({"slot":1, "item":{"baseItem":17, "modelType":1,
			"parts":[6], "colors":[10,20,30,40,50,60]}})
	if not await _adopt(other): return false
	var pieces: Array = _world.alloy_creature_models[TRANSFER_ID]
	var primary: Array = _world.instances[TRANSFER_ID].renderer_alpha_primary_models
	if not _check(primary.any(func(i): return pieces[i].get("itemPalette") == "helm_006"),
			"Missing equipped helmet palette on the second wizard"): return false
	_world.receive_delta([], [], WIZARD_ID)
	return await _props()

# ClientArea keeps this placement when its gameplay disclosure ends.
# Reuse the installed chest model with a separate static owner.
func _retained_scenery() -> bool:
	var model: String = _world.instances[CHEST].get_meta(World.Objects.MODEL_RESREF_META)
	if not _ok(ClassDB.class_call_static(BACKEND, &"place_static", GENERATION, SCENERY, model,
			8.0, 5.0, 0.0, 0.0, 0.0, 0.0, 1.0)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, SCENERY, "")): return false
	for disclosure in [3, 4, 5]:
		var row := {"id":SCENERY, "objectType":9, "areaId":AREA_ID, "nativeLifetime":3, "clientKnownLifetime":disclosure,
				"staticState":{"id":SCENERY, "appearance":7, "position":[8,5,0], "orientation":[0,1,0]}}
		if not await _admit_props([row]): return false
		if not _check(_presenter._sync_props(_world) and _presenter.owns_prop(SCENERY, _world.instances[SCENERY])
				and _fx.active_actor_texture(SCENERY).is_empty(), "Static chest inherited a program " + _presenter._fault): return false
		if not _ok(ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, SCENERY, "")): return false
		if disclosure == 3:
			if not _event(SCENERY, PETRIFY, "A") or not _ok(ClassDB.class_call_static(BACKEND,
					&"check_program_texture", GENERATION, SCENERY, "vdu_tex_stone")): return false
		elif disclosure == 4:
			# Withdraw the second program before its first presentation.
			if not _event(SCENERY, ICE, "A"): return false
		_world.receive_delta([], [SCENERY], WIZARD_ID)
		if not _check(_presenter._sync_props(_world) and not _world.instances.has(SCENERY),
				"Withdraw static chest " + _presenter._fault): return false
		_fx.advance(0.016)
		if not _ok(ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, SCENERY, "")): return false
	return _expect(CHEST)

func _sequence() -> void:
	if not await _populate(): return
	_fx = Effects.new()
	_world.effects = _fx
	_world.add_child(_fx)
	_fx.configure(_world)
	_fx.set_process(false)
	for attempt in 6000:
		if _fx.tables_ready(): break
		await process_frame
	if not _check(_fx.tables_ready(), "Installed visualeffects, progfx and appearance tables"): return
	if not _open_pose() or not _check(_presenter._sync_props(_world) and _presenter._sync_actors(_world, 0.0), _presenter._fault): return
	if not _expect(WIZARD_ID) or not _expect(TRANSFER_ID): return
	if not _expect(CHEST) or not await _retained_scenery(): return
	if not _event(WIZARD_ID, PETRIFY, "A") or not _expect(WIZARD_ID, "vdu_tex_stone"): return
	if not _expect(TRANSFER_ID) or not _event(WIZARD_ID, PETRIFY, "D", true) or not _expect(WIZARD_ID, "vdu_tex_stone"): return
	if not _event(WIZARD_ID, ICE, "A") or not _expect(WIZARD_ID, "vdu_tex_ice"): return
	if not _event(WIZARD_ID, ICE, "D") or not _expect(WIZARD_ID, "vdu_tex_stone"): return
	if not _event(WIZARD_ID, PETRIFY, "D") or not _expect(WIZARD_ID): return
	# Withdraw before presentation as well as after the visible ice pass.
	if not _event(TRANSFER_ID, PETRIFY, "A") or not _event(TRANSFER_ID, PETRIFY, "D") or not _expect(TRANSFER_ID): return
	var other_owners := [DOOR, CHEST, TRANSFER_ID]
	if "--skins" in OS.get_cmdline_user_args(): other_owners.append_array([SATYR, FIXED_ROBE])
	if not _check(_world.instances.has_all(other_owners), "Missing programmed texture test owner"): return
	for id in other_owners:
		if not _expect(id) or not _event(id, ICE, "A") or not _expect(id, "vdu_tex_ice"): return
		if not _event(id, ICE, "D") or not _expect(id): return
	for request in [[GENERATION-1,WIZARD_ID,0,"vdu_tex_ice"],[GENERATION,999,0,"vdu_tex_ice"],
			[GENERATION,WIZARD_ID,99,"vdu_tex_ice"],[GENERATION,WIZARD_ID,0,""],[GENERATION,WIZARD_ID,0,"../invalid"]]:
		var reply: String = ClassDB.class_call_static(BACKEND, &"replace_actor_texture", request[0],request[1],request[2],request[3])
		if not _check(not reply.is_empty(), "Invalid replacement accepted " + str(request)): return
	if not _expect(WIZARD_ID): return
	# An unavailable catalog name can acquire a slot before the worker
	# rejects it. Let CX finish the job, then require the owner's error.
	if not _ok(ClassDB.class_call_static(BACKEND, &"replace_actor_texture", GENERATION, WIZARD_ID, 0, "no_such_vdu_48")): return
	var refusal: String = ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, WIZARD_ID, "")
	if not _check(refusal.contains("no_such_vdu_48") and refusal.contains("Failed"), "Missing texture accepted " + refusal): return
	# Stopping an actual program must release the failed ID as well.
	if not _event(WIZARD_ID, ICE, "A") or not _event(WIZARD_ID, ICE, "D") or not _expect(WIZARD_ID): return
	if not _event(WIZARD_ID, ICE, "A") or not _expect(WIZARD_ID, "vdu_tex_ice"): return
	if not _check(_presenter._remove_actor(WIZARD_ID), _presenter._fault): return
	if not _check(_presenter._sync_actors(_world, 0.0), _presenter._fault) or not _expect(WIZARD_ID, "vdu_tex_ice"): return
	_expect(TRANSFER_ID)

func _pose_removed() -> void:
	if _presenter == null: return
	_fx.advance(0.016)
	_check(_fx.actor_gore_profiles.is_empty() and _presenter.actor_count() == 0, "Actor texture input retained")
	_presenter.retire(_world)
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.generation == -1 and stats.actors == 0 and stats.pieces == 0 and stats.poseOwners == 0
			and stats.actorEventOwners == 0 and stats.actorParts == 0 and stats.textureReferences == 0
			and stats.modelRetirement.remaining == 0 and stats.modelRetirement.held.is_empty()
			and not _world.alloy_program_texture.is_connected(_presenter._program_texture),
			"CX actor program retained a texture, callback or model")
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print("CX actor texture ownership verified")
