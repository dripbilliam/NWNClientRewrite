extends "res://tools/alloy/pose_pixels_check.gd"

# Use the real area, catalog, appearance stream and CX database. No frame or
# Godot pick body is needed to test the scene's object selection.
const SHIELD := 781
const HELMET := 782
const BOW := 783
const ARMOR := 784
const MASK := ~(1 << 30)
var _view: Camera3D

func _load_population() -> bool:
	_world.catalog = _catalog
	return true

func _ready_actor(id: int, source: Dictionary, instance: Node3D) -> void:
	var eligible := Interaction.eligible(source, AREA_ID)
	_registry.register_native(id, {"id":id, "type":source.objectType, "eligible":eligible}, instance)
	_check(eligible and _registry.native_owners.get(id) == instance and "native_bodies" not in _registry
		and _registry.native_bounds.has(id) and _registry.native_bounds[id].size.length_squared() > 0.0
		and _registry.label_position(id).is_finite(), "missing UI bounds or Godot body for " + str(id))

func _loose(id: int, item: Dictionary, x: float) -> Dictionary:
	return {"id":id, "areaId":AREA_ID, "objectType":6, "nativeLifetime":id, "clientKnownLifetime":id,
		"item":item, "replicated":{"position":[x,5.0,1.0], "orientation":[0,1,0], "animation":0}}

# An item class can supply just one default model for its three parts.
class SharedDefaultStream extends "res://systems/native_render/creature_stream.gd":
	func build_plans() -> void:
		tables = tables.duplicate()
		var rows: Array = tables.baseitems.orderedRows.duplicate()
		rows[49] = {"ModelType":"2", "ItemClass":"no_parts", "DefaultModel":"it_potion_000"}
		tables.baseitems = {"orderedRows":rows}
		super.build_plans()

func _install(rows: Array, stream := Creatures.new()) -> bool:
	_world.receive_delta(rows, [], WIZARD_ID)
	# This fixture has a native grid, with no gameplay terrain readiness
	# gate. Submit the same keyed batch used by creature_gameplay_check.
	var keys := {}
	for row in rows: keys[row.id] = _world.desired[row.id].key
	stream.publication_keys = keys
	stream.admission_parent = _world
	stream.entry_publication_allowed = _world.can_publish_entry_object
	_world.add_child(stream)
	stream.configure(_catalog, _world.pool, rows, AREA_ID, "", WIZARD_ID)
	_world.batches.append({"owner":stream, "actors":true, "keys":keys})
	var limit := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < limit:
		_world._profile_process(0.0)
		if not _world.stats.errors.is_empty() or not _world.failed_objects.is_empty(): break
		if _world.batches.is_empty() and rows.all(func(row):
			return _world.instances.has(row.id) and _world.installed.get(row.id) == _world.desired[row.id].key):
			for row in rows:
				var owner: Actor = _world.instances[row.id]
				owner.rigs.set_process(false)
				owner.rigs._update(0.0)
			return not _failed
		await process_frame
	return _check(false, "item stream " + str([_world.installed.keys(), _world.failed_objects, _world.stats.errors]))

func _sync_items(count: int, pieces: int) -> bool:
	if not _check(_presenter._sync_actors(_world, 0.0), "native items " + _presenter._fault): return false
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	return _check(stats.items == count and stats.itemPieces == pieces and stats.actors == 1
		and _presenter.actor_count() == 1 and _world.motion.objects.keys() == [WIZARD_ID]
		and stats.presents == 0, "unexpected creature or item owners " + str([stats.actors, stats.items, stats.itemPieces]))

func _item_models(id: int, names: Array, colored: bool) -> bool:
	var actor: Actor = _world.instances[id]
	var models: Array = _world.alloy_creature_models.get(id, [])
	if not _check(_presenter.owns_actor(id, actor) and _world.alloy_placement_current(id, actor)
			and "alloy_object_references" not in actor and "use_skeleton" not in actor and not actor.alloy_pose_pending
			and actor.actor_alpha != null and "endpoints" not in actor.actor_alpha and not actor.actor_alpha.has_method("enroll")
			and models.size() == names.size(), "item owner " + str(id)): return false
	for i in models.size():
		var part: Dictionary = models[i]
		if not _check((part.model == names[i] if id != ARMOR else part.model in ["gi_armor01","gi_armor02","gi_armor03","gi_armor04"])
				and part.parent_model == (-1 if i == 0 else 0) and part.anchor == ("" if i == 0 else "root")
				and not part.follow and not part.get("graft", false) and part.has("plt_rows") == colored,
				"item model or attachment " + str(part)): return false
	for mesh: MeshInstance3D in actor.meshes:
		if not _check(mesh.mesh == null and mesh.material_override == null and mesh.layers == 0
				and not mesh.has_meta("native_pick_shape") and not mesh.has_meta("collision_body"), "Godot item geometry"): return false
	return true

func _item_pick(ids: Array, at: Vector3, expected: int) -> bool:
	var result := [Vector3.INF, -2]
	var start := at + Vector3(0,0,2)
	var end := at - Vector3(0,0,2)
	var error: String = ClassDB.class_call_static(BACKEND, &"pick_world", GENERATION, MASK, start, end, ids, result)
	return _check(error.is_empty() and result[1] == expected and result[0].is_finite(),
		"item pick %s expected %d, got %s %s" % [at,expected,error,result])

func _sequence() -> void:
	if not _open_pose(): return
	_view = Camera3D.new()
	root.add_child(_view)
	_presenter.bind_camera(_view, _registry, _world)
	var wizard := _creature(WIZARD_ID)
	var shield := _loose(SHIELD, {"baseItem":14, "parts":[11]}, 2.0)
	var helmet := _loose(HELMET, {"baseItem":17, "parts":[6], "colors":[10,20,30,40,50,60]}, 8.0)
	var bow := _loose(BOW, {"baseItem":8, "parts":[11,11,11]}, 11.0)
	var armor := _loose(ARMOR, wizard.appearance.equipment[0].item.duplicate(true), 15.0)
	helmet.replicated.item = helmet.item
	helmet.erase("item")
	if not await _install([wizard, shield, helmet, bow, armor]) or not _sync_items(4,6): return
	if not _item_models(SHIELD, ["ashsw_011"], false) or not _item_models(HELMET, ["helm_006"], true): return
	if not _item_models(BOW, ["wbwln_b_011","wbwln_m_011","wbwln_t_011"], false) or not _item_models(ARMOR, ["gi_armor"], true): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"camera", GENERATION, 10.0,5.0,17.0, 1.0,0.0,0.0,0.0,60.0,0)): return
	var ids := [SHIELD, HELMET, BOW, ARMOR]
	# The shield is offset from its pivot. Its authored plate spans
	# x=1.885..1.931, so the vertical ray at x=2 must miss the object.
	if not _item_pick(ids, Vector3(1.91,5,1), SHIELD) or not _item_pick(ids, Vector3(2,5,1), -1): return
	for row in [helmet, bow, armor]:
		var at := Vector3(row.replicated.position[0],5,1)
		if not _item_pick(ids, at, row.id) or not _item_pick([], at, -1): return
	# The middle limb and the tip belong to the same network item.
	if not _item_pick(ids, Vector3(11,5.45,1), BOW) or not _item_pick(ids, Vector3(11,5.82,1), BOW): return
	var previous: Actor = _world.instances[BOW]
	var moved := bow.duplicate(true)
	moved.replicated.position = [11,7,1]
	moved.replicated.orientation = [1,0,0]
	_world.receive_delta([moved], [], WIZARD_ID)
	if not _check(previous == _world.instances[BOW] and previous.alloy_pose_pending, "item move replaced the owner"): return
	# Moving the gameplay node cannot author the CX placement.
	previous.position = Vector3.ZERO
	if not _sync_items(4,6) or not _item_pick(ids, Vector3(11,5,1), -1) or not _item_pick(ids, Vector3(11,7,1), BOW): return
	var equipped := moved.duplicate(true)
	equipped.equipped = true
	var carried := shield.duplicate(true)
	carried.inventoryLocation = {"channel":"inventory"}
	_world.receive_delta([equipped, carried], [HELMET, ARMOR], WIZARD_ID)
	if not _sync_items(0,0) or not _item_pick(ids, Vector3(11,7,1), -1): return
	for id in ids:
		if not _check(not _world.instances.has(id) and not _registry.native_owners.has(id)
				and not _world.alloy_creature_models.has(id), "retained loose item " + str(id)): return
	var sword := _loose(BOW, wizard.appearance.equipment[1].item.duplicate(true), 17.0)
	sword.nativeLifetime += 1000
	sword.clientKnownLifetime += 1000
	if not await _install([sword]) or not _sync_items(1,3): return
	if not _item_models(BOW, ["wswls_b_011","wswls_m_011","wswls_t_011"], false): return
	# Grip, guard and blade. The wearer already has these three models.
	for y in [5.0, 5.1, 5.5]:
		_item_pick([BOW], Vector3(17,y,1), BOW)
	if _failed or not _item_pick(ids, Vector3(11,7,1), -1): return
	var shared := _loose(SHIELD, {"baseItem":49, "parts":[33,11,11]}, 3.0)
	shared.nativeLifetime += 1000
	shared.clientKnownLifetime += 1000
	if not await _install([shared], SharedDefaultStream.new()) or not _sync_items(2,4): return
	if not _item_models(SHIELD, ["it_potion_000"], false): return
	_world.receive_delta([], [SHIELD], WIZARD_ID)
	if not _sync_items(1,3): return
	# A second lifetime of the same creature also reuses hit-grid slots.
	# Its accepted runs are admitted after the scene step.
	var replacement := _creature(WIZARD_ID)
	replacement.nativeLifetime = SECOND_LIFETIME
	replacement.clientKnownLifetime = SECOND_LIFETIME
	replacement.replicated.position = [8,5,0]
	if not await _install([replacement]) or not _sync_items(1,3): return
	if not _item_pick([WIZARD_ID], Vector3(8,5,1), WIZARD_ID): return
	if not _item_pick([WIZARD_ID], Vector3(5,5,1), -1): return
	_samples += 1

func _pose_removed() -> void:
	if is_instance_valid(_view): _view.free()
	if _presenter == null: return
	if not _failed: _check(_samples == 1 and _presenter._actors.is_empty(), "incomplete loose item check")
	_presenter.retire(_world)
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.generation == -1 and stats.get("items") == 0 and stats.get("itemPieces") == 0 and stats.actors == 0
		and stats.modelRetirement.remaining == 0 and stats.textureReferences == 0 and stats.presents == 0,
		"loose item retirement")
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print("Alloy installed loose item picks verified")
