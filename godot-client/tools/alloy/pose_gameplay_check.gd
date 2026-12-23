extends "res://tools/alloy/creature_gameplay_check.gd"

# Use the same indexed clearance owner as the client. Position corrections
# and large receive-time snaps are separate from path interpolation.
const Collision := preload("res://systems/native_render/drive_collision_indexed.gd")
const SECOND_LIFETIME := WIZARD_ID + 100
const TRANSFER_ID := 757
const NORTH := Vector3(0, 1, 0)
const EAST := Vector3(1, 0, 0)
const DIAGONAL := Vector3(-0.6, 0.8, 0)
var _pose_delta := 0.0

func _pose_stage(_stage: String) -> void:
	pass

func _pose_removed() -> void:
	pass

func _step_motion(seconds: float) -> void:
	_world._profile_process(seconds)
	for owner in _world.instances.values(): owner.rigs._update(seconds)
	_pose_delta += seconds

func _movement(revision: int, lifetime: int, changes: Dictionary, accept: bool = true) -> void:
	var accepted := []
	var initial: Dictionary = _world.desired[WIZARD_ID].object.replicated.merged(changes, true)
	var mirrored := _world.observe_movement([{"id":WIZARD_ID, "revision":revision, "clientKnownLifetime":lifetime,
		"rawMotionMirror":true, "created":false, "changes":changes, "initial":initial}], accepted)
	_check(accepted.size() == int(accept) and mirrored.size() == int(accept), "movement scope " + str(revision))

func _verify_actor(owner: Actor, point: Vector3, facing: Vector3, scale_value: float, stage: String) -> void:
	var id := owner.object_id
	var pose: Dictionary = _world.motion.objects[id]
	_check(pose.render.is_equal_approx(point) and pose.orientation.is_equal_approx(facing),
		stage + " displayed position or bearing " + str([pose.render,pose.orientation]))
	_check(owner.global_position.is_equal_approx(Vector3(point.x,point.z,-point.y))
		and (-owner.global_basis.z).normalized().is_equal_approx(Vector3(facing.x,0,-facing.y))
		and owner.global_basis.get_scale().is_equal_approx(Vector3.ONE * scale_value)
		and is_equal_approx(owner.renderer_visual_scale(), scale_value), stage + " gameplay transform")
	_check(_world.alloy_placement_current(id, owner), stage + " Alloy admission")
	_check(_world.combat.rigs.targets.get(id) == owner.rigs
		and _registry.native_owners.get(id) == owner and _registry._owner_pickable(id), stage + " ownership")
	_verify_alloy_selection(owner, stage)

func _sample(stage: String, point: Vector3, facing: Vector3, scale_value: float = 1.0) -> void:
	if _failed: return
	_verify_actor(_actor, point, facing, scale_value, stage)
	if _failed: return
	print("Installed pose ", stage, " ", point, " facing ", facing, " scale ", scale_value)
	_pose_stage(stage)
	_pose_delta = 0.0

func _adopt(row: Dictionary) -> bool:
	var id := int(row.id)
	_world.receive_delta([row], [], id)
	var deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		_world._profile_process(0.0)
		if _world.instances.has(id) and _world.batches.is_empty(): break
		if not _world.stats.errors.is_empty(): break
		await process_frame
	if not _check(_world.instances.has(id) and _world.installed[id] == _world.desired[id].key
			and _world.batches.is_empty() and _world.stats.errors.is_empty(), "admission " + str(_world.stats.errors)): return false
	_world.instances[id].rigs.set_process(false)
	_world.instances[id].rigs._update(0.0)
	return true

func _sequence() -> void:
	_world.catalog = _catalog
	var collision := Collision.new()
	_world.add_child(collision)
	_world.drive_collision = collision
	collision.configure(_world, _catalog, "")
	_world.receive_delta([_creature(WIZARD_ID)], [], WIZARD_ID)
	var first := _actor.get_instance_id()
	var original: Dictionary = _world.motion.objects[WIZARD_ID]
	_sample("initial", Vector3(5,5,0), NORTH)
	_step_motion(0.0)
	_sample("stationary", Vector3(5,5,0), NORTH)
	_movement(1, WIZARD_ID, {"orientation":[1,0,0]})
	for tick in 4: _step_motion(0.016)
	var midway: Vector3 = original.orientation
	_check(midway.x > 0 and midway.y > 0 and midway.is_normalized(), "turn skipped the intermediate bearing")
	_sample("turning", Vector3(5,5,0), midway)
	for tick in 46: _step_motion(0.016)
	_sample("turned", Vector3(5,5,0), EAST)
	_movement(2, WIZARD_ID, {"position":[6,5,0], "animation":0, "path":[]})
	_step_motion(0.128)
	_check(original.position == Vector3(6,5,0) and original.correction == 384, "correction duration or endpoint")
	_sample("correction", Vector3(5.25,5,0), EAST)
	_step_motion(0.384)
	_sample("corrected", Vector3(6,5,0), EAST)
	_movement(3, WIZARD_ID, {"position":[13,5,0.75], "orientation":[-0.6,0.8,0], "animation":0, "path":[]})
	_check(original.render == Vector3(13,5,0.75) and original.orientation.is_equal_approx(DIAGONAL),
		"long displacement did not snap on receipt")
	_step_motion(0.0)
	_sample("teleport", Vector3(13,5,0.75), DIAGONAL)
	var resized: Dictionary = _world.desired[WIZARD_ID].object.duplicate(true)
	# The creature root uses ScaleX uniformly. Keep the received Y and Z
	# values distinct so a changed channel or a stretched pick pose fails.
	resized.replicated.visualTransform = {"legacy":{"channels":[{"value":1.25}, {"value":0.75}, {"value":1.5}]}}
	_world.receive_delta([resized], [], WIZARD_ID)
	_step_motion(0.0)
	_check(first == _actor.get_instance_id() and is_same(original, _world.motion.objects[WIZARD_ID]), "scale replaced the wearer")
	_sample("scaled", Vector3(13,5,0.75), DIAGONAL, 1.25)
	if _failed: return
	var replacement := _creature(WIZARD_ID)
	replacement.nativeLifetime = SECOND_LIFETIME
	replacement.clientKnownLifetime = SECOND_LIFETIME
	replacement.replicated.position = [8,5,0]
	replacement.replicated.orientation = [-1,0,0]
	if not await _adopt(replacement): return
	_actor = _world.instances[WIZARD_ID]
	_check(first != _actor.get_instance_id() and not is_same(original, _world.motion.objects[WIZARD_ID]), "recycled actor reused a lifetime")
	_sample("recycled", Vector3(8,5,0), -EAST)
	_movement(99, WIZARD_ID, {"position":[17,6,2], "orientation":[1,0,0]}, false)
	_step_motion(0.0)
	_sample("stale", Vector3(8,5,0), -EAST)
	_movement(1, SECOND_LIFETIME, {"position":[7,5,0], "animation":0, "path":[]})
	_step_motion(0.512)
	_sample("moved", Vector3(7,5,0), -EAST)
	if _failed: return
	var other := _creature(WIZARD_ID)
	other.id = TRANSFER_ID
	other.nativeLifetime = TRANSFER_ID
	other.clientKnownLifetime = TRANSFER_ID
	other.replicated.position = [15,5,0]
	other.replicated.orientation = [0,-1,0]
	if not await _adopt(other): return
	_check(_world.controlled_id == TRANSFER_ID and _world.instances.size() == 2, "control transfer")
	_verify_actor(_world.instances[TRANSFER_ID], Vector3(15,5,0), -NORTH, 1.0, "new controlled actor")
	_sample("transferred", Vector3(7,5,0), -EAST)
	if _failed: return
	# A target is a gameplay instruction. Alloy consumes the resulting bearing.
	var looking := other.duplicate(true)
	looking.replicated.facingTarget = WIZARD_ID
	_world.receive_delta([looking], [], TRANSFER_ID)
	for tick in 60: _step_motion(0.016)
	var bearing: Vector3 = _world.motion.objects[TRANSFER_ID].orientation
	_check(bearing.dot(-EAST) > 0.99 and looking.replicated.orientation == [0,-1,0],
		"target did not resolve or changed the authoritative bearing")
	_verify_actor(_world.instances[TRANSFER_ID], Vector3(15,5,0), bearing, 1.0, "target facing")
	_sample("targeted", Vector3(7,5,0), -EAST)

func _prepare_pose_world(generation: int, area_id: int = AREA_ID) -> void:
	_world.area_id = area_id
	_world.generation = generation
	_world.set_meta(&"alloy_world_output", true)
	_world.pool.picking = true
	_world.pool.cooperative_templates = true
	_world.recover_invalid_visuals = true
	root.add_child(_registry)
	root.add_child(_world)
	_world.set_process(false)
	_world.instance_ready.connect(_ready_actor)
	_world.instance_removed.connect(_registry.forget_entity)

func _run() -> void:
	root.disable_3d = true
	_prepare_pose_world(GENERATION)
	if await _load():
		await _sequence()
		_world.receive_delta([], _world.instances.keys(), -1)
		_check(_world.instances.is_empty() and _world.alloy_creature_models.is_empty()
			and _world.motion.objects.is_empty() and _world.combat.rigs.targets.is_empty()
			and _registry.native_bodies.is_empty() and _registry.native_owners.is_empty(), "pose ownership after removal")
		_pose_removed()
	_world.close()
	_world.free()
	_registry.free()
	await process_frame
	if not _failed: print("Installed actor pose gameplay verified")
	quit(1 if _failed else 0)
