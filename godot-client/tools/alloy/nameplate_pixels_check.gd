extends "res://tools/alloy/pose_pixels_check.gd"

# Programmed actor replacement keeps the gameplay ID. The old CX height
# must disappear until a new native model has actually been admitted.
const Program = preload("res://systems/native_render/actor_gore_model.gd")
const Effects = preload("res://systems/native_render/effect_world.gd")
const Height = preload("res://systems/native_data/nameplate_anchor.gd")
const HEIGHT := &"native_nameplate_height"

func _ready_actor(id: int, source: Dictionary, instance: Node3D) -> void:
	if instance.has_meta(Program.BODY_PARTS_REVISION):
		_check(not instance.has_meta(HEIGHT), "Programmed replacement inherited a plate height")
		return
	super._ready_actor(id, source, instance)

func _prepare_pose_world(generation: int, area_id: int = AREA_ID) -> void:
	super._prepare_pose_world(generation, area_id)
	_world.pool.cooperative_templates = not OS.get_cmdline_user_args().has("--model-template=packed")

func _hook(installed: bool) -> bool:
	var point: Array[Vector3] = [Vector3.INF]
	var status: String = ClassDB.class_call_static(BACKEND, &"nameplate_hook", GENERATION, WIZARD_ID, 5, point)
	var model: Actor = _world.instances[WIZARD_ID]
	if not installed:
		return _check(status == "model_pending" and point[0] == Vector3.INF and not model.has_meta(HEIGHT) \
				and not _presenter.has_actor(WIZARD_ID), "Removed actor lent a CX hook to a shell " + status)
	if not _check(status.is_empty() and point[0].is_finite() and _presenter.owns_actor(WIZARD_ID, model) \
			and model.has_meta(HEIGHT), "Missing admitted Wizard CX hook " + status): return false
	var scale: float = _world.alloy_creature_models[WIZARD_ID][0].get("scale", 1.0)
	# The native nameplate hook uses the authored rest position, even when
	# the dummy's current headconjure is at the outgoing Wizard's anchor.
	if model.has_meta(Program.BODY_PARTS_REVISION) and not _check(
			point[0].distance_to(Vector3(0, -0.233786, 3.01745)) < 0.001,
			"Not the installed c_dummy rest hook " + str(point[0])): return false
	return _check(is_equal_approx(model.get_meta(HEIGHT), Height.height_for_head(true, point[0].z) * scale),
			"Height did not come from the newly admitted HeadConjure")

const ANCHORS := ["handconjure", "headconjure", "impact", "rhand", "lhand"]

func _state() -> Dictionary:
	return JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))

func _part(part: String) -> Vector3:
	var pose: Variant = ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION, WIZARD_ID, 0, part)
	if not _check(pose is Array and pose.size() == 7, "Missing CX part " + part + ": " + str(pose)):
		return Vector3.INF
	return Vector3(pose[0], pose[1], pose[2])

func _chunk_ready(effects: Effects) -> bool:
	var bundle := effects.chunk_model
	if not _check(effects.chunk_job < 0 and effects.jobs.is_empty() and effects._resources.is_empty()
			and "bundles" not in effects and bundle.get("alloy_actor_materials", false)
			and str(bundle.get("resource_name", "")).to_lower() == Program.Rule.DUMMY_MODEL
			and bundle.get("value", {}).get("rig_asset") is Dictionary
			and effects.ensure_chunk_model() and is_same(bundle, effects.chunk_model),
			"Installed Alloy c_dummy request " + str(bundle.get("error", effects.assets.failure))): return false
	for key in ["textures", "enhanced_material_textures", "emitter_textures", "native_draw_cache",
			"_raster_upload_sidecar", "_initial_creature_environment_images"]:
		if not _check(not bundle.has(key), "Legacy c_dummy data " + key): return false
	return true

func _replace(effects: Effects, bundle: Dictionary) -> bool:
	var old: Actor = _world.instances[WIZARD_ID]
	var motion: Dictionary = _world.motion.objects[WIZARD_ID]
	var before := _state()
	var others := int(before.pieces) - int(_world.alloy_creature_models[WIZARD_ID].size())
	var unload := bundle.is_empty()
	var captured := {}
	for part: String in ANCHORS:
		captured[part] = _part(part)
		if _failed: return false
	var lease := Program.capture(_world, WIZARD_ID, old, true)
	var impact: Vector3 = captured.impact
	if not _check(not lease.is_empty() and lease.impact == [impact.x, impact.y, impact.z],
			"Programmed lease lost live CX impact"): return false
	for part: String in ANCHORS:
		if not _check(lease.positions.get(part) == captured[part], "Stale captured " + part): return false
	if not unload:
		for key in ["resource_name", "alloy_actor_materials"]:
			var bad := bundle.duplicate()
			if key == "resource_name": bad.resource_name = "pme0"
			else: bad.erase(key)
			var denied := effects.publish_gore_model(lease, bad)
			if not _check(not denied.available and not str(denied.get("reason", "")).is_empty()
					and Program.current(_world, lease) and _world.instances[WIZARD_ID] == old,
					"Invalid dummy admitted or disturbed actor " + key) or not _hook(true): return false
	if unload:
		var result := effects.publish_gore_model(lease, bundle)
		if not _check(result.available, "Programmed model refused " + str(result)): return false
	else:
		# Consecutive requests can finish in one batch, before the presenter
		# sees the intermediate replacement. Both depend on the retiring CX pose.
		for i in 2:
			effects.actor_chunk_requests.append({"effect":i, "lease":lease})
		effects.advance_gore_models()
		if not _check(effects.actor_chunk_requests.is_empty(), "Chunk requests survived completion"): return false
	var current: Actor = _world.instances[WIZARD_ID]
	if not _check(old.retired and not old.has_meta(HEIGHT) and old != current and current.object_id == WIZARD_ID
			and current.has_meta(Program.UNLOADED) == unload and not Program.current(_world, lease)
			and is_same(motion, _world.motion.objects[WIZARD_ID])
			and not effects.publish_gore_model(lease, {}).available and _world.instances[WIZARD_ID] == current,
			"Old model, stale lease or changed gameplay owner"): return false
	if not _hook(false) or not _check(_presenter._sync_actors(_world, 0.0), _presenter._fault): return false
	var state := _state()
	if not _check(state.pieces == others + int(not unload) and state.actors == before.actors - int(unload)
			and state.actorEventOwners == state.pieces and (others > 0 or state.actorParts == 0),
			"CX replacement ownership " + str([state.actors, state.pieces, state.actorEventOwners, state.actorParts])): return false
	if unload:
		return _hook(false) and _check(not _world.alloy_creature_models.has(WIZARD_ID)
				and not _world.combat.rigs.targets.has(WIZARD_ID), "Unloaded dummy retained a model or combat rig")
	var models: Array = _world.alloy_creature_models.get(WIZARD_ID, [])
	if not _check(models.size() == 1 and models[0].model == Program.Rule.DUMMY_MODEL
			and models[0].anchor == "" and models[0].bitmap == "" and not models[0].is_plt
			and not models[0].has("plt_rows") and models[0].programmed_positions == lease.positions
			and current.meshes.is_empty() and current.actor_alpha != null
			and "endpoints" not in current.actor_alpha and not current.actor_alpha.has_method("enroll")
			and current.rigs.alloy_actor_bound(WIZARD_ID) and _world.combat.rigs.targets.get(WIZARD_ID) == current.rigs,
			"Expected just the native dummy and its gameplay rig"): return false
	for generation in [GENERATION, GENERATION - 1]:
		var denied: String = ClassDB.class_call_static(BACKEND, &"programmed_actor_part", generation,
				WIZARD_ID, "impact", 0.0, 0.0, 0.0)
		if not _check(not denied.is_empty(), "Hook write outside initial CX admission"): return false
	for part: String in ANCHORS:
		if not _check(_part(part).distance_to(captured[part]) < 0.001,
				"CX c_dummy did not preserve " + part + " at " + str(captured[part])): return false
	return _hook(true)

func _sequence() -> void:
	_world.catalog = _catalog
	if not _open_pose() or not _check(_presenter._sync_actors(_world, 0.1), _presenter._fault) or not _hook(true): return
	var initial := _state()
	var effects := Effects.new()
	effects.world = _world
	effects.world_scope = {"ticket":GENERATION}
	_world.add_child(effects)
	effects.set_process(false)
	var assets := Effects.Assets.new()
	effects.add_child(assets)
	assets.configure(_catalog)
	effects.assets = assets
	assets.completed.connect(effects.prepared)
	var limit := Time.get_ticks_msec() + 15000
	while not effects.ensure_chunk_model() and effects.chunk_job >= 0 and Time.get_ticks_msec() < limit:
		await process_frame
	if _chunk_ready(effects) and _replace(effects, effects.chunk_model) and _replace(effects, {}):
		var shell: int = _world.instances[WIZARD_ID].get_instance_id()
		var body: Dictionary = _world.desired[WIZARD_ID].object.duplicate(true)
		body.nativeBodyPartsRevision = Program.body_parts_revision(body) + 1
		if await _adopt(body):
			var next: Actor = _world.instances[WIZARD_ID]
			_check(next.get_instance_id() != shell and not next.has_meta(HEIGHT), "Body did not request fresh admission")
			if _check(_presenter._sync_actors(_world, 0.0), _presenter._fault) and _hook(true):
				var rebuilt := _state()
				if _check(rebuilt.actors == initial.actors and rebuilt.pieces == initial.pieces
						and rebuilt.actorEventOwners == initial.actorEventOwners
						and _world.alloy_creature_models[WIZARD_ID][0].model == "pme0", "Wizard was not restored"):
					print("CX Wizard hook retired through c_dummy and unload, rebuilt for ID ", WIZARD_ID)
	assets.completed.disconnect(effects.prepared)
	effects.close()
	_check(effects.chunk_model.is_empty() and effects.chunk_job < 0 and not effects.ensure_chunk_model(),
			"Retired chunk asset owner accepted another request")
	effects.free()

func _pose_removed() -> void:
	if _presenter == null: return
	_check(_presenter.actor_count() == 0, "Missing final actor removal")
	_presenter.retire(_world)
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.generation == -1 and stats.actors == 0 and stats.pieces == 0 and stats.poseOwners == 0 \
			and stats.actorEventOwners == 0 and stats.actorParts == 0 \
			and stats.textureReferences == 0 and stats.modelRetirement.remaining == 0 and stats.modelRetirement.held.is_empty(),
			"Nameplate test retained the replaced models")
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
