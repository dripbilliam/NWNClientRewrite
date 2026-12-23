extends "res://tools/alloy/creature_gameplay_check.gd"

# One moving wearer, one movement revision. Each appearance goes through the
# ordinary keyed admission queue. The Vulkan subclass observes these same owners.
const WEARER_SCALE := 1.125
const TICK := 1.0 / 60.0
const POSE := 0.42
var _motion: Dictionary
var _bow_time: float
var _bow_hand: Vector3

func _equipment_tick(_delta: float) -> void:
	pass

func _equipment_stage(_stage: String) -> void:
	pass

func _equipment_removed() -> void:
	pass

func _gear(stage: String) -> Array:
	var gear: Array = super._creature(WIZARD_ID).appearance.equipment
	gear[0].item.parts[18] = 0 # Expose the chest instead of covering it with a robe.
	if stage == "dye": gear[0].item.partColors[7] = [255,255,2,13,255,255]
	if stage in ["bow", "dye"]:
		gear[1].item = {"baseItem":8, "modelType":2, "parts":[11,11,11], "field2a8":0}
	# Keep the shield equipped even when the two-handed bow suppresses its model.
	gear.append({"slot":32, "item":{"baseItem":14, "modelType":0, "parts":[11]}})
	gear.append({"slot":1, "item":{"baseItem":17, "modelType":1, "parts":[6], "colors":[10,20,30,40,50,60]}})
	gear.append({"slot":64, "item":{"baseItem":80, "modelType":1, "parts":[2], "colors":[10,20,30,40,50,60]}})
	return gear

func _creature(id: int) -> Dictionary:
	var row := super._creature(id)
	row.appearance.appearance = 3
	row.appearance.equipment = _gear("shield")
	row.replicated.stats.racialType = 3
	row.replicated.visualTransform = {"legacy":{"channels":[{"value":WEARER_SCALE}]}}
	return row

func _left_hand() -> Vector3:
	return _actor.to_local(_actor.physical_part("lhand").global_position)

func _swap(stage: String) -> bool:
	var previous := _actor.get_instance_id()
	var before: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	var origin: Vector3 = _motion.render
	var heading: Vector3 = _motion.orientation
	var last_hand := _left_hand()
	if _failed: return false
	var old_key: String = _world.desired[WIZARD_ID].key
	var row: Dictionary = _world.desired[WIZARD_ID].object.duplicate(true)
	row.appearance.equipment = _gear(stage)
	_world.receive_delta([row], [], WIZARD_ID)
	var key: String = _world.desired[WIZARD_ID].key
	if not _check(key != old_key, stage + " equipment revision did not invalidate appearance"): return false
	# Wait for the actual workers without advancing simulation time. A discontinuity
	# here belongs to the handover, independent of the worker's wall-clock cost.
	var deadline := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < deadline:
		_world._profile_process(0.0)
		if _world.installed.get(WIZARD_ID) == key and _world.batches.is_empty(): break
		if not _world.stats.errors.is_empty(): break
		await process_frame
	_actor = _world.instances.get(WIZARD_ID) as Actor
	if not _check(_actor != null and _actor.get_instance_id() != previous and _actor.installation_complete
			and _world.installed.get(WIZARD_ID) == key and _world.batches.is_empty()
			and _world.stats.errors.is_empty(), stage + " replacement " + str(_world.stats.errors.slice(0,3))): return false
	_actor.rigs.set_process(false)
	_actor.rigs._update(0.0)
	var after: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	var movement: Dictionary = _world.motion.objects[WIZARD_ID]
	print("Equipment ", stage, " swap ", origin, " -> ", movement.render, " distance ",
		origin.distance_to(movement.render), " walk ", before, " -> ", after, " time change ", after.time - before.time)
	if not _check(before.clip == "walk" and after.clip == before.clip and is_equal_approx(after.time, before.time),
			stage + " lost active walk before publication"): return false
	# Sample the same playback system on both sides of the zero-time replacement.
	_equipment_tick(0.0)
	if _failed: return false
	var published: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	if not _check(published.clip == before.clip and is_equal_approx(published.time, before.time)
			and last_hand.distance_to(_left_hand()) < 0.0001,
			stage + " lost active walk or pose at equipment handover"): return false
	return _check(is_same(_motion, movement) and origin.is_equal_approx(movement.render)
		and heading.is_equal_approx(movement.orientation) and movement.active and movement.animation == 2
		and _world.combat.rigs.targets.get(WIZARD_ID) == _actor.rigs
		and _registry._owner_pickable(WIZARD_ID), stage + " movement, combat or selection owner")

func _attachment(plan: Array, index: int, parent: int, anchor: String, scale_factor: float) -> void:
	var piece: Dictionary = plan[index]
	var target: Node3D = _actor.rigs.node_for(WIZARD_ID, parent, anchor)
	var part: Node3D = _actor.rigs.node_for(WIZARD_ID, index)
	if not _check(piece.parent_model == parent and piece.anchor == anchor and not piece.get("graft", false)
			and is_equal_approx(piece.scale, scale_factor) and target != null and part != null,
			"attachment inputs " + str(piece)): return
	var holder := part.get_parent() as Node3D
	var rig: Dictionary = _actor.rigs.entities[WIZARD_ID]
	for binding in rig.attachments:
		if rig.nodes[binding.node] != holder: continue
		_check(rig.nodes[binding.anchor] == target and holder.global_position.distance_to(target.global_position) < 0.001
			and holder.global_basis.get_scale().is_equal_approx(Vector3.ONE * scale_factor * WEARER_SCALE),
			"%s anchor or scale %s" % [piece.model, holder.global_transform])
		return
	_check(false, "missing attachment binding " + str(piece.model))

func _models(stage: String) -> void:
	var plan: Array = _world.alloy_creature_models[WIZARD_ID]
	var names := []
	for piece in plan: names.append(str(piece.model).to_lower())
	print("Equipment ", stage, " pieces ", names)
	var bow := stage in ["bow", "dye"]
	var weapons := ["wbwln_b_011", "wbwln_m_011", "wbwln_t_011"] if bow else ["wswls_b_011", "wswls_m_011", "wswls_t_011"]
	var chest := names.find("pma0_chest019")
	var cloak := names.find("pma0_cloak_001")
	var helmet := names.find("helm_006")
	var shield := names.find("ashsw_011")
	if not _check(plan.size() == _actor.model_names.size() and names.front() == "pma0" and plan[0].parent_model == -1
			and chest > 0 and cloak > 0 and helmet > 0 and "pma0_head001" not in names and (shield < 0) == bow,
			stage + " body or worn item selection"): return
	var armor: Dictionary = plan[chest]
	var torso: Node3D = _actor.rigs.node_for(WIZARD_ID, 0, "torso_g")
	var outer: Node3D = _actor.rigs.node_for(WIZARD_ID, cloak, "torso_g")
	var graft: Node3D = _actor.rigs.node_for(WIZARD_ID, chest)
	_check(armor.parent_model == 0 and armor.anchor == "torso_g" and armor.graft
		and torso != null and outer != null and torso != outer and graft.get_parent().get_parent() == torso,
		stage + " body graft owner")
	var rows := Array(armor.plt_rows).slice(4,6)
	_check(rows == ([1026,1037] if stage == "dye" else [1076,1069]), stage + " per-part dye " + str(rows))
	_attachment(plan, helmet, 0, "head_g", 0.7)
	if not bow: _attachment(plan, shield, 0, "lforearm", 0.8)
	var held: Array = _actor.equipment_models.get(16, [])
	if not _check(held.size() == 3 and _actor.equipment_models.get(32, []) == ([] if bow else [shield]),
		stage + " held slots " + str(_actor.equipment_models)): return
	for i in held.size():
		var index: int = held[i]
		_check(names[index] == weapons[i] and not plan[index].get("nativeCompoundFallback", true),
			stage + " original component " + str(index))
		var secondary := bow and i > 0
		_attachment(plan, index, held[0] if secondary else 0, "root" if secondary else ("lhand" if bow else "rhand"), 0.8)
	_check(is_equal_approx(_actor.renderer_visual_scale(), WEARER_SCALE), stage + " wearer visual scale")
	_check(_actor.actor_alpha != null and "endpoints" not in _actor.actor_alpha and not _actor.actor_alpha.has_method("enroll")
		and not _actor.rigs.entities[WIZARD_ID].has("skins") and not _actor.rigs.has_method("_publish_skin_native")
		and _actor.find_children("*", "Skeleton3D", true, false).is_empty(),
		stage + " unexpected Godot materials or skin")
	for mesh: MeshInstance3D in _actor.meshes:
		if not _check(mesh.mesh == null and mesh.skin == null and mesh.layers == 0 and mesh.material_override == null
				and mesh.has_meta("native_pick_bounds") and not mesh.has_meta("native_pick_shape")
				and not mesh.has_meta("collision_body"), stage + " unexpected Godot equipment draw or pick body"): break

func _walk_stage(stage: String) -> void:
	if stage == "shield": _equipment_tick(0.0)
	if _failed: return
	var initial := _left_hand()
	if _failed: return
	var excursion := 0.0
	var origin := _actor.global_position
	_cues.clear()
	_actor.rigs.animation_event.connect(func(who: int, cue: String, serial: int): _cues.append([who,cue,serial]))
	# Advance the normal clock without seeking or replaying a clip. The walk has
	# two footstep events at .3 s and two at .8 s. Starting from .42 s should
	# deliver .8 then .3 exactly once as the animation completes one full loop.
	var state: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	var tick := TICK
	for frame in 160:
		var before: float = state.time
		_world._profile_process(tick)
		_actor.rigs._update(tick)
		_equipment_tick(tick)
		if _failed: return
		# One complete walk loop can return the hand to its starting point.
		excursion = maxf(excursion, initial.distance_to(_left_hand()))
		state = _actor.rigs.playback_state(WIZARD_ID, 0)
		# Shorten the last tick using the measured gait speed, never the clip
		# clock itself. A retained walk can cross the loop before this sample.
		var speed := (float(state.time) - before) / tick
		tick = TICK
		if _cues.is_empty(): continue
		if is_equal_approx(state.time, POSE): break
		if speed > 0.0 and state.time < POSE:
			tick = minf(tick, 0.95 * (POSE - state.time) / speed)
	var local := _left_hand()
	print("Equipment ", stage, " walk ", state, " cues ", _cues, " render ", _motion.render, " hand ", local, " excursion ", excursion)
	_check(state.clip == "walk" and is_equal_approx(state.time, POSE)
		and _cues.count([WIZARD_ID,"snd_footstep",state.serial]) == (2 if stage == "shield" else 4),
		stage + " moving walk or cues")
	_check(_actor.global_position.distance_to(origin) > 0.1 and excursion > 0.001
		and _motion.has("orientation") and _motion.has("render")
		and _actor.global_position.is_equal_approx(Vector3(_motion.render.x, _motion.render.z, -_motion.render.y)),
		stage + " movement or pose")
	if stage == "bow":
		_bow_time = state.time
		_bow_hand = local
	elif stage == "dye":
		_check(is_equal_approx(_bow_time, state.time) and local.distance_to(_bow_hand) < 0.0001, "dye comparison pose changed")
	_models(stage)
	_actor.rigs.set_process(false)
	await _pick()
	if not _failed: _equipment_stage(stage)

func _changes() -> void:
	_world.catalog = _catalog
	_motion = _world.motion.objects[WIZARD_ID]
	var accepted := []
	_world.observe_movement([{"id":WIZARD_ID, "clientKnownLifetime":WIZARD_ID, "revision":1, "created":false,
		"rawMotionMirror":true, "changes":{"position":[5,5,0], "animation":2, "orientation":[0,1,0], "path":[[5,5,0],[5,25,0]]},
		"initial":{"position":[5,5,0], "animation":2, "walkRate":2000, "runRate":4000}}], accepted)
	if not _check(accepted.size() == 1, "walk update refused"): return
	_world.apply_pose(WIZARD_ID)
	for stage in ["shield", "bow", "dye", "restored"]:
		if stage != "shield" and not await _swap(stage): return
		await _walk_stage(stage)
		if _failed: return

func _run() -> void:
	root.disable_3d = true
	_world.area_id = AREA_ID
	_world.generation = GENERATION
	_world.set_meta(&"alloy_world_output", true)
	_world.pool.cooperative_templates = true
	root.add_child(_registry)
	root.add_child(_world)
	_world.set_process(false)
	_world.instance_ready.connect(_ready_actor)
	_world.instance_removed.connect(_registry.forget_entity)
	if await _load():
		await _changes()
		_world.receive_delta([], _world.instances.keys(), -1)
		_check(_world.instances.is_empty() and _world.installed.is_empty() and _world.alloy_creature_models.is_empty()
			and _world.combat.rigs.targets.is_empty() and _world.motion.objects.is_empty()
			and _registry.native_owners.is_empty() and "native_bodies" not in _registry, "equipment retirement")
		_equipment_removed()
	_world.close()
	_world.free()
	_registry.free()
	await process_frame
	if not _failed: print("Installed equipment gameplay verified")
	quit(1 if _failed else 0)
