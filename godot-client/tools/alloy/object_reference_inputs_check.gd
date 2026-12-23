extends SceneTree

const Actor := preload("res://systems/native_render/actor_instance.gd")
const Assets := preload("res://systems/native_data/asset_service.gd")
const CameraQuery := preload("res://systems/native_render/native_camera_scene_query.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Creatures := preload("res://systems/native_render/creature_stream.gd")
const Door := preload("res://systems/native_render/door_instance.gd")
const Hub := preload("res://systems/native_render/reference_assets.gd")
const Model := preload("res://systems/native_render/model_instance.gd")
const Objects := preload("res://systems/native_render/object_stream.gd")
const Placeable := preload("res://systems/native_render/placeable_instance.gd")
const Pool := preload("res://systems/native_render/resource_pool.gd")
const Reference := preload("res://systems/native_render/model_reference.gd")
const Template := preload("res://systems/native_render/model_template.gd")
const SOURCE := preload("res://tools/alloy/actor_install_inputs_test.gd").SOURCE

# A physical mesh, a child emitter, and a reference used as its P2P target.
# The same target on a static placeable must remain available for camera rays.
const EMITTER := """node emitter spray
  parent rhand
  birthrate 0
endnode
"""
const PIN := """node reference pin
  parent spray
  position 1 0 0
  refmodel auditglow
  reattachable 1
endnode
"""

class World extends Node3D:
	var area_id := 1
	var desired := {}
	var instances := {}
	var hub := Hub.new()
	var pool := Pool.new()

var _failed := false

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy object reference inputs failed — " + label)
		_failed = true
	return ok

func _catalog() -> Catalog:
	var catalog := Catalog.new()
	var entries := {}
	for resource in ["auditbody", "auditedge", "auditstatic", "auditprop", "auditdoor", "auditglow"]:
		var source := SOURCE.replace("auditactor", resource)
		var nodes := EMITTER + PIN
		if resource == "auditstatic": nodes = PIN.replace("parent spray", "parent rhand")
		if resource == "auditglow":
			nodes = ""
			source = source.replace("position 1 2 3", "position 0 0 0")
		source = source.replace("endmodelgeom", nodes + "endmodelgeom")
		if resource == "auditedge": source = source.replace("rhand", "blade")
		if resource == "auditdoor": source = source.replace("CHARACTER", "DOOR")
		entries[resource + ":2002"] = {"identity":resource, "bytes":source.to_ascii_buffer()}
	for table in ["placeables", "genericdoors", "doortypes"]:
		var names := "0 auditstatic\n1 auditprop\n" if table == "placeables" else "0 auditdoor\n"
		entries[table + ":2017"] = {"identity":table, "bytes":("2DA V2.0\n\n ModelName\n" + names).to_ascii_buffer()}
	entries["auditpaint:3"] = {"identity":"paint", "bytes":PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])}
	catalog.install_development_entries(entries)
	return catalog

func _drain(stream, hub: Hub) -> void:
	var deadline := Time.get_ticks_msec() + 15000
	while (not stream.done or not hub.ready()) and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(stream.done and hub.ready() and stream.stats.errors.is_empty() and hub.stats.failed == 0,
		"publication " + str(stream.stats.errors) + " " + str(hub.snapshot()))

func _check_stream(stream: Objects) -> void:
	for field in ["stock_model_lod_preferences", "_stock_lod_requests", "_stock_lod_entry",
			"_stock_lod_publication", "_stock_animated_lod_publication", "recover_invalid_visuals"]:
		_check(field not in stream, "retired object stream member " + field)
	for method in ["_alloy_world", "_cancel_stock_lod_publication"]:
		_check(not stream.has_method(method), "retired object stream method " + method)
	_check(stream._model_options(false) == {Assets.ALLOY_STATIC_GEOMETRY:true}, "static request ownership")
	_check(stream._model_options(true) == {Assets.ALLOY_ACTOR_MATERIALS:true, "relevant_tracks":true},
		"animated request ownership")

func _actor(actor: Actor, staged: bool, count: int) -> void:
	if not _check(actor.installation_complete and actor.rigs != null and actor.meshes.size() == count,
			"actor installation " + actor.failure): return
	_check((actor.installation_steps > 0) == staged, "wrong actor installer")
	_check("alloy_object_references" not in actor and "reference_graphs" not in actor
		and not actor.has_method("reference_binding_signature") and not actor.has_method("reattach_references"),
		"Godot reference ownership survived")
	_check("emitter_listeners" not in actor and actor.find_children("native_emitter", "", true, false).is_empty(),
		"Godot emitter or detonation listener survived")
	for index in count:
		var anchor := actor.physical_part("pin") if index == 0 else actor.equipment_part(16, "pin")
		if not _check(anchor != null, "missing physical reference anchor"): continue
		var spray := actor.physical_part("spray") if index == 0 else actor.equipment_part(16, "spray")
		_check(spray != null and anchor.get_parent() == spray, "lost authored emitter reference anchor")
		_check(anchor.get_node_or_null("native_reference") == null, "Godot reference helper survived")
		var mesh: MeshInstance3D = actor.meshes[index]
		_check(mesh.mesh == null and mesh.material_override == null and mesh.layers == 0, "animated draw surface")
		var hit = mesh.get_meta(&"native_pick_geometry", null)
		_check(hit != null and hit.indices.size() == 3, "lost physical pick geometry")

func _creature(world: World, catalog: Catalog, staged: bool) -> void:
	# Supply the two resolved model choices only. Let CreatureStream request
	# the actual assets, choose the owner and publish the actor and equipment.
	var stream := Creatures.new()
	stream.admission_parent = world
	stream.pool = world.pool
	stream.catalog = catalog
	world.add_child(stream)
	stream.assets = Assets.new()
	stream.add_child(stream.assets)
	stream.assets.configure(catalog)
	stream.assets.completed.connect(stream.prepared)
	var pieces := [{"model":"auditbody", "anchor":"", "follow":true},
		{"model":"auditedge", "anchor":"rhand", "follow":false, "attachment":"pq", "equipmentSlot":16}]
	for piece: Dictionary in pieces:
		piece.key = piece.model
		piece.source_model = piece.model
		piece.source_options = {"relevant_tracks":true}
		piece.source_options[Assets.ALLOY_ACTOR_MATERIALS] = true
		stream.queue_piece(piece)
	stream.plans.append({"kind":5, "id":42, "position":Vector3.ZERO, "rotation":0.0, "maps":{},
		"animation":0, "pieces":pieces})
	await _drain(stream, world.hub)
	if _check(stream.actors.has(42), "creature not published"):
		_actor(stream.actors[42], staged, 2)
	_check(world.hub.stats.requested == 0, "unexpected creature reference request")
	if staged:
		var canceled := Actor.new()
		world.add_child(canceled)
		var prepared := pieces.duplicate(true)
		for piece: Dictionary in prepared: piece.bundle = stream.bundles[piece.key]
		var started := canceled.begin_install(prepared, world.pool, 43, {}, 0, {}, pieces)
		if _check(started, canceled.failure):
			for step in 128:
				if canceled.install_step(1, 0).status != "pending" or canceled.rigs != null: break
			_check(canceled.rigs != null and not canceled.installation_complete, "no cancellation window")
			canceled.cancel_install()
			_check(canceled.rigs == null and canceled.meshes.is_empty()
				and canceled.find_children("native_reference", "", true, false).is_empty()
				and world.hub.ready() and world.hub.stats.requested == 0, "canceled owner published")
		canceled.retire()
	stream.close()
	stream.free()
	await process_frame

func _objects(world: World, catalog: Catalog, staged: bool) -> void:
	var stream := Objects.new()
	stream.admission_parent = world
	world.add_child(stream)
	var rows := [
		{"id":7,"areaId":1,"objectType":9,"staticState":{"id":7,"appearance":0,"position":[0,0,0],"orientation":[0,1,0]}},
		{"id":8,"areaId":1,"objectType":9,"replicated":{"position":[0,0,0],"appearance":1,"animation":73}},
		{"id":9,"areaId":1,"objectType":10,"replicated":{"position":[0,0,0],"genericType":0,"doorOpenState":0}}]
	for row in rows: world.desired[row.id] = {"object":row}
	world.instances = stream.instances
	var before: int = world.hub.stats.requested
	stream.configure(catalog, world.pool, rows, 1, "")
	_check_stream(stream)
	await _drain(stream, world.hub)
	_check(world.hub.stats.requested - before == 1, "static/animated reference routing")
	if _check(stream.instances.get(8) is Placeable and stream.instances.get(9) is Door, "animated publication"):
		_actor(stream.instances[8], staged, 1)
		_actor(stream.instances[9], staged, 1)
		_check(stream.instances[8].received_animation == 73 and stream.instances[9].received_state == 0, "replicated state")
	if _check(stream.instances.has(7), "static publication"):
		var prop = stream.instances[7]
		var reference = prop.parts[2].get_node_or_null("native_reference")
		if _check(reference is Reference and reference.model68 is Model, "static reference owner"):
			_check(CameraQuery.reference_origin(reference, world) == prop, "camera ownership")
			var hit: Variant = CameraQuery._reference_hit(reference, [2.1, 2.1, 4.0], [2.1, 2.1, 2.0])
			_check(hit is Array and is_equal_approx(hit[2], 3.0), "prop camera triangle " + str(hit))
			_check(reference.model68.meshes.is_empty() and reference.model68.pick_surfaces.size() == 1,
				"static reference must retain CPU geometry only")
		# A private effect mounted on the prop cannot borrow its cached model.
		var hub := world.hub
		var jobs: int = hub.stats.jobs
		var hits: int = hub.stats.cache_hits
		var published: int = hub.stats.published
		var effect := Node3D.new()
		effect.set_meta(&"native_nonblocking_effect", true)
		prop.add_child(effect)
		var other := Reference.new()
		other.origin_resource = "auditeffect"
		other.original_header = {"model":"auditglow"}
		effect.add_child(other)
		await process_frame
		_check(other.failure == "Unscoped model reference: auditglow" and other.model68 == null
			and other.get_child_count() == 0 and hub.stats.failed == 1 and hub.ready()
			and hub.requests.is_empty() and hub.stats.jobs == jobs and hub.stats.cache_hits == hits
			and hub.stats.published == published and hub.prepared.keys() == ["tile/auditglow"],
			"unscoped attached effect consumed a static reference " + str(hub.snapshot()))
		_check(reference is Reference and reference.model68 is Model and not reference.retired
			and CameraQuery.reference_origin(reference, world) == prop, "refusal damaged the static owner")
	stream.close()
	stream.free()
	await process_frame
	_check(world.hub.ready() and get_nodes_in_group("native_original_model_references").is_empty(),
		"references survived object retirement")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var catalog := _catalog()
	# Recipe templates always force cooperative publication.
	for staged in ([true] if Template.configured_recipe() else [false, true]):
		var world := World.new()
		root.add_child(world)
		world.set_meta(&"alloy_world_output", true)
		world.pool.cooperative_templates = staged
		world.add_child(world.hub)
		world.set_meta(&"native_reference_hub", world.hub)
		world.hub.configure(catalog, world.pool)
		await _creature(world, catalog, staged)
		await _objects(world, catalog, staged)
		world.hub.close()
		world.pool.clear()
		world.free()
	if not _failed: print("Alloy object reference inputs verified")
	quit(1 if _failed else 0)
