extends SceneTree

# Exercise the real network world, asynchronous stream, disclosure signals
# and presenter admission before native placement. No device or area is opened.
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Presenter := preload("res://tools/alloy/live_world.gd")
const Registry := preload("res://systems/native_render/door_entity_registry.gd")
const Alpha := preload("res://systems/native_render/visibility/alpha_program.gd")
const Objects := preload("res://systems/native_render/object_stream.gd")
const Creatures := preload("res://systems/native_render/creature_stream.gd")
const Door := preload("res://systems/native_render/door_instance.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const SOURCE := preload("res://tools/alloy/actor_install_inputs_test.gd").SOURCE
const OBJECT_ID := 745
const AREA_ID := 37
var _failed := false
var _catalog := Catalog.new()

func _check(value: bool, reason: String) -> bool:
	if not value:
		push_error("Alloy object identity failed — " + reason)
		_failed = true
	return value

func _initialize() -> void:
	var entries := {}
	var table := "2DA V2.0\n\n ModelName VisibleModel\n0 auditfirst 1\n1 **** 0\n2 auditsecond 1\n"
	for name in ["genericdoors", "doortypes", "placeables"]:
		entries[name+":2017"] = {"identity":name, "bytes":table.to_ascii_buffer()}
	for name in ["auditfirst", "auditsecond"]:
		var model := SOURCE.replace("auditactor", name).replace("CHARACTER", "DOOR")
		entries[name+":2002"] = {"identity":name, "bytes":model.to_ascii_buffer()}
	for name in Creatures.ACTOR_RULE_TABLES:
		var data := " RACE MODELTYPE\n0 auditactor F\n" if name == "appearance" else " Label\n0 unused\n"
		entries[name+":2017"] = {"identity":name, "bytes":("2DA V2.0\n\n" + data).to_ascii_buffer()}
	entries["auditactor:2002"] = {"identity":"actor", "bytes":SOURCE.to_ascii_buffer()}
	entries["auditpaint:3"] = {"identity":"paint", "bytes":PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])}
	_catalog.install_development_entries(entries)
	call_deferred("_run")

func _door(model: int, lifetime: int, disclosure: int) -> Dictionary:
	return {"id":OBJECT_ID, "objectType":10, "areaId":AREA_ID,
		"nativeLifetime":lifetime, "clientKnownLifetime":disclosure,
		"replicated":{"position":[2,4,1], "genericType":model, "doorOpenState":0}}

func _world(generation: int, presenter: Presenter) -> World:
	var world := World.new()
	world.area_id = AREA_ID
	world.generation = generation
	world.set_meta(&"alloy_world_output", true)
	world.pool.picking = true
	root.add_child(world)
	# Leave worker streams enabled. Step the world's adoption boundary
	# explicitly so an incoming replacement can precede a ready completion.
	world.set_process(false)
	presenter._generation = generation
	presenter._owner_id = world.get_instance_id()
	world.instance_ready.connect(presenter._object_changed)
	world.instance_state_changed.connect(presenter._object_changed)
	world.instance_removed.connect(presenter._object_removed)
	return world

func _prepare(world: World, row: Dictionary):
	world.receive_delta([row], [], -1)
	var actors: bool = row.objectType == 5
	var stream = Creatures.new() if actors else Objects.new()
	var keys := {OBJECT_ID:world.desired[OBJECT_ID].key}
	stream.publication_keys = keys
	stream.admission_parent = world
	stream.entry_publication_allowed = world.can_publish_entry_object if actors else world.can_publish_entry_object.bind(-1)
	world.add_child(stream)
	stream.configure(_catalog, world.pool, [row], AREA_ID, "")
	world.batches.append({"owner":stream,"actors":actors,"keys":keys})
	var deadline := Time.get_ticks_msec() + 15000
	while not stream.done and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(stream.done and stream.stats.errors.is_empty(), "preparation " + str(stream.stats.errors))
	return stream

func _adopt(world: World) -> void:
	for frame in 20:
		world._profile_process(0.0)
		if world.batches.is_empty(): break
		await process_frame
	_check(world.batches.is_empty() and world.stats.errors.is_empty(), "adoption " + str(world.stats.errors))

func _admitted(world: World, presenter: Presenter) -> bool:
	return presenter._admitted(world, OBJECT_ID, world.instances.get(OBJECT_ID))

func _proxy_visibility(world: World, presenter: Presenter, label: String) -> void:
	var proxy: Node3D = world.instances[OBJECT_ID]
	var registry := Registry.new()
	root.add_child(registry)
	var camera := Camera3D.new()
	registry.add_child(camera)
	presenter.bind_camera(camera, registry, world)
	var kind: int = world.desired[OBJECT_ID].object.objectType
	registry.register_native(OBJECT_ID, {"id":OBJECT_ID,"type":kind,"eligible":true}, proxy)
	if not _check(registry.alloy_pointer_bound and registry._owner_pickable(OBJECT_ID)
			and registry.native_owners.get(OBJECT_ID) == proxy and registry.native_bounds.has(OBJECT_ID)
			and registry.native_bodies.has(OBJECT_ID) and registry.native_bodies[OBJECT_ID].is_empty()
			and registry.stats.target_colliders == 0 and registry.stats.native_shape_builds == 0,
			label + " selection registration or duplicate Godot colliders"):
		registry.forget_entity(OBJECT_ID)
		registry.free()
		return
	if kind == 9:
		_check(proxy.meshes.is_empty() and not proxy.pick_surfaces.is_empty(), label + " static CPU surfaces")
	else:
		_check(not proxy.meshes.is_empty() and proxy.meshes[0].mesh == null, label + " door pick anchor")
	var alpha_field := &"renderer_alpha" if kind == 9 else &"actor_alpha"
	var previous: Variant = proxy.get(alpha_field)
	var enrolled: int = previous.endpoints.size() if previous != null else 0
	await physics_frame
	var bounds: AABB = registry.native_bounds[OBJECT_ID]
	var anchor := registry.label_position(OBJECT_ID)
	_check(bounds.size.length_squared() > 0.0 and anchor.is_finite() and OBJECT_ID in registry.eligible_ids()
		and registry.bounds[OBJECT_ID].is_equal_approx(proxy.global_transform * bounds), label + " UI bounds")
	# This fixture stops before native placement. A pointer must not fall
	# through to a Godot ray while the CX world has not been presented.
	_check(registry.pick(camera, Vector2.ZERO).is_empty(), label + " pick before presentation")
	# UI targeting retains its own eligibility rules. Godot draw visibility
	# alone cannot revoke a server-authorized CX owner, even via a parent.
	for hidden_node: Node3D in [proxy, world]:
		hidden_node.hide()
		var where := "proxy" if hidden_node == proxy else "parent"
		_check(not proxy.is_visible_in_tree() and _admitted(world, presenter), label + " hidden " + where)
		_check(registry.native_owners[OBJECT_ID] == proxy and registry.native_bodies[OBJECT_ID].is_empty()
			and not registry._owner_pickable(OBJECT_ID) and registry.native_bounds[OBJECT_ID] == bounds,
			label + " independent gameplay eligibility " + where)
		hidden_node.show()
		_check(_admitted(world, presenter) and registry._owner_pickable(OBJECT_ID)
			and registry.label_position(OBJECT_ID).is_equal_approx(anchor), label + " restored eligibility " + where)
	if proxy.has_method("set_renderer_disclosure_opacity"):
		_check(proxy.set_renderer_disclosure_opacity(0.0) and not _admitted(world, presenter),
			label + " zero disclosure")
		_check(proxy.set_renderer_disclosure_opacity(0.5) and _admitted(world, presenter),
			label + " partial disclosure")
		_check(proxy.set_renderer_disclosure_opacity(1.0), label + " restore disclosure")
	# A scene fade and a gameplay draw-disable command are independent.
	# Restoring the fade must never reopen a disabled model.
	_check(proxy.set_renderer_visibility_fade_word(Alpha.word(0.0)) and not _admitted(world, presenter),
		label + " zero visibility word")
	_check(proxy.set_renderer_visibility_fade_word(Alpha.word(0.5)) and _admitted(world, presenter),
		label + " partial visibility word")
	_check(proxy.set_presentation_draw_enabled(false) and not _admitted(world, presenter),
		label + " explicit draw disable")
	_check(proxy.set_renderer_visibility_fade_word(Alpha.ONE_WORD) and not _admitted(world, presenter),
		label + " fade restored through draw disable")
	_check(proxy.set_presentation_draw_enabled(true) and _admitted(world, presenter)
		and registry.native_owners[OBJECT_ID] == proxy and registry._owner_pickable(OBJECT_ID)
		and OBJECT_ID in registry.eligible_ids() and registry.native_bodies[OBJECT_ID].is_empty()
		and registry.stats.target_colliders == 0 and registry.label_position(OBJECT_ID).is_equal_approx(anchor),
		label + " restored visibility and selection")
	var alpha_owner: Variant = proxy.get(alpha_field)
	_check(alpha_owner != null and alpha_owner.models.has(0) and (previous == null or previous == alpha_owner)
		and alpha_owner.endpoints.size() == enrolled and proxy.meshes.all(func(mesh): return mesh.mesh == null and mesh.material_override == null),
		label + " visibility rebound gameplay materials")
	_check(enrolled == 0, label + " enrolled gameplay alpha materials")
	registry.forget_entity(OBJECT_ID)
	_check(registry.native_owners.is_empty() and registry.native_bodies.is_empty()
		and registry.native_bounds.is_empty() and registry.eligible_ids().is_empty(), label + " selection retirement")
	registry.free()

func _run() -> void:
	var presenter := Presenter.new()
	var world := _world(301, presenter)
	var initial := _door(0, 4, 11)
	await _prepare(world, initial)
	await _adopt(world)
	var first: Door = world.instances.get(OBJECT_ID)
	if _check(is_instance_valid(first) and _admitted(world, presenter), "initial door admission"):
		_check(presenter._prop_dirty.has(OBJECT_ID) and first.primary_resource_name == "auditfirst",
			"initial presenter signal")
		await _proxy_visibility(world, presenter, "door")
	var original_key: String = world.installed.get(OBJECT_ID, "")
	# Another visible appearance prepares under the same lifetime. Its old
	# owner may remain parented until adoption, but cannot pass disclosure.
	var ready: Objects = await _prepare(world, _door(2, 4, 11))
	var late: Door = ready.instances.get(OBJECT_ID)
	_check(is_instance_valid(late) and late != first and not late.visible
		and world.instances.get(OBJECT_ID) == first and not _admitted(world, presenter), "pending appearance")
	# An invisible door takes the same server ID before the previous ready
	# result is adopted. Its visibility comes from genericdoors.2da.
	var hidden: Objects = await _prepare(world, _door(1, 4, 12))
	_check(hidden.invisible_ids.has(OBJECT_ID) and not world.instances.has(OBJECT_ID)
		and not presenter._prop_dirty.has(OBJECT_ID), "retirement before invisible adoption")
	await _adopt(world)
	_check(world.hidden.has(OBJECT_ID) and not world.instances.has(OBJECT_ID)
		and world.installed[OBJECT_ID] == world.desired[OBJECT_ID].key and not _admitted(world, presenter)
		and world.stats.stale_results > 0 and (not is_instance_valid(late) or late.retired), "late ready owner admitted")
	# Also reverse the ordering. An old invisible completion cannot hide a
	# newer physical lifetime, even when the original model name returns.
	var delayed_hidden: Objects = await _prepare(world, _door(1, 4, 13))
	_check(delayed_hidden.invisible_ids.has(OBJECT_ID), "missing delayed invisible result")
	await _prepare(world, _door(0, 5, 14))
	await _adopt(world)
	var replacement: Door = world.instances.get(OBJECT_ID)
	_check(is_instance_valid(replacement) and not world.hidden.has(OBJECT_ID)
		and world.installed[OBJECT_ID] != original_key and _admitted(world, presenter)
		and presenter._prop_dirty.has(OBJECT_ID) and (not is_instance_valid(first) or first.retired), "same-ID replacement")
	world.begin_retirement()
	_check(not world.instance_ready.is_connected(presenter._object_changed)
		and not world.instance_state_changed.is_connected(presenter._object_changed)
		and not world.instance_removed.is_connected(presenter._object_removed), "old area signals still attached")
	var successor := _world(302, presenter)
	await _prepare(successor, initial)
	await _adopt(successor)
	presenter._generation = world.generation
	_check(not _admitted(successor, presenter), "prior generation accepted reused ID and key")
	presenter._generation = successor.generation
	_check(_admitted(successor, presenter) and successor.installed[OBJECT_ID] == original_key,
		"same ID and key in the next area")
	# Deferred close emits removal while the new world's object already owns
	# this number. The retiring world must have disconnected its listeners.
	world.close()
	world.free()
	_check(_admitted(successor, presenter) and presenter._prop_dirty.has(OBJECT_ID), "old area removed new candidate")
	# Recycle the same number across kinds. Combat must release the previous
	# rig when an invisible door replaces a creature, even without a new node.
	await _prepare(successor, {"id":OBJECT_ID, "objectType":5, "areaId":AREA_ID,
		"nativeLifetime":6, "clientKnownLifetime":15, "appearance":{"appearance":0},
		"replicated":{"position":[3,4,1],"animation":0}})
	await _adopt(successor)
	_check(_admitted(successor, presenter) and presenter._creatures.has(OBJECT_ID)
		and not presenter._prop_dirty.has(OBJECT_ID) and successor.motion.objects.has(OBJECT_ID)
		and successor.combat.rigs.targets.get(OBJECT_ID) == successor.instances[OBJECT_ID].rigs,
		"door identity leaked into creature")
	await _proxy_visibility(successor, presenter, "actor")
	# A replacement's changed pose arrives before its authoritative snapshot.
	# The physical shell can be identical while disclosure ownership changes.
	var old: Dictionary = successor.motion.objects[OBJECT_ID]
	var early := {"id":OBJECT_ID, "revision":1, "created":true, "clientKnownLifetime":16,
		"changes":{"position":[7,4,1]}, "initial":{"position":[7,4,1], "animation":0}}
	var accepted: Array = []
	successor.observe_movement([early], accepted)
	_check(accepted.is_empty() and is_same(old, successor.motion.objects[OBJECT_ID]) and old.render == Vector3(3,4,1)
		and not successor.motion_revisions.has(OBJECT_ID), "new motion reached old disclosure before snapshot")
	await _prepare(successor, {"id":OBJECT_ID, "objectType":5, "areaId":AREA_ID,
		"nativeLifetime":6, "clientKnownLifetime":16, "appearance":{"appearance":0},
		"replicated":{"position":[7,4,1],"animation":0}})
	await _adopt(successor)
	var current: Dictionary = successor.motion.objects[OBJECT_ID]
	_check(_admitted(successor, presenter) and not is_same(old, current) and current.render == Vector3(7,4,1),
		"replacement snapshot did not seed new motion")
	# Neither a late create nor a late update may claim a revision in the
	# replacement. A legitimate lower revision must still work afterwards.
	var stale := {"id":OBJECT_ID, "revision":90, "created":false, "clientKnownLifetime":15,
		"changes":{"position":[9,4,1]}, "initial":{"position":[9,4,1], "animation":0}}
	successor.observe_movement([stale, stale.merged({"created":true, "revision":91}, true),
		stale.merged({"rawMotionMirror":true, "revision":92}, true)], accepted)
	_check(accepted.is_empty() and is_same(current, successor.motion.objects[OBJECT_ID]) and current.render == Vector3(7,4,1)
		and not successor.motion_revisions.has(OBJECT_ID) and not successor.has_raw_motion_receipts(),
		"old disclosure contaminated replacement motion")
	successor.observe_movement([stale, early.merged({"revision":2, "changes":{"position":[8,4,1]},
		"initial":{"position":[8,4,1],"animation":0}}, true)], accepted)
	_check(accepted.size() == 1 and accepted[0].revision == 2 and successor.motion_revisions.get(OBJECT_ID) == 2 and successor.motion.objects[OBJECT_ID].render == Vector3(8,4,1),
		"current motion blocked by stale revision")
	await _prepare(successor, _door(1, 7, 17))
	await _adopt(successor)
	_check(successor.hidden.has(OBJECT_ID) and not presenter._creatures.has(OBJECT_ID)
		and not presenter._prop_dirty.has(OBJECT_ID) and not successor.motion.objects.has(OBJECT_ID)
		and not successor.combat.rigs.targets.has(OBJECT_ID), "creature identity leaked into hidden door")
	await _prepare(successor, _door(0, 7, 18))
	await _adopt(successor)
	_check(_admitted(successor, presenter) and presenter._prop_dirty.has(OBJECT_ID)
		and not presenter._creatures.has(OBJECT_ID), "redisclosed door was bound as a creature")
	var prop := {"id":OBJECT_ID,"objectType":9,"areaId":AREA_ID,"nativeLifetime":8,
		"clientKnownLifetime":19,"replicated":{"position":[2,4,1],"appearance":0}}
	await _prepare(successor, prop)
	await _adopt(successor)
	await _proxy_visibility(successor, presenter, "placeable")
	successor.receive_delta([prop.merged({"destroyed":true})], [], -1)
	_check(not _admitted(successor, presenter), "destroyed placement admitted")
	successor.receive_delta([prop], [], -1)
	_check(_admitted(successor, presenter), "authorized placement still rejected")
	successor.instances[OBJECT_ID].queue_free()
	_check(not _admitted(successor, presenter), "queued placement admitted")
	successor.receive_delta([], [OBJECT_ID], -1)
	_check(not presenter._prop_dirty.has(OBJECT_ID) and not successor.installed.has(OBJECT_ID)
		and not successor.instances.has(OBJECT_ID) and not _admitted(successor, presenter), "current area removal")
	successor.close()
	successor.free()
	presenter.free()
	await process_frame
	if not _failed: print("Alloy object identity inputs verified")
	quit(1 if _failed else 0)
