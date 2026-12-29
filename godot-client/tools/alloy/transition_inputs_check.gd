extends "res://tools/alloy/dense_terrain_inputs_check.gd"

const Settings := preload("res://systems/native_render_settings.gd")
const Actions := preload("res://systems/native_data/stock_option_actions.gd")
var _settings: Settings
var _setters: Dictionary

const Targets := preload("res://systems/native_render/transition_targets.gd")
const WALK_PLAYER := preload("res://tools/alloy/creature_gameplay_check.gd").WIZARD_ID
const EARLY_COLOUR := Color("#bf2080")
var _exits: Dictionary
var _receipts: Dictionary
var _trap_receipts: Dictionary
var _creation_only := "--creation-only" in OS.get_cmdline_user_args()
var _bound_visits := 0
var _scene_revokes := 0
var _first_exit_id := -1
var _lit_views := 0
var _unlit_views := 0
var _pick_visits := 0

func _trigger_stats() -> Dictionary:
	return JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))

func _create(generation: int, id: int, points: PackedVector3Array, indices: PackedInt32Array) -> String:
	return ClassDB.class_call_static(Output.BACKEND, &"trigger_create", generation, id, points, indices)

func _remove_trigger(generation: int, id: int) -> String:
	return ClassDB.class_call_static(Output.BACKEND, &"trigger_remove", generation, id)

func _highlight(generation: int, id: int, active: int, height: float, half: int) -> String:
	return ClassDB.class_call_static(Output.BACKEND, &"trigger_highlight", generation, id, active, height, half)

func _highlight_state(id: int, active: bool, height: float, half: bool, label: String) -> bool:
	if not _registered(id, label): return false
	var entry: Dictionary = _trigger_stats().transitionSource.entries[0]
	return _expect(entry.active == active and entry.half == half and entry.height == height,
			label + " wrong CX highlight " + str(entry))

func _empty_triggers(label: String) -> bool:
	var state := _trigger_stats()
	return _expect(state.transitionCount == 0 and (state.transitionSource == null
			or state.transitionSource.entries.is_empty()), label + " " + str(state.transitionSource))

func _registered(id: int, label: String, offset := Vector3.ZERO) -> bool:
	var state := _trigger_stats()
	if not _expect(state.generation == _cx_generation and state.transitionCount == 1
			and state.transitionSource != null and state.transitionSource.entries.size() == 1,
			label + " expected one native trigger " + str(state.transitionSource)): return false
	var entry: Dictionary = state.transitionSource.entries[0]
	var lo := Vector3(entry.minX, entry.minY, entry.minZ)
	var hi := Vector3(entry.maxX, entry.maxY, entry.maxZ)
	return _expect(entry.id == id and entry.scene == state.transitionSource.scene and entry.scene != 0
			and entry.outline == 4 and entry.triangles == 2 and lo.is_equal_approx(Vector3(48,19,0.05) + offset)
			and hi.is_equal_approx(Vector3(52,21,0.05) + offset), label + " native geometry " + str(entry))

func _shifted(row: Dictionary) -> Dictionary:
	var moved := row.duplicate(true)
	for point in moved.replicated.vertices:
		point[0] += 3.0
		point[2] += 0.25
	return moved

func _walk_points(targets: Targets, picks: Registry, id: int) -> bool:
	if not _expect(picks.entities.has(id) and picks.native_owners.get(id) == targets.instances.get(id),
			"missing admitted travel owner"): return false
	var entity: Dictionary = picks.entities[id]
	# The same exit is approached from the west and north. The indexed
	# surface is at 0.05, but the received walk outline is at zero.
	for sample in [[Vector3(47,20,1), [48.5,20.0,0.0]], [Vector3(50,22.5,1), [50.0,20.5,0.0]],
			[Vector3(49.25,19.75,1.5), [49.25,19.75,1.5]]]:
		var point := targets.walk_point(_cx_generation, id, entity, WALK_PLAYER, sample[0])
		if not _expect(point == sample[1], "CX walk from %s returned %s" % [sample[0],point]): return false
	var stale := 91 if _cx_generation == 93 else _cx_generation - 1
	return _expect(targets.walk_point(stale, id, entity, WALK_PLAYER, Vector3(47,20,1)).is_empty(),
			"stale generation returned a walk point")

func _replace_broken(targets: Targets, picks: Registry, row: Dictionary, bound: bool) -> bool:
	# The same bad packet may arrive while waiting for CX or after admission.
	var id := int(row.id)
	var geometry := Targets.Surface.world_geometry(row)
	var broken := row.duplicate(true)
	broken.replicated.vertices[1][2] = NAN
	_expect(Targets.Surface.world_geometry(broken).is_empty(), "nonfinite trigger")
	var previous: Targets.Target = targets.instances[id]
	var prior_entity: Dictionary = picks.entities[id]
	var invalid_before := int(targets.stats.invalid)
	if not _expect(targets.receive([broken], [], true) and int(targets.stats.invalid) == invalid_before + 1
			and previous.is_queued_for_deletion() and previous.bound_generation(id) == -1
			and not targets.instances.has(id) and not targets.objects.has(id)
			and not picks.entities.has(id) and not picks.native_owners.has(id),
			"malformed replacement retained travel ownership"): return false
	if bound and not _empty_triggers("malformed replacement retained native geometry"): return false
	if bound and not _expect(targets.walk_point(_cx_generation, id, prior_entity, WALK_PLAYER, Vector3(47,20,1)).is_empty(),
			"withdrawn exit returned a walk point"): return false
	if not _expect(targets.receive([row], [], true) and targets.instances.has(id)
			and targets.instances[id] != previous and picks.native_owners.get(id) == targets.instances[id]
			and picks.entities.has(id) and not is_same(prior_entity, picks.entities[id]),
			"corrected replacement lost travel ownership"): return false
	var pending: Dictionary = targets.instances[id].pending_geometry
	if not bound: return _expect(pending == geometry, "corrected polygon missing before scene creation")
	if not _expect(targets.walk_point(_cx_generation, id, prior_entity, WALK_PLAYER, Vector3(47,20,1)).is_empty(),
			"reused exit ID accepted the prior entity"): return false
	return _expect(pending.is_empty(), "admitted polygon still staged") and _registered(id, "corrected replacement")

func _early_receipt(targets: Targets, picks: Registry, row: Dictionary) -> void:
	# Snapshots can arrive before begin_area. Only the surviving version of
	# a pending receipt should be admitted when its terrain is ready.
	var id := int(row.id)
	if not _expect(targets.receive([row]) and picks.entities.has(id), "missing early transition"): return
	if not _replace_broken(targets, picks, row, false): return
	_expect(targets.receive([], [id], true) and not picks.entities.has(id), "early removal")
	_expect(targets.receive([_shifted(row)], [], true) and targets.receive([row], [], true), "early replacement")
	if not _creation_only: _expect(picks.trigger_bounds(id) == null, "transition bounds before native admission")
	_empty_triggers("registered before area")

func _bind_receipt(targets: Targets, row: Dictionary, generation: int) -> bool:
	var id := int(row.id)
	var geometry := Targets.Surface.world_geometry(row)
	var stale := generation - 2 if generation == 93 else generation - 1
	if not _empty_triggers("registered before binding"): return false
	_expect(not targets.bind_alloy(stale).is_empty(), "wrong world bound")
	_expect(not _create(stale, id, geometry.vertices, geometry.indices).is_empty(), "stale creation")
	_expect(not _highlight(generation, id, 1, -2.0, 1).is_empty(), "setter before creation")
	if not _empty_triggers("stale admission"): return false
	if generation == 91:
		# A failed bind cannot remove another owner or consume the receipt.
		var moved := Targets.Surface.world_geometry(_shifted(row))
		if not _expect(_create(generation, id, moved.vertices, moved.indices).is_empty(), "conflicting owner"): return false
		_expect(not targets.bind_alloy(generation).is_empty(), "conflicting bind succeeded")
		_registered(id, "bind rollback", Vector3(3,0,0.25))
		if not _expect(_remove_trigger(generation, id).is_empty(), "conflicting owner release"): return false
	elif generation == 92:
		# The first exit must remain retryable if a second trigger fails
		# validation, including failure after CX created its geometry.
		var original: Targets.Target = targets.instances[id]
		var second := _shifted(row)
		var other := id + 0x10000
		second.id = other
		second.replicated.erase("field40c")
		_expect(targets.receive([second], [], true), "missing second pending receipt")
		if not _expect(targets.bind_alloy(generation) == "Invalid trigger height for " + str(other),
				"missing second height accepted"): return false
		if not _empty_triggers("invalid second height retained first trigger"): return false
		var oversized := second.duplicate(true)
		oversized.replicated.field40c = 1.0e300
		_expect(targets.receive([oversized], [], true), "missing oversized pending receipt")
		if not _expect(not targets.bind_alloy(generation).is_empty(), "out-of-range pending height accepted"): return false
		if not _empty_triggers("failed highlight retained prism"): return false
		if not _expect(targets.receive([], [other], true) and targets.instances.get(id) == original
				and original.pending_geometry == geometry and original.bound_generation(id) == -1,
				"failed second highlight consumed the first receipt"): return false
	elif generation == 93:
		for bits in [[0.5], [2], ["1"], [1, 1]]:
			var bad := row.duplicate(true)
			bad.replicated.interactionFlags = bits
			_expect(targets.receive([bad], [], true), "malformed bit receipt")
			_expect(targets.bind_alloy(generation).begins_with("Invalid transition flags"), "malformed flags accepted")
			if not _empty_triggers("malformed flags left a trigger"): return false
		_expect(targets.receive([row], [], true), "numeric pending correction")
	var error := targets.bind_alloy(generation)
	if not _expect(error.is_empty(), "transition bind " + error) or not _highlight_state(id, true, 0.0, true, "initial"): return false
	_expect(targets.instances[id].pending_geometry.is_empty(), "published geometry still staged")
	_no_pick_proxy(targets, targets.registry, id)
	_expect(targets.bind_alloy(generation).is_empty(), "repeat bind failed")
	_expect(not _create(generation, id, geometry.vertices, geometry.indices).is_empty(), "duplicate creation")
	_expect(not _remove_trigger(stale, id).is_empty(), "stale release")
	var other_id := int(_receipts.dense_b.id) if id == int(_receipts.dense_a.id) else int(_receipts.dense_a.id)
	for invalid in [[stale, id], [generation, other_id]]:
		var bounds := [Vector3.INF, Vector3.INF]
		var result: String = ClassDB.class_call_static(Output.BACKEND, &"trigger_bounds", invalid[0], invalid[1], bounds)
		_expect(not result.is_empty() and bounds == [Vector3.INF, Vector3.INF], "stale or foreign trigger bounds")
	_expect(not _highlight(stale, id, 0, 9.0, 0).is_empty(), "prior generation changed reused ID")
	_expect(not _highlight(generation, other_id, 0, 9.0, 0).is_empty(), "foreign ID changed current trigger")
	if not _highlight_state(id, true, 0.0, true, "duplicate or stale call"): return false
	# Compare the actual registered CX payload across the retired and new scenes.
	var payload := int(_trigger_stats().transitionSource.entries[0].id)
	if generation == 91:
		_first_exit_id = payload
	elif generation == 93:
		if not _expect(payload == _first_exit_id and payload >= 0x80000000,
				"return visit did not reuse the external exit ID"): return false
		print("DensePerf CX exit reused ", payload, " across generations 91 and 93")
	_bound_visits += 1
	return true

func _creation_grid(terrain: Terrain, targets: Targets, row: Dictionary, generation: int) -> bool:
	# Live startup binds the area before the terrain batches, without
	# waiting for a camera, pointer provider or an accepted view.
	var error := terrain.begin_alloy_area(generation, false, true)
	if not _expect(error.is_empty(), "begin transition area " + error): return false
	_cx_generation = generation
	if not _bind_receipt(targets, row, generation): return false
	if not _expect(_trigger_stats().tiles == 0, "first trigger arrived after terrain"): return false
	error = ClassDB.class_call_static(Output.BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)
	for i in terrain.definition.tiles.size() + 1:
		if not error.is_empty() or terrain.alloy_tiles_ready: break
		error = terrain.publish_alloy_tiles(generation)
	var state := _trigger_stats()
	if not _expect(error.is_empty() and terrain.alloy_tiles_ready and state.tiles == 100 and state.presents == 0,
			"DensePerf terrain after trigger admission " + error): return false
	var disclosed := preload("res://tools/dense_target.gd").exit_id(targets, state)
	if not _expect(disclosed == int(row.id), "CX exit differs from current disclosure"): return false
	print("DensePerf native trigger ", generation, " before and after 100 tiles ", state.transitionSource)
	return _highlight_state(int(row.id), true, 0.0, true, "after terrain publication")

func _highlight_updates(targets: Targets, picks: Registry, row: Dictionary, generation: int) -> void:
	var id := int(row.id)
	var raised := row.duplicate(true)
	raised.replicated.field40c = -2.0
	if not _expect(targets.receive([raised], [], true), "signed height update"): return
	if not _highlight_state(id, true, 2.0, true, "negative height"): return
	print("DensePerf signed highlight ", generation, " -2 -> ", _trigger_stats().transitionSource.entries[0])
	var target: Targets.Target = targets.instances[id]
	target.set_hovered(true)
	target.set_hovered(false)
	_expect(_cx_only(target), "Godot highlight on Alloy owner")
	_highlight_state(id, true, 2.0, true, "hover exit changed volume")
	for bad in [[2, 0.5, 1], [1, 0.5, -1], [1, NAN, 1], [1, 1.0e300, 1]]:
		_expect(not _highlight(generation, id, bad[0], bad[1], bad[2]).is_empty(), "invalid setter " + str(bad))
	_highlight_state(id, true, 2.0, true, "invalid setter mutated state")
	# The original setter stores the two flags independently.
	_expect(_highlight(generation, id, 0, -3.5, 1).is_empty(), "disable highlight")
	_highlight_state(id, false, 3.5, true, "disabled")
	_expect(_highlight(generation, id, 1, 1.25, 0).is_empty(), "full height highlight")
	_highlight_state(id, true, 1.25, false, "full height")
	# The first interaction bit gates highlighting. A normal non-trap
	# update also replaces hasTransition and withdraws the whole owner.
	var gated := raised.duplicate(true)
	gated.replicated.interactionFlags = [false]
	_expect(targets.receive([gated], [], true), "interaction gate update")
	_highlight_state(id, false, 0.0, false, "ineligible highlight")
	var withdrawn := gated.duplicate(true)
	if generation == 93:
		withdrawn = _exits.dense_a.withdrawn
	else:
		withdrawn.replicated.hasTransition = false
	_expect(targets.receive([withdrawn], [], true) and not picks.entities.has(id), "transition flag withdrawn")
	_expect(not _highlight(generation, id, 1, -2.0, 1).is_empty(), "setter after withdrawal")
	_empty_triggers("setter reactivated withdrawn trigger")
	_expect(targets.receive([row], [], true), "restore installed transition")
	_highlight_state(id, true, 0.0, true, "restored installed height")

func _creation_updates(targets: Targets, picks: Registry, row: Dictionary, generation: int) -> void:
	var id := int(row.id)
	var owner: Targets.Target = targets.instances[id]
	_expect(not targets.receive([row], [], true) and targets.instances.get(id) == owner, "repeat replaced owner")
	_highlight_updates(targets, picks, row, generation)
	var moved := _shifted(row)
	if not _expect(targets.receive([moved], [], true) and picks.entities.has(id)
			and picks.native_owners.get(id) == targets.instances[id], "live replacement lost owner"): return
	_registered(id, "live replacement", Vector3(3,0,0.25))
	var entity: Dictionary = picks.entities[id]
	var point := targets.walk_point(generation, id, entity, WALK_PLAYER, Vector3(50,20,1))
	_expect(point == [51.5,20.0,0.25], "moved exit lost raw walk height " + str(point))
	_expect(targets.receive([], [id], true) and not picks.entities.has(id), "live removal")
	_expect(targets.walk_point(generation, id, entity, WALK_PLAYER, Vector3(50,20,1)).is_empty(),
			"removed exit returned a walk point")
	if not _empty_triggers("live removal"): return
	_expect(not _remove_trigger(generation, id).is_empty(), "second release accepted")
	if not _empty_triggers("duplicate removal"): return
	var geometry := Targets.Surface.world_geometry(row)
	var bad: PackedVector3Array = geometry.vertices.duplicate()
	bad[1] = Vector3(NAN,19,0.05)
	_expect(not _create(generation, id, bad, geometry.indices).is_empty(), "nonfinite point accepted")
	for indices in [PackedInt32Array(), PackedInt32Array([0,1,2,0]), PackedInt32Array([0,1,2,0,2,4]),
			PackedInt32Array([0,1,-1])]:
		_expect(not _create(generation, id, geometry.vertices, indices).is_empty(), "bad indices accepted " + str(indices))
	if not _empty_triggers("partial invalid admission"): return
	_expect(not targets.receive([row.merged({"areaId":-1}, true)], [], true), "foreign trigger accepted")
	_expect(targets.receive([row], [], true), "re-entry failed")
	_highlight_state(id, true, 0.0, true, "re-entry")
	var trap := row.duplicate(true)
	trap.replicated.isTrap = true
	_expect(targets.receive([trap], [], true) and not picks.entities.has(id), "ineligible owner retained")
	_expect(not _highlight(generation, id, 1, 4.0, 1).is_empty(), "trap accepted transition highlight")
	_empty_triggers("ineligible owner")
	_expect(targets.receive([row]) and targets.receive([]), "full snapshot removal")
	_empty_triggers("full snapshot removal")
	_expect(targets.receive([row]), "final re-entry")
	if not _highlight_state(id, true, 0.0, true, "final re-entry"): return
	if generation == 91:
		# Scene disposal owns this last prism. A subsequent A visit uses
		# the same real object ID and rejects the first A's generation.
		targets.unbind_alloy(generation)
		if _registered(id, "live at scene revoke"): _scene_revokes += 1
	else:
		targets.close()
		_expect(not picks.entities.has(id), "close retained travel target")
		_empty_triggers("explicit close")

func _params(generation: int, id: int, r: float, g: float, b: float, alpha: float) -> String:
	return ClassDB.class_call_static(Output.BACKEND, &"trigger_params", generation, id, r, g, b, alpha)

func _colour(id: int, expected: Color, label: String, active := true, half := true) -> bool:
	if not _registered(id, label): return false
	var entry: Dictionary = _trigger_stats().transitionSource.entries[0]
	return _expect(entry.active == active and entry.half == half and Color(entry.r, entry.g, entry.b, entry.alpha) == expected,
			label + " expected " + str(expected) + " received " + str(entry))

func _check_raw_params(generation: int, id: int) -> bool:
	var other := int(_receipts.dense_b.id) if id == int(_receipts.dense_a.id) else int(_receipts.dense_a.id)
	var stale := generation - 2 if generation == 93 else generation - 1
	var error := _params(generation, id, 0.375, 0.625, 0.875, 0.125)
	if not _expect(error.is_empty(), "raw trigger colour " + error): return false
	var raw := Color(0.375, 0.625, 0.875, 0.125)
	if not _colour(id, raw, "raw RGBA"): return false
	_expect(not _params(stale, id, 1, 0, 0, 0).is_empty(), "stale generation changed colour")
	_expect(not _params(generation, other, 1, 0, 0, 0).is_empty(), "foreign trigger changed colour")
	_expect(not _params(generation, id, 0, NAN, 0, 0.25).is_empty(), "nonfinite colour accepted")
	_expect(not _params(generation, id, 0, 0, 1, 1.0e300).is_empty(), "out-of-range alpha accepted")
	if not _colour(id, raw, "rejected colour mutation"): return false
	error = _params(generation, id, 0, 0, 1, 0)
	return _expect(error.is_empty(), "restore unhovered colour " + error)

func _trigger_camera() -> bool:
	var error: String = ClassDB.class_call_static(Output.BACKEND, &"camera", _cx_generation,
			50.0, 20.0, 16.0, 1.0, 0.0, 0.0, 0.0, 45.0, 0)
	return _expect(error.is_empty(), "transition view " + error)

func _trigger_view(label: String, lit: bool) -> bool:
	var before: Dictionary = _trigger_stats().transitionSource
	if not _trigger_camera(): return false
	var error: String = ClassDB.class_call_static(Output.BACKEND, &"check_environment_frame", _cx_generation)
	if not _expect(error.is_empty(), label + " trigger submission " + error): return false
	var state := _trigger_stats()
	var after: Dictionary = state.transitionSource
	var enrolled := int(after.enrolled) - int(before.enrolled)
	var drawn := int(after.drawn) - int(before.drawn)
	print("DensePerf trigger view ", _cx_generation, " ", label, " enrolled=", enrolled, " drawn=", drawn)
	if not _expect(state.generation == _cx_generation and state.presents == 0 and state.faults == 0
			and enrolled == int(lit) and drawn == int(lit), label + " native highlight pass " + str(after)): return false
	if lit: _lit_views += 1
	else: _unlit_views += 1
	return true

func _cx_only(target: Targets.Target) -> bool:
	return "meshes" not in target and "highlight" not in target and "pick_surfaces" not in target \
			and "alloy" not in target and not target.has_method("configure_highlight") \
			and not target.has_method("set_highlight_style") and target.get_child_count() == 0

func _no_pick_proxy(targets: Targets, picks: Registry, id: int) -> void:
	var target: Targets.Target = targets.instances[id]
	_expect(_cx_only(target) and picks.native_owners.get(id) == target and target.pending_geometry.is_empty()
			and not target.has_meta("native_pick_bounds") and not target.has_meta("native_pick_shape")
			and not target.has_meta("native_pick_geometry") and not target.has_meta("collision_body"),
			"retained transition selection geometry " + str(id))
	_expect("native_bodies" not in picks and not picks.parts.has(id) and not picks.entity_nodes.has(id)
			and not picks.native_bounds.has(id) and not picks.bounds.has(id)
			and picks.stats.target_colliders == 0 and picks.stats.native_shape_builds == 0,
			"Godot transition selection bindings " + str(id))
	for branch in [picks, targets]:
		_expect(branch.find_children("*", "CollisionObject3D", true, false).is_empty()
				and branch.find_children("*", "CollisionShape3D", true, false).is_empty(),
				"Godot transition physics " + str(id))

func _travel_actions(targets: Targets, picks: Registry, id: int, present: bool) -> void:
	var box: Variant = picks.trigger_bounds(id)
	if not present:
		_expect(box == null and id not in picks.eligible_ids()
				and not picks.native_owners.has(id), "withdrawn transition remained selectable")
		return
	_expect(box is AABB and box.position.is_equal_approx(Vector3(48,0.05,-21))
			and box.end.is_equal_approx(Vector3(52,0.05,-19)), "CX transition bounds " + str(box))
	_expect(id in picks.eligible_ids() and picks.native_owners.get(id) == targets.instances[id]
			and picks.entities[id].id == id and targets.instances[id].bound_generation(id) == _cx_generation,
			"CX travel owner " + str(id))
	_expect(picks.label_position(id).is_equal_approx(Vector3(50,0.3,-20)) and not picks.has_method("nameplate_position"),
			"transition bounds without a parallel nameplate projection")
	_no_pick_proxy(targets,picks,id)

func _trigger_cast(ray: PackedVector3Array, ids: Array, expected: int, label: String,
		height := 0.05, mask := 1 << 30) -> void:
	var result := [Vector3.INF,-2]
	var reply: String = ClassDB.class_call_static(Output.BACKEND, &"pick_world", _cx_generation,
			mask, ray[0], ray[1], ids, result)
	var detail := "CX transition " + label + " " + reply + " " + str(result)
	if expected < 0:
		_expect(reply == "miss" and result == [Vector3.INF,-2], detail)
	else:
		_expect(reply.is_empty() and result[1] == expected
				and result[0].is_equal_approx(Vector3(ray[0].x,ray[0].y,height)), detail)

func _travel_pick(picks: Registry, ray: PackedVector3Array, excluded: int, expected: int,
		label: String, height := 0.05) -> void:
	var hit := picks.pick_from_segment(ray, excluded)
	var detail := "travel pick " + label + " " + str(hit)
	if expected < 0:
		_expect(not picks.alloy_ground_pending and hit.is_empty(), detail)
	else:
		_expect(not picks.alloy_ground_pending and hit.get("id") == expected
				and hit.position.is_equal_approx(Vector3(ray[0].x,height,-ray[0].y))
				and is_same(hit.entity, picks.entities[expected]), detail)

func _transition_picks(targets: Targets, picks: Registry, row: Dictionary, ray: PackedVector3Array) -> void:
	var id := int(row.id)
	_travel_actions(targets,picks,id,true)
	var reverse := PackedVector3Array([ray[1], ray[0]])
	var edge := PackedVector3Array([Vector3(48,20.25,1),Vector3(48,20.25,0.025)])
	var outside := PackedVector3Array([Vector3(47.99,20.25,1),Vector3(47.99,20.25,0.025)])
	var short_ray := PackedVector3Array([ray[0],Vector3(ray[0].x,ray[0].y,0.1)])
	for segment in [ray,reverse,edge]:
		_trigger_cast(segment,[id],id,str(segment))
		_travel_pick(picks,segment,-1,id,str(segment))
	for segment in [outside,short_ray,PackedVector3Array([ray[0],ray[0]])]:
		_trigger_cast(segment,[id],-1,str(segment))
		_travel_pick(picks,segment,-1,-1,str(segment))
	_trigger_cast(ray,[],-1,"no eligible owners")
	_trigger_cast(ray,[0xffffffff],-1,"unknown owner")
	_trigger_cast(ray,[id],-1,"trigger bit off",0.05,0)
	_travel_pick(picks,ray,id,-1,"sole owner excluded")
	var unchanged := [Vector3.INF,-2]
	var stale := 91 if _cx_generation == 93 else _cx_generation - 1
	var reply: String = ClassDB.class_call_static(Output.BACKEND, &"pick_world", stale,
			1 << 30, ray[0], ray[1], [id], unchanged)
	_expect(reply not in ["","miss","view_pending"] and unchanged == [Vector3.INF,-2], "stale transition pick")

	# Stack another copy of the received outline above the original. Filtering
	# after intersection would hide the farther eligible transition in either direction.
	var nearer := row.duplicate(true)
	var other := id + 0x10000
	nearer.id = other
	for point in nearer.replicated.vertices: point[2] += 0.5
	if not _expect(targets.receive([nearer],[],true) and targets.instances.has(other)
			and _trigger_stats().transitionCount == 2, "overlapping transition admission"): return
	_no_pick_proxy(targets,picks,other)
	_trigger_cast(ray,[id,other],other,"nearest",0.55)
	_trigger_cast(ray,[id],id,"nearer excluded")
	_trigger_cast(reverse,[other,id],id,"reverse nearest")
	_trigger_cast(reverse,[other],other,"reverse nearer excluded",0.55)
	_trigger_cast(ray,[],-1,"both excluded")
	_travel_pick(picks,ray,-1,other,"nearest",0.55)
	_travel_pick(picks,ray,other,id,"nearer excluded")
	_travel_pick(picks,reverse,-1,id,"reverse nearest")
	_travel_pick(picks,reverse,id,other,"reverse nearer excluded",0.55)
	var owner: Targets.Target = targets.instances[other]
	var original: Dictionary = picks.entities[other]
	var raised_walk := targets.walk_point(_cx_generation, other, original, WALK_PLAYER, Vector3(47,20,1))
	_expect(raised_walk == [48.5,20.0,0.5], "overlapping exit lost raw walk height " + str(raised_walk))
	var blocked := original.merged({"eligible":false,"tab_only":true},true)
	_expect(picks.register_native(other,blocked,owner) and not picks._owner_pickable(other), "disable nearer travel")
	_expect(targets.walk_point(_cx_generation, other, blocked, WALK_PLAYER, Vector3(47,20,1)).is_empty(),
			"ineligible owner returned a walk point")
	_travel_pick(picks,ray,-1,id,"ineligible nearer owner")
	_travel_pick(picks,ray,id,-1,"all ineligible or excluded")
	_expect(picks.register_native(other,original,owner) and picks._owner_pickable(other), "restore nearer travel")
	_travel_pick(picks,ray,-1,other,"eligibility restored",0.55)
	_expect(targets.receive([],[other],true) and not picks.entities.has(other), "overlap withdrawal")
	_trigger_cast(ray,[other],-1,"retired overlap")
	_travel_pick(picks,ray,-1,id,"after overlap withdrawal")
	_pick_visits += 1
	print("DensePerf transition pick visit ",_cx_generation," installed=",id," overlapping=",other)

func _floor_trap(grid: World, area: String, picks: Registry, targets: Targets, exit_row: Dictionary,
		ray: PackedVector3Array) -> bool:
	var id := int(exit_row.id)
	var hostile: Dictionary = _trap_receipts[area].hostile.duplicate(true)
	var friendly: Dictionary = _trap_receipts[area].friendly.duplicate(true)
	if not _expect(hostile.id == id and friendly.id == id, "different wire IDs for the same polygon"): return false
	if not _expect(targets.receive([hostile], [], true) and targets.instances.has(id),
			"disclosed trap did not replace exit"): return false
	var owner: Targets.Target = targets.instances[id]
	if not _expect(owner.bound_generation(id) == -1 and _cx_only(owner)
			and not targets.objects.has(id) and not picks.entities.has(id)
			and grid.trap_presentation.find_children("*", "VisualInstance3D", true, false).is_empty(),
			"trap has a travel owner or Godot volume"): return false
	_travel_actions(targets, picks, id, false)
	if not _trigger_camera(): return false
	_trigger_cast(ray, [], -1, "floor trap excluded")
	_travel_pick(picks, ray, -1, -1, "floor trap excluded")
	if not _colour(id, Color(1,0,0,0.25), "disclosed trap") \
			or not _highlight_state(id, true, absf(hostile.replicated.field40c), true, "trap signed height") \
			or (not _creation_only and not _trigger_view("hostile trap", true)): return false
	_setters.hilite_channel_color_transition.call("#20bf80")
	if not _colour(id, Color(1,0,0,0.25), "exit preference changed a trap"): return false
	_setters.hilite_channel_color_transition.call("")
	var changed := Color.html("#df2060")
	_setters.trap_color_hostile.call("#df2060")
	# Repeating the same disclosure cannot consume a preference change.
	if not _expect(not targets.receive([hostile], [], true) and targets.instances.get(id) == owner,
			"unchanged trap replaced geometry") or not _colour(id, Color(1,0,0,0.25), "unchanged disclosure"): return false
	var custom := Color.html("#80bf20")
	_setters.trap_color_friendly.call("#80bf20")
	targets.receive([friendly], [], true)
	if not _expect(targets.instances.get(id) == owner, "reaction replaced trap geometry") \
			or not _colour(id, Color(custom,0.25), "friendly trap") \
			or (not _creation_only and not _trigger_view("friendly trap", true)): return false
	var hidden := friendly.duplicate(true)
	hidden.replicated.erase("trapPresentation")
	if not _expect(targets.receive([hidden], [], true) and not targets.instances.has(id),
			"undisclosed trap retained") or not _empty_triggers("withdrawn trap") \
			or (not _creation_only and not _trigger_view("no trap", false)): return false
	if not _expect(targets.receive([hostile]), "trap did not reappear") \
			or not _colour(id, Color(changed,0.25), "preference on new disclosure"): return false
	if not _expect(targets.receive([exit_row]) and picks.entities.has(id),
			"trap ID could not become an exit again"): return false
	return _colour(id, Color(0,0,1,0), "exit replaced trap") and (_creation_only or _trigger_view("exit restored", false))

func _sample_trigger_light(grid: World, name: String) -> bool:
	var path := OS.get_environment("NWNANALOG_WINDOW_AREAS")
	if not _expect(FileAccess.file_exists(path), "missing DensePerf ClientArea packets"): return false
	var packets: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var index := grid.generation - 91
	if not _expect(packets.moduleName == "DensePerf.mod" and packets.areas.size() == 3 and index in [0, 1, 2],
			"wrong DensePerf trigger sequence"): return false
	var visit: Dictionary = packets.areas[index]
	var definition: Dictionary = grid.terrain.definition
	if not _expect(visit.generation == index + 1 and visit.name == name and visit.area.resRef == name
			and visit.area.id == grid.area_id and visit.area.tileset == definition.tileset_name
			and visit.area.width == definition.width and visit.area.height == definition.height,
			"ClientArea differs from the disclosed exit area"): return false
	grid.set_meta(&"alloy_area_clock", 18)
	var clock := preload("res://systems/area_environment.gd").new()
	grid.add_child(clock)
	clock.set_process(false)
	clock.configure({}, grid)
	clock.source = {"fields":visit.area.fields}
	var error := preload("res://tools/alloy/tile_pixels_check.gd").sample_area_light(grid, clock, visit.area)
	return _expect(error.is_empty(), "trigger area clock " + error)

func _exercise_trigger(grid: World, area: String, picks: Registry, targets: Targets) -> void:
	var row: Dictionary = _receipts[area]
	var id := int(row.id)
	var geometry := Targets.Surface.world_geometry(row)
	_expect(geometry.vertices.size() == 4 and geometry.indices.size() == 6
			and geometry.vertices[0].is_equal_approx(Vector3(48,19,0.05)), "wrong native trigger vertices")
	var closed := row.duplicate(true)
	closed.replicated.vertices.append(closed.replicated.vertices[0])
	_expect(Targets.Surface.world_geometry(closed) == geometry, "closed trigger outline")
	if not _creation_only and not _bind_receipt(targets, row, grid.generation): return
	if not _walk_points(targets, picks, id): return
	if not _expect(targets.instances.has(id) and _cx_only(targets.instances[id])
			and targets.find_children("*", "VisualInstance3D", true, false).is_empty(), "Godot trigger mesh"): return
	# A preference can already be active at bind, including after rollback.
	if not _colour(id, Color(EARLY_COLOUR,0), "colour at admission"): return
	var prior: Targets.Target = targets.instances[id]
	if not _replace_broken(targets, picks, row, true): return
	# The old target is queued for deletion and may still get a last event.
	prior.set_highlight_color(Color.RED)
	prior.set_hovered(true)
	if not _colour(id, Color(EARLY_COLOUR,0), "withdrawn owner changed new colour"): return
	var current: Targets.Target = targets.instances[id]
	current.set_hovered(true)
	if not _colour(id, Color(EARLY_COLOUR,0.25), "replacement hover"): return
	current.set_hovered(false)
	_setters.hilite_channel_color_transition.call("")
	if not _colour(id, Color(0,0,1,0), "unhovered reset") or not _check_raw_params(grid.generation, id): return
	# End above the walkmesh. The only possible hit is the live exit.
	var travel_ray := PackedVector3Array([Vector3(50.25,20.25,1),Vector3(50.25,20.25,0.025)])
	if _creation_only:
		var pending := [Vector3.INF,-2]
		var status: String = ClassDB.class_call_static(Output.BACKEND, &"pick_world", grid.generation,
				1 << 30, travel_ray[0], travel_ray[1], [id], pending)
		if not _expect(status == "view_pending" and pending == [Vector3.INF,-2]
				and picks.pick_from_segment(travel_ray,-1).is_empty() and picks.alloy_ground_pending,
				"exit pick before the first CX camera " + status): return
		if not _trigger_camera(): return
		_travel_pick(picks,travel_ray,-1,id,"first submitted camera")
		_transition_picks(targets,picks,row,travel_ray)
		if not _floor_trap(grid, area, picks, targets, row, travel_ray): return
		print("DensePerf trap palette confirmed ", grid.generation, " id=", id)
		_creation_updates(targets, picks, row, grid.generation)
		return
	if ClassDB.class_call_static(Output.BACKEND, &"area_clock_version") == 18:
		if not _sample_trigger_light(grid, area): return
	else:
		var lights: String = ClassDB.class_call_static(Output.BACKEND, &"area_lights", grid.generation,
				int(grid.terrain.definition.area.Flags), 0, 0,
				0.35, 0.35, 0.35, 0.65, 0.65, 0.65, 0.65, 0.45, 1.0, 1.0, 1.0, 2.0)
		if not _expect(lights.is_empty(), "installed transition area lights " + lights): return
	await physics_frame
	await physics_frame
	var ray := PackedVector3Array([Vector3(50,20,1), Vector3(50,20,-1)])
	var selected := picks.pick_from_segment(ray, -1)
	_expect(selected.get("id") == id and is_same(selected.get("entity"), picks.entities[id]),
			area + " transition owner not selectable " + str(selected))
	_expect(picks.pick_from_segment(ray, id).get("id", -1) != id, "excluded trigger remained selectable")
	_transition_picks(targets,picks,row,travel_ray)
	var state := _trigger_stats()
	var visuals := targets.find_children("*","VisualInstance3D",true,false).size()
	print("DensePerf trigger ", area," id=",id," CX=",state.transitionCount,
			" source=",state.transitionSource," Godot visuals=",visuals)
	_expect(visuals == 0 and _cx_only(targets.instances[id]), area + " Godot trigger mesh")
	if not _registered(id, area + " missing CX trigger ownership"): return
	# nwmain 0x14086fc08..23 always passes on=1 and half=1 together
	# with the received signed height. Hover changes the alpha separately.
	var entry: Dictionary = state.transitionSource.entries[0]
	_expect(entry.alpha == 0, "unhovered trigger opacity")
	_expect(entry.active and entry.half and entry.height == absf(row.replicated.field40c),
			"missing trigger state at creation")
	if not _colour(id, Color(0,0,1,0), "initial blue"): return
	if not _trigger_view("unhovered", false): return
	var hover := preload("res://systems/native_render/world_hover_presentation.gd").new()
	grid.add_child(hover)
	hover.configure(grid,picks)
	var samples := preload("res://tools/dense_target.gd").exit_hover(targets, selected, hover.select, _trigger_stats)
	if not _expect(samples.size() == 3, "CX exit hover did not reach the native owner"): return
	hover.select({"id":id},false)
	if not _colour(id, Color(0,0,1,0.25), "first hover") or not _trigger_view("hover", true): return
	hover.select({"id":id},false)
	if not _trigger_view("held", true): return
	_expect(targets.find_children("*","VisualInstance3D",true,false).is_empty()
			and _cx_only(targets.instances[id]), "Godot transition hover visual")
	var live: Dictionary = _trigger_stats().transitionSource
	print("DensePerf trigger hover ",area," height=",row.replicated.field40c," CX=",live)
	_expect(hover.surface_hover != null and hover.surface_hover.get_ref() == targets.instances[id], "lost hover input")
	_expect(live.entries.size() == 1 and live.entries[0].id == id and live.entries[0].active
			and live.entries[0].half and live.entries[0].height == absf(row.replicated.field40c),
			area + " missing CX highlight state")
	# Installed non-trap transition, no user colour override. The type 7
	# setter at 0x14086fae3..fb25 sends blue and toggles only its alpha.
	_expect(live.entries.size() == 1 and live.entries[0].r == 0 and live.entries[0].g == 0
			and live.entries[0].b == 1 and live.entries[0].alpha == 0.25,
			area + " missing CX hover colour")
	# Keep the actual hover and positive opacity intact. CX requires both
	# highlight flags independently before enrolling the outline.
	for flags in [[0, 1, "highlight off"], [1, 0, "half off"]]:
		var label: String = flags[2]
		if not _expect(_highlight(grid.generation, id, flags[0], -2.0, flags[1]).is_empty(), label) \
				or not _highlight_state(id, bool(flags[0]), 2.0, bool(flags[1]), label) \
				or not _colour(id, Color(0,0,1,0.25), label, bool(flags[0]), bool(flags[1])) \
				or not _trigger_view(label, false): return
	if not _expect(_highlight(grid.generation, id, 1, row.replicated.field40c, 1).is_empty(), "restore hover flags"): return
	var preference := Color.html("#20bf80")
	_setters.hilite_channel_color_transition.call("#20bf80")
	_setters.hilite_channel_color_transition.call("bad-colour")
	if not _colour(id, Color(preference,0.25), area + " CX transition preference"): return
	if not _expect(targets.instances.get(id) == current and picks.hilite_transition_color() == preference,
			"transition colour edit replaced the exit or accepted an invalid colour"): return
	print("DensePerf trigger preference ", grid.generation, " ", _trigger_stats().transitionSource.entries[0])
	_expect(_cx_only(targets.instances[id]), "Godot preference created a highlight")
	if not _trigger_view("preference", true): return
	_settings.cancel_stock_edit()
	_settings.begin_stock_edit()
	if not _colour(id, Color(0,0,1,0.25), "cleared preference") or not _trigger_view("default", true): return
	hover.select({"id":id},true)
	_expect(hover.surface_hover == null, "blocked hover retained")
	if not _registered(id, "blocked hover"): return
	var blocked: Dictionary = _trigger_stats().transitionSource.entries[0]
	_expect(blocked.active and blocked.half, "hover exit disabled the trigger volume")
	_expect(blocked.alpha == 0, "blocked hover opacity")
	if not _colour(id, Color(0,0,1,0), "blocked") or not _trigger_view("blocked", false): return
	hover.select({"id":id},false)
	_expect(not targets.receive([row],[],true), "repeat changed owner")
	if not _trigger_view("resumed", true): return
	_expect(targets.receive([], [id], true) and not picks.entities.has(id)
			and _trigger_stats().transitionCount == 0, "trigger removal")
	hover.select({"id":id},false)
	_expect(hover.surface_hover == null, "hover survived withdrawal")
	_expect(not _params(grid.generation, id, 1, 0, 0, 0.25).is_empty(), "colour after withdrawal")
	# PresentCamera consumes its pose. Keep the next direct ray on a live view.
	if not _trigger_view("removed", false) or not _trigger_camera(): return
	_expect(picks.pick_from_segment(ray, -1).get("id", -1) != id, "retired trigger remained selectable")
	_trigger_cast(travel_ray,[id],-1,"withdrawn")
	_travel_pick(picks,travel_ray,-1,-1,"withdrawn")
	_travel_actions(targets,picks,id,false)
	_expect(not targets.receive([row.merged({"areaId":-1}, true)],[],true), "foreign area trigger")
	var raised := row.duplicate(true)
	raised.replicated.field40c = -2.0
	_expect(targets.receive([raised],[],true), "trigger re-entry")
	_trigger_cast(travel_ray,[id],id,"re-entry")
	_travel_pick(picks,travel_ray,-1,id,"re-entry")
	_travel_actions(targets,picks,id,true)
	hover.select({"id":id},false)
	_expect(hover.surface_hover != null and hover.surface_hover.get_ref() == targets.instances[id]
			and _cx_only(targets.instances[id]),
			"nonzero trigger recreated a Godot visual")
	if not _registered(id, "raised re-entry"): return
	var trigger: Dictionary = _trigger_stats().transitionSource.entries[0]
	_expect(trigger.id == id and trigger.active and trigger.half and trigger.height == 2.0,
			"reused trigger retained old height")
	if not _colour(id, Color(0,0,1,0.25), "raised") or not _trigger_view("raised", true): return
	hover.clear_surface()
	if not _colour(id, Color(0,0,1,0), "cleared") or not _trigger_view("cleared", false): return
	if not _floor_trap(grid, area, picks, targets, raised, travel_ray): return
	targets.close()
	_expect(not picks.entities.has(id) and _trigger_stats().transitionCount == 0, "trigger close")
	_travel_actions(targets,picks,id,false)
	if _trigger_camera(): _trigger_cast(travel_ray,[id],-1,"closed")

func _run() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var path := ProjectSettings.globalize_path(MODULE).simplify_path()
	_exits = JSON.parse_string(FileAccess.get_file_as_string("res://../.cache/alloy-host/transition_inputs.json"))
	_receipts = {"dense_a":_exits.dense_a.initial, "dense_b":_exits.dense_b.initial}
	_trap_receipts = JSON.parse_string(FileAccess.get_file_as_string("res://../.cache/alloy-host/trap_inputs.json"))
	if _expect(DisplayServer.get_name()=="headless" and _catalog.mount_install(install)
			and _catalog.mount_erf(path,4000000), "mount DensePerf " + _catalog.failure) and _start_cx():
		_catalog.build_resource_index()
		var pool := PhysicalPool.new()
		pool.cooperative_templates = true
		var generation := 90
		for area in ["dense_a", "dense_b", "dense_a"]:
			generation += 1
			if generation == 93:
				# The same server ID now arrives with the decoded numeric update bit.
				_receipts[area] = _exits[area].restored
			var grid := World.new()
			grid.pool = pool
			grid.owns_pool = false
			grid.area_id = int(_receipts[area].areaId)
			grid.generation = generation
			grid.set_meta(&"alloy_world_output",true)
			root.add_child(grid)
			grid.set_process(false)
			grid.child_entered_tree.connect(_watch_terrain)
			var picks := Registry.new()
			grid.add_child(picks)
			grid.trap_presentation = preload("res://systems/native_render/trap_presentation.gd").new()
			grid.add_child(grid.trap_presentation)
			grid.trap_presentation.configure(grid,{})
			var targets := Targets.new()
			grid.add_child(targets)
			targets.configure(picks, grid.area_id)
			targets.alloy_failed.connect(func(reason: String): _expect(false, "transition failure " + reason))
			var pending: Dictionary = _trap_receipts[area].hostile
			_expect(targets.receive([pending]) and not picks.entities.has(int(pending.id)), "early trap")
			_expect(targets.receive([]) and targets.instances.is_empty(), "pending trap survived full snapshot")
			_settings = Settings.new()
			grid.add_child(_settings)
			var prefix := "user://exit-%s-%d" % [OS.get_process_id(), generation]
			_settings.setup(prefix + ".cfg", prefix + "-layout.cfg")
			_setters = Actions.register(_settings, Actions.defaults_for(_settings))
			_settings.begin_stock_edit()
			_setters.hilite_channel_color_transition.call("#bf2080")
			picks.configure_live_highlights(_settings.hilite_enabled, _settings.hilite_glow,
					_settings.hilite_colors, _settings.hilite_channel_palette())
			_settings.hilite_channel_colors_changed.connect(picks.apply_hilite_channel_colors)
			_settings.trap_color_changed.connect(grid.trap_presentation.set_color)
			_early_receipt(targets, picks, _receipts[area])
			_expect("native_bodies" not in picks and picks.parts.is_empty() and picks.entity_nodes.is_empty()
					and picks.pointer_segment(null, Vector2.ZERO).is_empty() and picks.pick(null, Vector2.ZERO).is_empty(),
					"pick proxy or camera segment before pointer binding")
			picks.bind_alloy_pointer(Callable())
			var result := await WindowTerrain.prepare(self,grid,_catalog,area)
			if _expect(result.is_empty() and grid.ready_for_admission(), area + " admission " + result):
				var ready := _creation_grid(grid.terrain, targets, _receipts[area], generation) if _creation_only \
						else _seal_cx(grid.terrain,grid.surface,generation,true,Vector3(50,50,120))
				if ready:
					picks.register_walkmesh(grid.surface)
					await _exercise_trigger(grid,area,picks,targets)
			if not targets.closed and not (_creation_only and generation == 91 and _scene_revokes == 1):
				targets.close()
			_retire_cx()
			_empty_triggers("trigger survived scene")
			_expect(not _remove_trigger(generation, int(_receipts[area].id)).is_empty(), "retired release")
			_expect(not _highlight(generation, int(_receipts[area].id), 1, -2.0, 1).is_empty(), "retired setter")
			_expect(not _params(generation, int(_receipts[area].id), 1, 0, 0, 0.25).is_empty(), "retired colour")
			targets.close()
			_expect(not picks.entities.has(int(_receipts[area].id)), "travel target survived scene")
			_settings.cancel_stock_edit()
			_setters.clear()
			grid.close()
			grid.free()
		_expect(_bound_visits == 3 and (not _creation_only or _scene_revokes == 1), "incomplete trigger visits")
		_expect(_pick_visits == 3, "incomplete native transition pick visits")
		if not _creation_only:
			_expect(_lit_views == 24 and _unlit_views == 24, "incomplete native transition submissions")
		pool.clear()
		_shutdown_cx()
	for reason in _failures: push_error(reason)
	if _failures.is_empty():
		print("DensePerf trigger creation verified (creation-only)" if _creation_only else "DensePerf trigger creation verified")
	quit(0 if _failures.is_empty() else 1)
