extends SceneTree

# Real installed models through the same admitted object stream as a network
# world. The optional offscreen subclass observes the exact same lifetime.
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Objects := preload("res://systems/native_render/object_stream.gd")
const Door := preload("res://systems/native_render/door_instance.gd")
const Chest := preload("res://systems/native_render/placeable_instance.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Registry := preload("res://systems/native_render/door_entity_registry.gd")
const Interaction := preload("res://systems/native_interaction_policy.gd")
const Collision := preload("res://systems/native_render/drive_collision_indexed.gd")
const AREA_ID := 37
const GENERATION := 74
const DOOR_ID := 741
const CHEST_ID := 742
var _failed := false
var _catalog := Catalog.new()
var _world := World.new()
var _registry := Registry.new()
var _collision := Collision.new()
var _door_model: Door
var _chest_model: Chest

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Installed prop gameplay — " + label)
		_failed = true
	return ok

func _checkpoint(_stage: String, _delta: float) -> void:
	pass

func _before_close() -> void:
	pass

func _door(opened: bool) -> Dictionary:
	return {"id":DOOR_ID, "objectType":10, "areaId":AREA_ID, "nativeLifetime":1, "clientKnownLifetime":1,
		"replicated":{"position":[4,5,0], "orientation":[0,1,0], "doorType":0, "genericType":0,
			"doorOpenState":int(opened), "animation":50 if opened else 22}}

func _chest(code: int) -> Dictionary:
	return {"id":CHEST_ID, "objectType":9, "areaId":AREA_ID, "nativeLifetime":2, "clientKnownLifetime":2,
		"replicated":{"position":[7,5,0], "orientation":[0,1,0], "appearance":7, "field264":true, "animation":code}}

func _ready_prop(id: int, source: Dictionary, instance: Node3D) -> void:
	var eligible := Interaction.eligible(source, AREA_ID)
	_registry.register_native(id, {"id":id, "type":source.objectType, "eligible":eligible}, instance)
	_check(eligible and _registry._owner_pickable(id) and _registry.native_bodies[id].is_empty() and _registry.bounds.has(id),
		"unexpected body or missing selection bounds for " + str(id))

func _load() -> bool:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not _check(not install.is_empty() and _catalog.mount_key(install.path_join("data/nwn_base.key"), install, 1),
			"NWNANALOG_CATALOG_TEST_INSTALL must contain data/nwn_base.key"): return false
	_world.drive_collision = _collision
	_world.add_child(_collision)
	_collision.configure(_world, _catalog, "")
	var rows := [_door(false), _chest(76)]
	_world.receive_delta(rows, [], -1)
	var stream := Objects.new()
	var keys := {DOOR_ID:_world.desired[DOOR_ID].key, CHEST_ID:_world.desired[CHEST_ID].key}
	stream.publication_keys = keys
	stream.admission_parent = _world
	stream.entry_publication_allowed = _world.can_publish_entry_object.bind(-1)
	_world.add_child(stream)
	stream.configure(_catalog, _world.pool, rows, AREA_ID, "")
	_world.batches.append({"owner":stream, "actors":false, "keys":keys})
	var deadline := Time.get_ticks_msec() + 20000
	while (not stream.done or not _blockers_loaded()) and Time.get_ticks_msec() < deadline:
		await process_frame
	if not _check(stream.done and stream.stats.errors.is_empty(), "stream " + str(stream.stats.errors)): return false
	if not _check(_blockers_loaded() and _collision.stats.errors.is_empty(),
			"DWK/PWK loading " + str(_collision.stats.errors)): return false
	for frame in 20:
		_world._profile_process(0.0)
		if _world.batches.is_empty(): break
		await process_frame
	_door_model = _world.instances.get(DOOR_ID) as Door
	_chest_model = _world.instances.get(CHEST_ID) as Chest
	if not _check(_door_model != null and _chest_model != null and _world.batches.is_empty()
			and _world.stats.errors.is_empty(), "adoption " + str(_world.stats.errors)): return false
	_door_model.set_process(false)
	for model in [_door_model, _chest_model]:
		model.rigs.set_process(false)
		model.rigs._update(0.0)
		var key := "t_door01" if model == _door_model else "plc_a08"
		_check(model.get_meta(Objects.MODEL_RESREF_META, "") == key and model.installation_complete
			and not model.meshes.is_empty(), key + " model admission")
		_check(model.actor_alpha != null and model.actor_alpha.models.has(0)
			and model.actor_alpha.endpoints.is_empty(), key + " material publication")
		for mesh: MeshInstance3D in model.meshes:
			_check(mesh.layers == 0 and mesh.material_override == null
				and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, key + " Godot draw or caster")
	return not _failed

func _blockers_loaded() -> bool:
	return _collision.source_rows.get(DOOR_ID, {}).get("stock_shape", {}).has("clear") \
		and _collision.source_rows.get(CHEST_ID, {}).get("stock_shape", {}).has("triangles") \
		and _collision._placed_model_refresh.is_empty()

func _check_blockers(stage: String) -> void:
	# Query the indexed object polygons directly. Tile clipping and terrain
	# height are separate from the received state of these placed models.
	var drive := _collision._stock_world_drive
	var door := drive.area_polygons(Vector2(3.25, 5), Vector2(4.75, 5), 0.1, 1.8, 0.1, -1)
	var chest := drive.area_polygons(Vector2(5.9, 5), Vector2(8.1, 5), -0.1, 1.8, 0.1, -1)
	var passable := stage.begins_with("open") or stage == "removed"
	_check(door == int(passable), "%s DWK clearance %d" % [stage, door])
	_check(chest == int(stage == "removed"), "%s PWK clearance %d" % [stage, chest])

func _picks() -> void:
	# Preserve the two physics boundaries between installation and the
	# original scripted door and chest state changes.
	await physics_frame
	await physics_frame
	# door_picking_check runs the installed positive rays after CX admission.
	# This gameplay-only fixture must never activate a Godot pick region.
	_check(_registry.stats.target_colliders == 0 and _registry._door_targets.is_empty()
			and _registry._loot_targets.is_empty() and _door_model.native_door_pick_snapshot().hits == 0
			and _chest_model.pick_surfaces.is_empty(), "duplicate prop picker")

func _step(stage: String, delta: float, door_clip: String, chest_clip: String) -> void:
	_door_model.rigs._update(delta)
	_chest_model.rigs._update(delta)
	_door_model._process(delta)
	# A bound rig reads CX's own clock. Sample after the area's one step.
	_checkpoint(stage, delta)
	var door: Dictionary = _door_model.rigs.playback_state(DOOR_ID, 0)
	var chest: Dictionary = _chest_model.rigs.playback_state(CHEST_ID, 0)
	_check(door.clip == door_clip and chest.clip == chest_clip,
		"%s expected %s/%s, got %s/%s" % [stage, door_clip, chest_clip, door.clip, chest.clip])
	if stage.ends_with("_mid"):
		# CX DbAnim.Runs starts forward playback at -1e-5 to include key zero.
		_check(absf(door.time - delta) <= 0.000011 and absf(chest.time - delta) <= 0.000011,
			stage + " clocks " + str([door, chest]))
	_check_blockers(stage)

func _exercise() -> void:
	var hinge: Node3D = _door_model.rigs.node_for(DOOR_ID, 0, "tin01_b13_03")
	var lid: Node3D = _chest_model.rigs.node_for(CHEST_ID, 0, "mesh06")
	if not _check(is_instance_valid(hinge) and is_instance_valid(lid), "original door hinge and chest lid"): return
	var closed_door := hinge.quaternion
	var closed_lid := lid.quaternion
	_step("closed", 0.0, "closed", "close")
	_world.receive_delta([_door(true), _chest(402)], [], -1)
	_step("opening", 0.0, "opening1", "close2open")
	_check(_door_model.received_state == 1 and _door_model.pending_rest == 50
		and is_equal_approx(_door_model.remaining, 1.0), "door open receipt")
	_step("opening_mid", 0.35, "opening1", "close2open")
	var opening: Dictionary = _door_model.rigs.playback_state(DOOR_ID, 0)
	var raising: Dictionary = _chest_model.rigs.playback_state(CHEST_ID, 0)
	_world.receive_delta([_door(true), _chest(402)], [], -1)
	_check(opening == _door_model.rigs.playback_state(DOOR_ID, 0)
		and raising == _chest_model.rigs.playback_state(CHEST_ID, 0), "duplicate receipt restarted a clip")
	_step("opening_end", 0.35, "opening1", "close2open")
	_check(is_equal_approx(_chest_model.rigs.playback_state(CHEST_ID, 0).time, 0.633333)
		and _chest_model.received_animation == 402, "chest must wait for server open")
	_world.receive_delta([_chest(75)], [], -1)
	_step("open", 0.35, "opened1", "open")
	_check(hinge.quaternion.angle_to(closed_door) > 1.0 and lid.quaternion.angle_to(closed_lid) > 1.0,
		"received open state failed to move the physical parts")
	_world.receive_delta([_door(false), _chest(403)], [], -1)
	_step("closing", 0.0, "closing1", "open2close")
	_check(_door_model.received_state == 0 and _door_model.pending_rest == 22
		and is_equal_approx(_door_model.remaining, 0.666667), "door close receipt")
	_step("closing_mid", 0.35, "closing1", "open2close")
	_step("closing_end", 0.35, "closed", "open2close")
	_check(_door_model.pending_rest == -1 and _chest_model.received_animation == 403
		and is_equal_approx(_chest_model.rigs.playback_state(CHEST_ID, 0).time, 0.633333), "waiting for server close")
	_world.receive_delta([_chest(76)], [], -1)
	_step("closed_again", 0.30, "closed", "close")
	_check(hinge.quaternion.angle_to(closed_door) < 0.01 and lid.quaternion.angle_to(closed_lid) < 0.01,
		"physical parts did not return to rest")
	_check(_door_model.door_stats.transitions == 2 and _door_model.door_stats.missing_clips.is_empty()
		and _chest_model.placeable_stats.missing_clips.is_empty() and _chest_model.placeable_stats.plays == 5,
		"clip coverage")
	_world.receive_delta([], [DOOR_ID, CHEST_ID], -1)
	_check(_world.instances.is_empty() and _registry.native_owners.is_empty()
		and _registry.native_bodies.is_empty(), "retired gameplay owners")
	_check_blockers("removed")
	_checkpoint("removed", 0.0)

func _run() -> void:
	_world.area_id = AREA_ID
	_world.generation = GENERATION
	_world.set_meta(&"alloy_world_output", true)
	_world.pool.picking = true
	_registry.bind_alloy_pointer(Callable())
	root.add_child(_registry)
	root.add_child(_world)
	_world.set_process(false)
	_world.instance_ready.connect(_ready_prop)
	_world.instance_removed.connect(_registry.forget_entity)
	if await _load():
		await _picks()
		if not _failed: _exercise()
	_before_close()
	if _collision.get_parent() == null: _collision.free()
	_world.close()
	_world.free()
	_registry.free()
	await process_frame
	if not _failed: print("Installed door and chest gameplay verified")
	quit(1 if _failed else 0)
