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
	return _check(is_equal_approx(model.get_meta(HEIGHT), Height.height_for_head(true, point[0].z) * scale),
			"Height did not come from the newly admitted HeadConjure")

func _replace(effects: Effects, bundle: Dictionary) -> bool:
	var old: Actor = _world.instances[WIZARD_ID]
	var lease := Program.capture(_world, WIZARD_ID, old, true)
	if not _check(not lease.is_empty(), "Missing programmed model lease"): return false
	var result := effects.publish_gore_model(lease, bundle)
	if not _check(result.available, "Programmed model refused " + str(result)): return false
	var current: Actor = _world.instances[WIZARD_ID]
	if not _check(old.retired and not old.has_meta(HEIGHT) and old != current and current.object_id == WIZARD_ID \
			and current.has_meta(Program.UNLOADED) == bundle.is_empty() and not Program.current(_world, lease) \
			and not _world.alloy_creature_models.has(WIZARD_ID), "Old model or appearance plan survived"): return false
	return _hook(false) and _check(_presenter._sync_actors(_world, 0.0), _presenter._fault) and _hook(false)

func _sequence() -> void:
	_world.catalog = _catalog
	if not _open_pose() or not _check(_presenter._sync_actors(_world, 0.0), _presenter._fault) or not _hook(true): return
	var effects := Effects.new()
	effects.world = _world
	var assets := Effects.Assets.new()
	root.add_child(assets)
	assets.configure(_catalog)
	effects.assets = assets
	assets.completed.connect(effects.prepared)
	var name := Program.Rule.DUMMY_MODEL
	var limit := Time.get_ticks_msec() + 15000
	while not effects.ensure_models({name:true}) and effects.requested.has(name) and Time.get_ticks_msec() < limit:
		await process_frame
	var bundle: Dictionary = effects.bundles.get(name, {})
	if _check(not bundle.is_empty() and str(bundle.get("error", "")).is_empty(), "Installed c_dummy " + assets.failure):
		if _replace(effects, bundle) and _replace(effects, {}):
			var shell: int = _world.instances[WIZARD_ID].get_instance_id()
			var body: Dictionary = _world.desired[WIZARD_ID].object.duplicate(true)
			body.nativeBodyPartsRevision = Program.body_parts_revision(body) + 1
			if await _adopt(body):
				var next: Actor = _world.instances[WIZARD_ID]
				_check(next.get_instance_id() != shell and not next.has_meta(HEIGHT), "Body did not request fresh admission")
				if _check(_presenter._sync_actors(_world, 0.0), _presenter._fault) and _hook(true):
					print("CX Wizard hook retired through c_dummy and unload, rebuilt for ID ", WIZARD_ID)
	assets.completed.disconnect(effects.prepared)
	assets.close()
	assets.free()
	effects.free()

func _pose_removed() -> void:
	if _presenter == null: return
	_check(_presenter.actor_count() == 0, "Missing final actor removal")
	_presenter.retire(_world)
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.generation == -1 and stats.actors == 0 and stats.pieces == 0 and stats.poseOwners == 0 \
			and stats.textureReferences == 0 and stats.modelRetirement.remaining == 0 and stats.modelRetirement.held.is_empty(),
			"Nameplate test retained the replaced models")
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
