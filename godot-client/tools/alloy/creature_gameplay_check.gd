extends SceneTree

# Exercise real installed assets through keyed world admission. The optional
# Vulkan subclass uses this very same population and observes its retirement.
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Creatures := preload("res://systems/native_render/creature_stream.gd")
const Actor := preload("res://systems/native_render/actor_instance.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Registry := preload("res://systems/entity_registry.gd")
const Interaction := preload("res://systems/native_interaction_policy.gd")
const AREA_ID := 37
const GENERATION := 79
const WIZARD_ID := 751
const SATYR := 752
const FIXED_ROBE := 753
const CROWD_ID := 800
const CROWD_COUNT := 48
var _failed := false
var _catalog := Catalog.new()
var _world := World.new()
var _registry := Registry.new()
var _actor: Actor
var _cues := []

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Installed creature gameplay — " + label)
		_failed = true
	return ok

func _admitted() -> void:
	pass

func _after_tick(_step: int) -> void:
	pass

func _before_close() -> void:
	pass

func _removed() -> void:
	pass

func _creature(id: int) -> Dictionary:
	# The DensePerf elf wizard's body and robe, plus an installed three-piece
	# right-hand longsword to exercise animated attachment points. Crowd rows
	# follow scripts/create-dense-server-fixture.mjs without loading a replay.
	var wizard := id == WIZARD_ID
	var i := id - CROWD_ID
	var race := 1 if wizard else 6
	var body := []
	for part in 19:
		body.append({"index":part, "value":0 if part in [8,14,15,18] else 1})
	var equipment := []
	if wizard:
		var colors := []
		for part in 19: colors.append([255,255,255,255,255,255])
		equipment.append({"slot":2, "item":{"baseItem":16, "modelType":3,
			"parts":[5,5,14,14,8,8,3,19,11,1,22,22,8,8,11,11,1,1,5],
			"colors":[23,45,52,45,10,10], "partColors":colors}})
		equipment.append({"slot":16, "item":{"baseItem":1, "modelType":2, "parts":[11,11,11]}})
	return {"id":id, "objectType":5, "areaId":AREA_ID, "nativeLifetime":id, "clientKnownLifetime":id,
		"appearance":{"appearance":race, "gender":0 if wizard else i%2, "phenotype":0,
			"head":1 if wizard else 1+i%8, "skin":11 if wizard else 1+i%7, "hair":39 if wizard else 1+i%16,
			"tattoo1":0, "tattoo2":0, "bodyParts":body, "equipment":equipment},
		"replicated":{"position":[5,5,0] if wizard else [35+(i%8)*4,34+floori(i/8.0)*4,0],
			"orientation":[0,1,0], "animation":0, "walkRate":2000, "runRate":4000, "stats":{"racialType":race}}}

func _ready_actor(id: int, source: Dictionary, instance: Node3D) -> void:
	var eligible := Interaction.eligible(source, _world.area_id)
	# Gameplay admission precedes the first submitted camera. A pending
	# provider must still keep Godot physics out of the selection registry.
	if not _registry.alloy_pointer_bound:
		_registry.bind_alloy_pointer(Callable())
	_registry.register_native(id, {"id":id, "type":source.objectType, "eligible":eligible}, instance)
	_check(eligible and _registry._owner_pickable(id) and _registry.native_owners.get(id) == instance
		and _registry.native_bounds.has(id) and "native_bodies" not in _registry
		and instance.find_children("*", "CollisionObject3D", true, false).is_empty(), "selection ownership for " + str(id))

func _verify_alloy_selection(owner: Actor, stage: String) -> void:
	var id := owner.object_id
	if not _check(_registry.alloy_pointer_bound and _registry._owner_pickable(id)
			and _registry.native_owners.get(id) == owner and id in _registry.eligible_ids()
			and _registry.native_bounds.has(id) and "native_bodies" not in _registry
			and _registry.stats.target_colliders == 0 and _registry.stats.native_shape_builds == 0,
			stage + " selection owner or Godot pick geometry"): return
	var local: AABB = _registry.native_bounds[id]
	var box := owner.global_transform * local
	var label := _registry.label_position(id)
	_check(local.size.length_squared() > 0.0 and label.is_finite()
		and _registry.bounds[id].is_equal_approx(box) and label.y > box.end.y,
		stage + " stale selection or label bounds")

func _load() -> bool:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not _check(not install.is_empty() and _catalog.mount_key(install.path_join("data/nwn_base.key"), install, 1),
			"NWNANALOG_CATALOG_TEST_INSTALL must contain data/nwn_base.key"): return false
	return await _load_population()

func _load_population() -> bool:
	var rows := [_creature(WIZARD_ID)]
	if "--skins" in OS.get_cmdline_user_args():
		for id in [SATYR, FIXED_ROBE]:
			var subject := _creature(CROWD_ID)
			subject.id = id
			subject.nativeLifetime = id
			subject.clientKnownLifetime = id
			subject.appearance.appearance = 143 if id == SATYR else 409
			subject.replicated.stats.racialType = 14 if id == SATYR else 11
			subject.replicated.position = [12 if id == SATYR else 17, 5, 0]
			rows.append(subject)
	if "--crowd" in OS.get_cmdline_user_args():
		for i in CROWD_COUNT: rows.append(_creature(CROWD_ID + i))
	return await _admit_population(rows)

func _admit_population(rows: Array) -> bool:
	var expected := _world.instances.size() + rows.size()
	_world.receive_delta(rows, [], WIZARD_ID)
	var stream := Creatures.new()
	var keys := {}
	for row in rows: keys[row.id] = _world.desired[row.id].key
	stream.publication_keys = keys
	stream.admission_parent = _world
	stream.entry_publication_allowed = _world.can_publish_entry_object
	_world.add_child(stream)
	stream.configure(_catalog, _world.pool, rows, _world.area_id, "", WIZARD_ID)
	_world.batches.append({"owner":stream, "actors":true, "keys":keys})
	var deadline := Time.get_ticks_msec() + 90000
	while not stream.done and Time.get_ticks_msec() < deadline:
		# An area with terrain admits its player before releasing the crowd.
		if is_instance_valid(_world.terrain) and not _world.entry_player_placed:
			_world._profile_process(0.0)
			if not _world.stats.errors.is_empty(): break
		await process_frame
	if not _check(stream.done and stream.stats.errors.is_empty(), "stream " + str(stream.stats.errors.slice(0,3))): return false
	var profile: Dictionary = stream.stats
	if not _check(profile.rendered_creatures == rows.size() and not profile.has("skin_meshes")
			and not profile.has("skin_prepared_meshes") and not profile.has("skin_main_meshes"),
			"unexpected creature count or legacy skin accounting"): return false
	for entry in profile.publications:
		if not _check(entry.get("staged", false) == _world.pool.cooperative_templates, "unexpected installer"): return false
	print("Creature assembly staged=", _world.pool.cooperative_templates, " ", profile.rendered_creatures, " bodies ", profile.model_jobs, " model jobs ",
		profile.meshes, " pick anchors ", profile.publications.size(), " publications")
	while not _world.batches.is_empty() and Time.get_ticks_msec() < deadline:
		_world._profile_process(0.0)
		if not _world.batches.is_empty(): await process_frame
	if not _check(_world.instances.size() == expected and _world.batches.is_empty()
			and _world.stats.errors.is_empty(), "admission " + str(_world.stats.errors.slice(0,3))): return false
	_actor = _world.instances.get(WIZARD_ID) as Actor
	for row in rows:
		var actor: Actor = _world.instances[row.id]
		actor.rigs.set_process(false)
		actor.rigs._update(0.0)
		var pieces: Array = _world.alloy_creature_models.get(row.id, [])
		_check(actor.installation_complete and not pieces.is_empty() and not actor.meshes.is_empty()
			and pieces.size() == actor.model_names.size() and not actor.rigs.entities[row.id].has("skins")
			and not actor.rigs.has_method("_skin") and actor.find_children("*", "Skeleton3D", true, false).is_empty()
			and _world.combat.rigs.targets.get(row.id) == actor.rigs and _world.motion.objects.has(row.id),
			"model, combat or motion ownership " + str(row.id))
		_check(actor.actor_alpha != null and "endpoints" not in actor.actor_alpha and not actor.actor_alpha.has_method("enroll"),
			"material ownership " + str(row.id))
		for mesh: MeshInstance3D in actor.meshes:
			if not _check(mesh.mesh == null and mesh.skin == null and mesh.layers == 0 and mesh.material_override == null
				and mesh.has_meta("native_pick_bounds") and not mesh.has_meta("native_pick_shape")
				and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Godot draw or caster " + str(row.id)): break
	print("Installed creatures admitted ", rows.size(), " wizard pieces ", _world.alloy_creature_models.get(WIZARD_ID, []).size())
	return not _failed

func _pick() -> void:
	# actor_picking_check.gd exercises the positive CX ray once submitted.
	if _registry.alloy_pointer_bound:
		_verify_alloy_selection(_actor, "wizard")
		_check(_registry.pointer_segment(null, Vector2.ZERO).is_empty(), "ray before camera publication")
		return
	var camera := Camera3D.new()
	root.add_child(camera)
	await physics_frame
	await physics_frame
	var point := _actor.global_position + Vector3.UP * 0.9
	camera.global_position = point + Vector3(0, 0.3, 3)
	camera.look_at(point, Vector3.UP)
	_check(_registry.pick(camera, camera.unproject_position(point)).get("id") == WIZARD_ID, "wizard selection ray")
	camera.free()

func _exercise() -> void:
	var hand := _actor.physical_part("rhand")
	var sword := _actor.equipment_part(16, "root")
	if not _check(hand != null and sword != null and _actor.equipment_models.get(16, []).size() == 3,
			"hand and sword anchors " + str(_actor.equipment_models)): return
	var plan: Array = _world.alloy_creature_models[WIZARD_ID]
	var names := []
	for piece in plan: names.append(str(piece.model).to_lower())
	_check(names.size() == 15 and names.front() == "pme0" and "pme0_robe005" in names
		and names.slice(-3) == ["wswls_b_011","wswls_m_011","wswls_t_011"], "wizard appearance " + str(names))
	for index in _actor.equipment_models[16]:
		_check(plan[index].anchor == "rhand" and not plan[index].get("nativeCompoundFallback", true),
			"lost an original sword piece " + str(index))
	var bound: bool = _actor.rigs.alloy_actor_bound(WIZARD_ID)
	var initial := _actor.to_local(hand.global_position)
	var origin := _actor.global_position
	_check(_actor.rigs.playback_state(WIZARD_ID, 0).clip == "pause1", "initial idle clip")
	print("Wizard models ", _actor.model_names, " initial ", _actor.rigs.playback_state(WIZARD_ID, 0))
	_actor.rigs.animation_event.connect(func(who: int, cue: String, serial: int): _cues.append([who,cue,serial]))
	var accepted := []
	_world.observe_movement([{"id":WIZARD_ID, "clientKnownLifetime":WIZARD_ID, "revision":1, "created":false,
		"changes":{"position":[5,5,0], "animation":2, "orientation":[0,1,0], "path":[[5,5,0],[5,12,0]]},
		"initial":{"position":[5,5,0], "animation":2, "walkRate":2000, "runRate":4000}}], accepted)
	_check(accepted.size() == 1, "walk update refused")
	_world.apply_pose(WIZARD_ID)
	for id in [SATYR, FIXED_ROBE]:
		if not _world.instances.has(id): continue
		var x := 12 if id == SATYR else 17
		var received := []
		_world.observe_movement([{"id":id, "clientKnownLifetime":id, "revision":1, "created":false,
			"changes":{"position":[x,5,0], "animation":2, "orientation":[0,1,0], "path":[[x,5,0],[x,12,0]]},
			"initial":{"position":[x,5,0], "animation":2, "walkRate":2000, "runRate":4000}}], received)
		_check(received.size() == 1, "skin walk refused")
		_world.apply_pose(id)
	for frame in 40:
		_world._profile_process(1.0/60)
		_actor.rigs._update(1.0/60)
		for id in [SATYR, FIXED_ROBE]:
			if _world.instances.has(id): _world.instances[id].rigs._update(1.0/60)
		_after_tick(frame)
		if _failed: return
		if bound:
			# CreatureCheck reads CX's moving hand and all three weapon attachments.
			# The retired gameplay rig must stay idle even as the wearer moves.
			if not _check(_actor.rigs.alloy_actor_bound(WIZARD_ID), "lost CX actor binding at " + str(frame)): return
			var current := _actor.to_local(hand.global_position)
			if not _check(initial.is_equal_approx(current),
					"gameplay hand moved at %d from %s to %s" % [frame, initial, current]): return
			for piece: Dictionary in _actor.rigs.entities[WIZARD_ID].models:
				if not _check(piece.play_animation.is_valid(), "missing CX clip callback at " + str(frame)): return
				# An indexed clip can bind directly, with no pre-admission run queue.
				if piece.has("stock_body_owner") and not _check(piece.stock_body_owner._gob.runsE0.is_empty(),
						"gameplay body still has runs at " + str(frame)): return
				if piece.has("native_owner") and not _check(piece.native_owner.gob.runsE0.is_empty()
						and piece.native_owner.events.is_empty(), "gameplay piece still active at " + str(frame)): return
				if not _check(not is_instance_valid(piece.get("player")) or not piece.player.is_playing(),
						"gameplay animation player is running at " + str(frame)): return
	_check(_actor.global_position.distance_to(origin) > 0.5, "walk path did not advance")
	for index in _actor.equipment_models[16]:
		var root_part: Node3D = _actor.rigs.node_for(WIZARD_ID, index, "root")
		_check(root_part != null and root_part.global_position.distance_to(hand.global_position) < 0.01,
			"detached sword piece " + str(index))
	var state: Dictionary = _actor.rigs.playback_state(WIZARD_ID, 0)
	print("Wizard walk ", state, " cues ", _cues, " displacement ", _actor.global_position - origin)
	# The inherited a_ba walk has two authored events at 0.3 and two at 0.8.
	_check(state.clip == "walk" and state.time > 0.3 and state.time < 0.8
		and _cues.count([WIZARD_ID,"snd_footstep",state.serial]) == 2, "walk playback %s %s" % [state,_cues])
	if not bound:
		_check(initial.distance_to(_actor.to_local(hand.global_position)) > 0.001,
			"hand did not move relative to the wearer")

func _run() -> void:
	_world.area_id = AREA_ID
	_world.generation = GENERATION
	if OS.get_cmdline_user_args().has("--stock-footstep-scene-bsp"):
		_check(_world._footstep_scene_enabled, "Godot footstep scene option")
	_world.set_meta(&"alloy_world_output", true)
	_check(not _world._footstep_scene_enabled, "Godot footstep processing enabled for Alloy")
	_world.pool.cooperative_templates = not OS.get_cmdline_user_args().has("--model-template=packed")
	root.add_child(_registry)
	root.add_child(_world)
	_world.set_process(false)
	_world.instance_ready.connect(_ready_actor)
	_world.instance_removed.connect(_registry.forget_entity)
	if await _load():
		await _pick()
		if not _failed: _admitted()
		if not _failed: _exercise()
		_before_close()
		_world.receive_delta([], _world.instances.keys(), -1)
		_check(_world.instances.is_empty() and _world.alloy_creature_models.is_empty()
			and _world.combat.rigs.targets.is_empty() and _world.motion.objects.is_empty()
			and _registry.native_owners.is_empty() and "native_bodies" not in _registry, "retired gameplay owners")
		_removed()
	_world.close()
	_world.free()
	_registry.free()
	await process_frame
	if not _failed: print("Installed creature gameplay verified")
	quit(1 if _failed else 0)
