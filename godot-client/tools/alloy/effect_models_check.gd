extends "res://tools/alloy/actor_callback_check.gd"

# Installed elemental shield, in the same CX area as the walking Wizard.
const EFFECT := 7301
const WORLD_PARENT := 0x7f000000
const AT := Vector3(6.0, 5.0, 1.25)

func _effect_owners(count: int) -> bool:
	var state := _stats()
	return _check(state.effectModels == count and state.effectListeners == count and state.presents == 0,
			"effect models/listeners " + str([state.effectModels, state.effectListeners]))

func _root_at(point: Vector3) -> bool:
	var pose: Variant = ClassDB.class_call_static(BACKEND, &"effect_part", GENERATION, EFFECT, "root", 1)
	return _check(pose is Array and pose.size() == 7 and
			Vector3(pose[0], pose[1], pose[2]).distance_to(point) < 0.001,
			"CX effect world pose %s expected %s" % [pose, point])

func _shield() -> bool:
	if not _effect_owners(1): return false
	var stale: String = ClassDB.class_call_static(BACKEND, &"effect_model", GENERATION - 1, EFFECT, "")
	if not _check(not stale.is_empty(), "old area removed a current effect"): return false
	# Use the installed ttr01 header and CX day/night clock before the first fog update.
	var lighting := preload("res://tools/alloy/actor_lifetime_check.gd").sample_actor_clock(
			_pose_tile(0).get_slice("_", 0), GENERATION, 0)
	if not _ok(lighting): return false
	for shown in [1, 0, 1]:
		if not _ok(ClassDB.class_call_static(BACKEND, &"camera", GENERATION, 5.0, 5.0, 16.0,
				1.0, 0.0, 0.0, 0.0, 45.0, 0)): return false
		if not _ok(ClassDB.class_call_static(BACKEND, &"effect_pose", GENERATION, EFFECT,
				AT.x, AT.y, AT.z, 1.0, 0.0, 0.0, 0.0, 1.0, shown, WORLD_PARENT, 0, 0, "", 0)): return false
		if not _ok(ClassDB.class_call_static(BACKEND, &"check_environment_frame", GENERATION)): return false
		if not _effect_owners(1) or not _root_at(AT): return false
	var missing: Variant = ClassDB.class_call_static(BACKEND, &"effect_part", GENERATION, EFFECT, "missing_part", 1)
	if not _check(missing is Array and missing.is_empty(), "missing part resolved to a pose"): return false

	if not _ok(ClassDB.class_call_static(BACKEND, &"effect_play", GENERATION, EFFECT,
			"duration", 1.0, FRESH, 0.0)): return false
	# DbAnim starts a fresh forward clip one step before the first key.
	var start: Array = ClassDB.class_call_static(BACKEND, &"effect_info", GENERATION, EFFECT, "duration")
	if not _check(absf(start[0]) < 0.0001, "unexpected initial clock"): return false
	if not _step(0.2) or not _ok(ClassDB.class_call_static(BACKEND, &"check_effect_pixels", GENERATION, EFFECT)): return false
	if not _start_walk() or not _step(0.1): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"effect_pose", GENERATION, EFFECT,
			0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1, WIZARD_ID, 0, 0, "rhand", 0)): return false
	# Bind once. Only CX advances the hand and its attached model between reads.
	var first := Vector3.ZERO
	for sample in 2:
		if sample and (not _step(0.15) or not _step(0.15)): return false
		var clock: Variant = ClassDB.class_call_static(BACKEND, &"effect_info", GENERATION, EFFECT, "duration")
		if not _check(clock is Array and clock.size() == 2 and is_equal_approx(clock[1], 1.0)
				and is_equal_approx(clock[0], start[0] + 0.3 + sample * 0.3), "installed duration clock " + str(clock)): return false
		var hand: Variant = ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION, WIZARD_ID, 0, "rhand")
		if not _check(hand is Array and hand.size() == 7, "Wizard hand " + str(hand)): return false
		var point := Vector3(hand[0], hand[1], hand[2])
		if not _root_at(point): return false
		if sample == 0: first = point
		elif not _check(point.distance_to(first) > 0.001, "Wizard hand did not move"): return false
	return true

var _effect_owner

func _step(delta: float) -> bool:
	if not super._step(delta): return false
	return _effect_owner == null or _ok(_effect_owner.sync_effect_models(GENERATION, _presenter))

func _cast_and_rebind(owner) -> bool:
	var casts = owner.casts
	var request: Dictionary = casts.record(_world.desired[WIZARD_ID].object)
	var cast = casts.create_handle(request, "vdr_eleshield", "cast")
	casts.command(cast, {"kind":"attach", "attached":true, "part":"absent_part"})
	casts.pump()
	if not _ok(owner.sync_effect_models(GENERATION, _presenter)): return false
	if not _check(is_instance_valid(cast.model) and not cast.model.visible and _stats().effectVisible == 0,
			"lost cast anchor submitted at the origin"): return false
	casts.command(cast, {"kind":"attach", "attached":true, "part":"rhand"})
	if not _ok(owner.sync_effect_models(GENERATION, _presenter)) or not _check(_stats().effectVisible == 1,
			"cast did not recover on hand"): return false
	# Remove the native owner only. Preserve the same physical input node,
	# ID and socket across re-admission with no intervening publication.
	if not _check(_presenter._remove_actor(WIZARD_ID, true) and _stats().effectVisible == 0,
			"withdrawing the actor left its rider visible"): return false
	if not _check(_presenter._sync_actors(_world, 0.0) and _presenter.owns_actor(WIZARD_ID, _actor),
			"actor readmission " + _presenter._fault): return false
	if not _ok(owner.sync_effect_models(GENERATION, _presenter)) or not _check(_stats().effectVisible == 1,
			"same actor readmission missed the cast"): return false
	casts.destroy_handle(cast)
	for rgb in [[0.25, 0.5, 1.0], null]:
		if not _check(_actor.equipment_colour_scope(16, 4, rgb), "held colour scope") or not _ok(
				_actor.publish_equipment_colours(GENERATION)): return false
		for index in _actor.equipment_models[16]:
			if not _check(not _actor.rigs.entities[WIZARD_ID].models[index].has("native_owner"),
					"held colour started a Godot pose owner"): return false
	return _effect_owners(0)

func _gameplay_effects() -> bool:
	var owner := preload("res://systems/native_render/effect_world.gd").new()
	_world.add_child(owner)
	owner.set_process(false)
	owner.world = _world
	owner.world_scope = {"ticket":_world.generation}
	owner.client = owner
	owner.casts = preload("res://systems/native_render/cast_visual_world.gd").new()
	owner.casts.configure(owner)
	owner.equipped_attacks = preload("res://systems/native_render/equipped_attack_world.gd").new()
	owner.equipped_attacks.configure(owner)
	owner.special_attacks = preload("res://systems/native_render/special_attack_world.gd").new()
	owner.special_attacks.configure(owner)
	var result := _mounted(owner) and _cast_and_rebind(owner)
	if result:
		_world.combat.engine.presentation_event.connect(owner._weapon_event)
		_effect_owner = owner
		result = super._playback()
		_effect_owner = null
		var counts: Dictionary = owner.equipped_attacks.stats
		result = _check(counts.events == 6 and counts.created > 0 and counts.created == counts.destroyed
				and counts.failed == 0 and owner._weapon_events.is_empty(),
				"installed sword effects " + str(counts) + " " + str(owner.diagnostics)) and result
		print("CX sword effects ", counts.created, " created / ", counts.destroyed, " released")
	owner.close()
	owner.free()
	return result and _effect_owners(0)

func _mounted(owner) -> bool:
	if not _ok(owner.sync_effect_models(GENERATION, _presenter)): return false
	if not _check(owner.ensure_models({"vdr_eleshield":true, "c_dummy":true}), "prefetch effect"): return false
	var shield = owner.create_model(41, "vdr_eleshield")
	if not _check(is_instance_valid(shield) and shield.get_child_count() == 0 and shield.clip_length("duration") > 0,
			"expected only the live CX shield"): return false
	if not _check(shield.play_effect_clip("duration", 1.0, FRESH, 0.0), "duration refused"): return false
	var hand := _actor.rigs.node_for(WIZARD_ID, 0, "rhand") as Node3D
	if not _check(shield.attach_to(hand), "missing hand"): return false
	if not _ok(owner.sync_effect_models(GENERATION, _presenter)): return false
	var p: Array = ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION, WIZARD_ID, 0, "rhand")
	var at: Array = shield.part_pose("root", true)
	if not _check(p.size() == 7 and at.size() == 7 and Vector3(p[0],p[1],p[2]).distance_to(
			Vector3(at[0],at[1],at[2])) < 0.001, "gameplay effect missed hand " + str([p, at])): return false
	# An auxiliary object owns its own native parts and can be withdrawn independently.
	var pivot = owner.create_model(42, "c_dummy")
	if not _check(is_instance_valid(pivot), "missing c_dummy"): return false
	pivot.position = Vector3(7, 1, -5)
	var first: Array = pivot.part_pose("root", true)
	if not _check(first.size() == 7 and Vector3(first[0], first[1], first[2]).distance_to(Vector3(7,5,1)) < 0.001,
			"first projectile point lookup " + str(first)): return false
	if not _check(shield.attach_to(pivot.node_for(0, "root"), 3), "effect attachment"): return false
	if not _ok(owner.sync_effect_models(GENERATION, _presenter)): return false
	owner.release_model(pivot)
	if not _ok(owner.sync_effect_models(GENERATION, _presenter)) or not _effect_owners(1): return false
	shield.detach()
	shield.position = Vector3(7, 1, -5)
	var channels := []
	for i in 10: channels.append({"value":1.0 if i in [0,1,2,9] else 0.0})
	channels[8].value = 0.5
	if not _ok(shield.configure_effect_transform(channels, _world._actor_visual_timer)): return false
	if not _ok(owner.sync_effect_models(GENERATION, _presenter)): return false
	at = shield.part_pose("root", true)
	if not _check(_stats().effectCurves == 1 and at.size() == 7 and absf(at[2] - 1.5) < 0.001,
			"CX visual offset " + str(at)): return false
	owner.release_model(shield)
	return _check(owner.models.is_empty() and _stats().effectCurves == 0, "effect or transform retained")

func _playback() -> bool:
	if not _effect_owners(0): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"effect_model", GENERATION, EFFECT, "vdr_eleshield")): return false
	var passed := _shield()
	if not _ok(ClassDB.class_call_static(BACKEND, &"effect_model", GENERATION, EFFECT, "")): return false
	var stale: Variant = ClassDB.class_call_static(BACKEND, &"effect_part", GENERATION, EFFECT, "root", 1)
	if not _check(stale is String and not stale.is_empty(), "retired effect still answered"): return false
	return _effect_owners(0) and passed and _gameplay_effects()

func _pose_removed() -> void:
	super._pose_removed()
	if not _failed: print("Alloy installed effect models verified")
