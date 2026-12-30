extends "res://tools/alloy/object_reference_inputs_check.gd"

const Registry := preload("res://systems/entity_registry.gd")
const Scene := preload("res://systems/native_render/projectile_scene.gd")
const ID := 42

const HELPERS := """node emitter spray
  parent rhand
  update Explosion
  birthrate 0
endnode
node light torch
  parent rhand
  color 1 0.5 0.25
  radius 3
  multiplier 1
endnode
"""
const WEIGHTS := """  weights 3
    auditactor 1
    auditactor 1
    auditactor 1
"""

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy creature helpers failed — " + label)
		_failed = true
	return ok

func _rig_catalog(staged: bool) -> Catalog:
	var catalog := Catalog.new()
	var body := SOURCE.replace("node trimesh rhand", "node skin rhand").replace("  tverts", WEIGHTS + "  tverts")
	body = body.replace("endmodelgeom", HELPERS + "endmodelgeom")
	# Session-level MDL decode entries persist across different catalogs.
	# Give both installers a genuinely cold source and a second warm request.
	if staged: body += "# cooperative fixture\n"
	var parent := body.replace("auditactor", "auditbase")
	body = body.replace("setsupermodel auditactor NULL", "setsupermodel auditactor auditbase")
	catalog.install_development_entries({
		"auditactor:2002":{"identity":"child", "bytes":body.to_ascii_buffer()},
		"auditbase:2002":{"identity":"parent", "bytes":parent.to_ascii_buffer()},
		"auditpaint:3":{"identity":"paint", "bytes":PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])}})
	return catalog

func _verify_pick(actor: Actor) -> void:
	var hand := actor.physical_part("rhand")
	var mesh: MeshInstance3D = actor.meshes[0]
	var hit = mesh.get_meta(&"native_pick_geometry")
	if not _check(is_instance_valid(hand) and mesh.get_parent() == hand and hit.indices.size() == 3
			and hit.vertices.size() == 3, "missing physical triangle"): return
	_check(hand.get_meta(&"native_pick_geometry", null) == hit and mesh.get_meta(&"native_pick_bounds", null) == hit.bounds,
		"physical Part and registry must share geometry")
	var origin := mesh.to_global(Vector3(0.2, 2, -0.2))
	var target := mesh.to_global(Vector3(0.2, 0, -0.2))
	# ProjectileScene ordinarily excludes animated creature Gobs. Exercise
	# its CPU geometry lookup specifically on the new meshless pick anchor.
	Scene.prepare_parts(actor)
	var parts: Array = actor.get_meta(&"native_scene_parts", [])
	if not _check(parts.size() == 1 and parts[0].node == mesh, "projectile query lost its surface"): return
	var end := mesh.to_global(Vector3(0.2, -2, -0.2))
	var point: Variant = Scene.mesh_hit(mesh, parts[0].data, mesh.global_transform, Scene.native(origin), Scene.native(end))
	_check(point is Array and Scene.engine(point).is_equal_approx(target), "projectile triangle")
	_check(mesh.mesh == null and mesh.layers == 0, "pick anchor must have no render surface")
	_check(not mesh.is_transform_notification_enabled(), "empty anchor still submits transforms")
	var initial := actor.transform
	var local_pick := actor.global_transform.affine_inverse() * mesh.global_transform
	var shown := mesh.visible
	for step in 3:
		mesh.visible = step != 1
		actor.transform = Transform3D(Basis(Vector3.UP, 0.5 * step), Vector3(5 + step, 1, 2))
		var expected := actor.global_transform * local_pick
		_check(mesh.global_transform.is_equal_approx(expected), "moving pick anchor " + str(step))
		var from := Scene.native(expected * Vector3(0.2, 2, -0.2))
		var to := Scene.native(expected * Vector3(0.2, -2, -0.2))
		var moved: Variant = Scene.mesh_hit(mesh, parts[0].data, mesh.global_transform, from, to)
		_check(moved is Array and Scene.engine(moved).is_equal_approx(expected * Vector3(0.2, 0, -0.2)),
			"moving projectile triangle " + str(step))
	mesh.visible = shown
	actor.transform = initial
	var registry := Registry.new()
	root.add_child(registry)
	registry.bind_alloy_pointer(Callable())
	_check(registry.register_native(ID, {"id":ID,"type":5,"eligible":true}, actor), "target registration")
	if _check(registry.native_owners.get(ID) == actor and "native_bodies" not in registry
			and registry.native_bounds.has(ID), "target ownership"):
		var bounds: AABB = registry.native_bounds[ID]
		_check(bounds.is_equal_approx((actor.global_transform.affine_inverse() * mesh.global_transform) * hit.bounds)
			and bounds.position.is_equal_approx(Vector3(1, 3, -3))
			and bounds.size.is_equal_approx(Vector3(1, 0, 1)), "target bounds " + str(bounds))
		_check(registry.parts[ID] == [mesh] and ID in registry.eligible_ids()
			and registry.label_position(ID).is_finite(), "target owner")
		_check(registry.stats.native_shape_builds == 0 and registry.stats.target_colliders == 0
			and not mesh.has_meta("collision_body"), "unexpected Godot selection geometry")
	_check(registry.forget_entity(ID) and "native_bodies" not in registry and registry.native_owners.is_empty()
		and registry.native_bounds.is_empty() and not registry.parts.has(ID) and ID not in registry.eligible_ids(),
		"target release")
	registry.free()

func _inspect(actor: Actor, bundle: Dictionary, pool: Pool, staged: bool, warm: bool) -> void:
	if not _check(actor.installation_complete and actor.meshes.size() == 1 and actor.rigs != null,
			"incomplete creature " + actor.failure): return
	_check((actor.installation_steps > 0) == staged, "unexpected installer")
	_check("reference_graphs" not in actor and not actor.has_method("skin_source"), "Godot actor renderer is still present")
	_check(bundle.get(Assets.ALLOY_ACTOR_MATERIALS) == true and not bundle.has("textures")
		and not bundle.has("emitter_textures") and not bundle.has("enhanced_material_textures")
		and not bundle.has("native_draw_cache"), "Godot draw payload reached the rig")
	_check(bool(bundle.get("memory_cache_hit", false)) == warm and bundle.animation_sources.size() == 2, "cache and supermodel")
	var row: Dictionary = bundle.value.nodes[1]
	_check(row.has("skin") and row.skin.weights.size() == 12, "missing authored skin")
	_check(not row.skin.has("native_upload") and not row.mesh.has("native_upload")
		and not row.mesh.has("native_draw_buffers"), "worker prepared draw arrays")
	if not warm:
		var sources: Array = bundle.phases.model_sources
		_check(sources.size() == 2 and not bundle.phases.has("ancestor_preparation")
			and not sources[0].timings.has("mesh_preparation") and not sources[1].timings.has("mesh_preparation"),
			"root and supermodel preparation " + str(sources))
	var mesh: MeshInstance3D = actor.meshes[0]
	var spray := actor.physical_part("spray")
	var torch := actor.physical_part("torch")
	if not _check(spray != null and torch != null and actor.physical_part("rhand") != null, "missing authored anchors"): return
	_check("emitter_listeners" not in actor and actor.find_children("native_emitter", "", true, false).is_empty(),
		"Godot emitter or detonation listener survived")
	_check(actor.find_children("*", "Light3D", true, false).is_empty(), "Godot light created for a model")
	var lights := torch.get_children().filter(func(node): return node.has_meta(&"native_model_light_properties"))
	_check(lights.is_empty(), "Godot light metadata survived")
	var entity: Dictionary = actor.rigs.entities[ID]
	_check(not entity.has("skins") and not actor.rigs.has_method("_skin") and not actor.rigs.stats.has("skin_meshes")
		and actor.find_children("*", "Skeleton3D", true, false).is_empty(), "Godot skin binding")
	_check(mesh.mesh == null and mesh.skin == null and mesh.material_override == null and mesh.layers == 0
		and not pool.has_method("material") and not pool.has_method("texture") and not pool.has_method("geometry") and pool.stats.meshes_created == 0 and pool.stats.textures_created == 0
		and pool.stats.materials_created == 0, "draw work")
	actor.show()
	_verify_pick(actor)

func _publish(catalog: Catalog, staged: bool, warm: bool) -> void:
	var world := World.new()
	root.add_child(world)
	world.set_meta(&"alloy_world_output", true)
	var pool := Pool.new()
	_check("picking" not in pool and "pick_shapes" not in pool, "obsolete selection shape cache")
	pool.cooperative_templates = staged
	world.pool = pool
	world.add_child(world.hub)
	world.hub.configure(catalog, pool)
	var stream := Creatures.new()
	stream.admission_parent = world
	stream.pool = pool
	stream.catalog = catalog
	_check("use_skeleton" not in stream and "recover_invalid_visuals" not in stream, "legacy renderer switch")
	world.add_child(stream)
	stream.assets = Assets.new()
	stream.add_child(stream.assets)
	stream.assets.configure(catalog)
	stream.assets.high_priority = true
	_check("mesh_preparation_enabled" not in stream.assets and "skin_preparation_enabled" not in stream.assets, "retired worker upload settings")
	stream.assets.completed.connect(stream.prepared)
	var piece := {"model":"auditactor","anchor":"","follow":true,"key":"auditactor","source_model":"auditactor",
		"source_options":{"relevant_tracks":true}}
	piece.source_options[Assets.ALLOY_ACTOR_MATERIALS] = true
	stream.queue_piece(piece)
	stream.plans.append({"kind":5, "id":ID, "position":Vector3(2,0,1), "rotation":0.0, "maps":{},
		"animation":0, "pieces":[piece]})
	await _drain(stream, world.hub)
	if _check(stream.actors.has(ID), "creature publication " + str(stream.stats.errors)):
		var inputs: Array = stream.alloy_creature_models.get(ID, [])
		_check(inputs.size() == 1 and is_same(inputs[0], piece) and piece.get("parent_model") == -1
			and not piece.has("bundle"), "original CX model plan lost or contaminated")
		_inspect(stream.actors[ID], stream.bundles[piece.key], pool, staged, warm)
	stream.close()
	_check(stream.actors.is_empty() and stream.alloy_creature_models.is_empty() and stream.bundles.is_empty(),
		"creature release")
	stream.free()
	world.hub.close()
	pool.clear()
	world.free()
	await process_frame

func _run() -> void:
	for staged in ([true] if Template.configured_recipe() else [false, true]):
		var catalog := _rig_catalog(staged)
		await _publish(catalog, staged, false)
		await _publish(catalog, staged, true)
	if not _failed: print("Alloy creature helpers verified")
	quit(1 if _failed else 0)
