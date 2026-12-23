extends "res://tools/alloy/object_reference_inputs_check.gd"

const Registry := preload("res://systems/native_render/door_entity_registry.gd")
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

class DrawGuard extends Pool:
	var blocked := true
	var calls := 0

	func geometry(sha: String, index: int, data: Dictionary, rigid_skin: bool = false, tangent: Dictionary = {}) -> ArrayMesh:
		calls += 1
		if blocked:
			failure = "Alloy creature requested Godot draw geometry"
			return null
		return super.geometry(sha, index, data, rigid_skin, tangent)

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

func _verify_pick(actor: Actor, native: bool) -> void:
	var hand := actor.physical_part("rhand")
	var mesh: MeshInstance3D = actor.meshes[0]
	var hit = mesh.get_meta(&"native_pick_geometry")
	if not _check(is_instance_valid(hand) and mesh.get_parent() == hand and hit.indices.size() == 3
			and hit.vertices.size() == 3, "missing physical triangle"): return
	if native:
		_check(hand.get_meta(&"native_pick_geometry", null) == hit and mesh.get_meta(&"native_pick_bounds", null) == hit.bounds,
			"physical Part and registry must share geometry")
	var origin := mesh.to_global(Vector3(0.2, 2, -0.2))
	var target := mesh.to_global(Vector3(0.2, 0, -0.2))
	# ProjectileScene ordinarily excludes animated creature Gobs. Exercise
	# its CPU geometry lookup specifically on the new meshless pick anchor.
	if native:
		Scene.prepare_parts(actor)
		var parts: Array = actor.get_meta(&"native_scene_parts", [])
		if not _check(parts.size() == 1 and parts[0].node == mesh, "projectile query lost its surface"): return
		var end := mesh.to_global(Vector3(0.2, -2, -0.2))
		var point: Variant = Scene.mesh_hit(mesh, parts[0].data, mesh.global_transform, Scene.native(origin), Scene.native(end))
		_check(point is Array and Scene.engine(point).is_equal_approx(target), "projectile triangle")
	var registry := Registry.new()
	root.add_child(registry)
	if native: registry.bind_alloy_pointer(Callable())
	registry.register_native(ID, {"id":ID,"type":5,"eligible":true}, actor)
	var bodies: Array = registry.native_bodies.get(ID, [])
	if _check(bodies.size() == (0 if native else 1) and registry.native_bounds.has(ID), "target registration"):
		var bounds: AABB = registry.native_bounds[ID]
		# ArrayMesh bounds expand zero-sized axes by Godot's epsilon. CPU
		# triangles retain their exact planar bounds.
		var extent := Vector3(1, 0 if native else 0.00001, 1)
		_check(bounds.is_equal_approx((actor.global_transform.affine_inverse() * mesh.global_transform) * hit.bounds)
			and bounds.position.is_equal_approx(Vector3(1, 3, -3))
			and bounds.size.is_equal_approx(extent), "target bounds " + str(bounds))
		_check(registry.parts[ID] == [mesh] and ID in registry.eligible_ids()
			and registry.label_position(ID).is_finite(), "target owner")
		if native:
			_check(registry.stats.native_shape_builds == 0 and registry.stats.target_colliders == 0
				and not mesh.has_meta("collision_body"), "unexpected Godot selection geometry")
		else:
			_check(bodies[0].get_parent() == mesh, "physical target owner")
			var camera := Camera3D.new()
			root.add_child(camera)
			camera.global_position = origin
			camera.look_at(target, Vector3.RIGHT)
			await physics_frame
			await physics_frame
			_check(registry.pick(camera, camera.unproject_position(target)).get("id") == ID, "physical target ray")
			camera.free()
	registry.forget_entity(ID)
	_check(registry.native_bodies.is_empty() and registry.native_owners.is_empty(), "target release")
	registry.free()

func _inspect(actor: Actor, bundle: Dictionary, pool: DrawGuard, native: bool, staged: bool, warm: bool) -> void:
	if not _check(actor.installation_complete and actor.meshes.size() == 1 and actor.rigs != null,
			"incomplete creature " + actor.failure): return
	_check((actor.installation_steps > 0) == staged and not actor.use_skeleton, "unexpected installer")
	_check(bool(bundle.get("memory_cache_hit", false)) == warm and bundle.animation_sources.size() == 2, "cache and supermodel")
	var row: Dictionary = bundle.value.nodes[1]
	_check(row.has("skin") and row.skin.weights.size() == 12, "missing authored skin")
	_check(row.skin.has("native_upload") != native and row.mesh.has("native_upload") != native, "worker prepared draw arrays")
	if not warm:
		var sources: Array = bundle.phases.model_sources
		# Godot may prefetch the parent on its own worker, yielding a shared
		# decoder hit by the time the root follows its supermodel.
		_check(sources.size() == 2 and sources[0].timings.has("mesh_preparation") != native
			and (not native or not bundle.phases.has("ancestor_preparation"))
			and (sources[1].memory_hit or sources[1].timings.has("mesh_preparation") != native),
			"root and supermodel preparation " + str(sources))
	var mesh: MeshInstance3D = actor.meshes[0]
	var spray := actor.physical_part("spray")
	var torch := actor.physical_part("torch")
	if not _check(spray != null and torch != null and actor.physical_part("rhand") != null, "missing authored anchors"): return
	_check("emitter_listeners" not in actor and actor.find_children("native_emitter", "", true, false).is_empty(),
		"Godot emitter or detonation listener survived")
	_check(actor.find_children("*", "Light3D", true, false).is_empty(), "Godot light created for a model")
	var lights := torch.get_children().filter(func(node): return node.has_meta(&"native_model_light_properties"))
	if _check(lights.size() == (0 if native else 1), "light metadata ownership") and not native:
		var properties: Dictionary = lights[0].get_meta(&"native_model_light_properties")
		_check(properties.get("radius") == 3.0 and properties.get("color") == [1.0, 0.5, 0.25]
			and properties.get("multiplier") == 1.0, "authored light data")
	var entity: Dictionary = actor.rigs.entities[ID]
	_check(entity.skins.size() == (0 if native else 1) and actor.rigs.stats.skin_meshes == (0 if native else 1)
		and actor.find_children("*", "Skeleton3D", true, false).size() == (0 if native else 1), "skin binding")
	_check((mesh.mesh == null) == native and (mesh.skin == null) == native and (mesh.material_override == null) == native
		and pool.calls == (0 if native else 1) and pool.stats.meshes_created == (0 if native else 1), "draw work")
	actor.show()
	await _verify_pick(actor, native)

func _publish(catalog: Catalog, native: bool, staged: bool, warm: bool) -> void:
	var world := World.new()
	root.add_child(world)
	if native: world.set_meta(&"alloy_world_output", true)
	var pool := DrawGuard.new()
	pool.blocked = native
	pool.picking = not warm
	pool.cooperative_templates = staged
	world.pool = pool
	world.add_child(world.hub)
	world.hub.configure(catalog, pool)
	var stream := Creatures.new()
	stream.admission_parent = world
	stream.pool = pool
	stream.catalog = catalog
	stream.use_skeleton = native
	world.add_child(stream)
	stream.assets = Assets.new()
	stream.add_child(stream.assets)
	stream.assets.configure(catalog)
	stream.assets.high_priority = true
	stream.assets.mesh_preparation_enabled = true
	stream.assets.skin_preparation_enabled = true
	stream.assets.completed.connect(stream.prepared)
	var piece := {"model":"auditactor","anchor":"","follow":true,"key":"auditactor","source_model":"auditactor",
		"source_options":{"relevant_tracks":true}}
	if native: piece.source_options[Assets.ALLOY_ACTOR_MATERIALS] = true
	stream.queue_piece(piece)
	stream.plans.append({"kind":5, "id":ID, "position":Vector3(2,0,1), "rotation":0.0, "maps":{},
		"animation":0, "pieces":[piece]})
	await _drain(stream, world.hub)
	if _check(stream.actors.has(ID), "creature publication " + str(stream.stats.errors)):
		await _inspect(stream.actors[ID], stream.bundles[piece.key], pool, native, staged, warm)
	stream.close()
	stream.free()
	world.hub.close()
	pool.clear()
	world.free()
	await process_frame

func _run() -> void:
	for staged in ([true] if Template.configured_recipe() else [false, true]):
		var catalog := _rig_catalog(staged)
		for native in [staged, not staged]:
			await _publish(catalog, native, staged, false)
			await _publish(catalog, native, staged, true)
	if not _failed: print("Alloy creature helpers verified")
	quit(1 if _failed else 0)
