extends "res://tools/alloy/pose_pixels_check.gd"

const Effects := preload("res://systems/native_render/effect_world.gd")
var _fx: Effects
var _serial := 0

const PETRIFY := 351
const ICE := 465

const CHEST := 742
const DOOR := 741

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
	_world.receive_delta(rows, [], WIZARD_ID)
	var stream := World.Objects.new()
	var keys := {DOOR:_world.desired[DOOR].key, CHEST:_world.desired[CHEST].key}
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
	if not _check(_world.instances.has_all([DOOR, CHEST]) and _world.stats.errors.is_empty(),
			"Door/chest admission " + str(_world.stats.errors)): return false
	for id in [DOOR, CHEST]:
		var instance = _world.instances[id]
		instance.set_process(false)
		instance.rigs.set_process(false)
		instance.rigs._update(0.0)
	return true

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
	if _godot_control: return true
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
	return _check(_fx.queue.is_empty() and _fx.actor_program_materials.is_empty()
			and _fx.actor_program_waiters.is_empty() and not _fx.jobs.values().any(
				func(job): return job.kind == "actor-program-material")
			and not _world.instance_ready.is_connected(_fx.rebind_actor_program_texture)
			and _presenter._fault.is_empty(), "Legacy actor texture work or native error " + _presenter._fault)

func _expect(id: int, expected := "") -> bool:
	var actor = _world.instances[id]
	for anchor in actor.meshes:
		if not _check(anchor.layers == 0 and anchor.material_override == null, "Godot material is still connected"): return false
	if not _check(actor.actor_alpha.endpoints.is_empty() and _fx.active_actor_texture(id).to_lower() == expected,
			"Actor " + str(id) + " program " + _fx.active_actor_texture(id) + ", wanted " + expected): return false
	return _clean() and _ok(ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, id, expected))

func _godot_program() -> void:
	if not _check(_world.instance_ready.is_connected(_fx.rebind_actor_program_texture)
			and not _world.has_meta(&"alloy_world_output"), "Independent Godot owner"): return
	if not _event(WIZARD_ID, ICE, "A"): return
	for attempt in 1800:
		if _fx.actor_program_waiters.is_empty(): break
		await process_frame
	var profile: Dictionary = _fx.actor_gore_profiles.get(WIZARD_ID, {})
	if not _check(_fx.actor_program_materials.has("vdu_tex_ice") and not profile.get("materials", {}).is_empty()
			and _fx.actor_program_waiters.is_empty(), "Independent Ice Skin admission"): return
	var saved: Dictionary = profile.materials.duplicate()
	if not _event(WIZARD_ID, ICE, "D") or not _check(profile.materials.is_empty(), "Godot restore"): return
	for row: Dictionary in saved.values():
		var mesh: MeshInstance3D = row.mesh.get_ref()
		if not _check(mesh.material_override.albedo_texture == row.texture, "Original Godot texture"): return
	if not _failed: print("Godot Ice Skin ownership verified")

func _populate() -> bool:
	_world.catalog = _catalog
	var other := _creature(WIZARD_ID)
	other.id = TRANSFER_ID
	other.nativeLifetime = TRANSFER_ID
	other.clientKnownLifetime = TRANSFER_ID
	other.replicated.position = [15,5,0]
	if not await _adopt(other): return false
	_world.receive_delta([], [], WIZARD_ID)
	return await _props()

func _sequence() -> void:
	if not _godot_control and not await _populate(): return
	_fx = Effects.new()
	_world.effects = _fx
	_world.add_child(_fx)
	_fx.configure(_world)
	_fx.set_process(false)
	for attempt in 6000:
		if _fx.tables_ready(): break
		await process_frame
	if not _check(_fx.tables_ready(), "Installed visualeffects, progfx and appearance tables"): return
	if _godot_control:
		await _godot_program()
		return
	if not _open_pose() or not _check(_presenter._sync_props(_world) and _presenter._sync_actors(_world, 0.0), _presenter._fault): return
	if not _expect(WIZARD_ID) or not _expect(TRANSFER_ID): return
	if not _event(WIZARD_ID, PETRIFY, "A") or not _expect(WIZARD_ID, "vdu_tex_stone"): return
	if not _expect(TRANSFER_ID) or not _event(WIZARD_ID, PETRIFY, "D", true) or not _expect(WIZARD_ID, "vdu_tex_stone"): return
	if not _event(WIZARD_ID, ICE, "A") or not _expect(WIZARD_ID, "vdu_tex_ice"): return
	if not _event(WIZARD_ID, ICE, "D") or not _expect(WIZARD_ID, "vdu_tex_stone"): return
	if not _event(WIZARD_ID, PETRIFY, "D") or not _expect(WIZARD_ID): return
	for id in [SATYR, FIXED_ROBE, DOOR, CHEST]:
		if not _world.instances.has(id): continue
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
