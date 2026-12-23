extends SceneTree

const Assets := preload("res://systems/native_data/asset_service.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Hub := preload("res://systems/native_render/reference_assets.gd")
const Reference := preload("res://systems/native_render/model_reference.gd")
const Model := preload("res://systems/native_render/model_instance.gd")
const Pool := preload("res://systems/native_render/resource_pool.gd")
const CameraQuery := preload("res://systems/native_render/native_camera_scene_query.gd")
const Support := preload("res://systems/native_render/native_support_part_trace_box.gd")
const Footsteps := preload("res://systems/native_render/footstep_scene_membership.gd")
const Topology := preload("res://systems/native_render/visibility/bsp_collector.gd")
const OPTIONS := {Assets.ALLOY_STATIC_GEOMETRY:true}

# The leaf's camera triangle sits one unit above its support surface. The
# nested reference index exceeds the number of parts in its owning tile.
const ROOT := """newmodel audittile
setsupermodel audittile NULL
classification TILE
beginmodelgeom audittile
node dummy root
  parent NULL
endnode
node reference first
  parent root
  position 1 2 0
  refmodel auditmid
  reattachable 0
endnode
endmodelgeom audittile
donemodel audittile
"""
const MID := """newmodel auditmid
setsupermodel auditmid NULL
classification TILE
beginmodelgeom auditmid
node dummy root
  parent NULL
endnode
node dummy spacer
  parent root
endnode
node reference second
  parent root
  position 0 1 3
  refmodel auditleaf
  reattachable 0
endnode
endmodelgeom auditmid
donemodel auditmid
"""
const LEAF := """newmodel auditleaf
setsupermodel auditleaf NULL
classification TILE
beginmodelgeom auditleaf
node dummy root
  parent NULL
endnode
node trimesh deck
  parent root
  bitmap auditpaint
  render 1
  verts 3
    0 0 0
    1 0 0
    0 1 0
  tverts 3
    0 0 0
    1 0 0
    0 1 0
  faces 1
    0 1 2 1 0 1 2 0
endnode
node aabb floor
  parent root
  position 0 0 -1
  verts 3
    0 0 0
    1 0 0
    0 1 0
  faces 1
    0 1 2 1 0 0 0 4
  aabb 0 0 0 1 1 0 0
endnode
endmodelgeom auditleaf
newanim default auditleaf
  length 1
  transtime 0
  animroot root
  node trimesh deck
    parent root
    positionkey 2
      0 0 0 0
      1 1 0 0
  endnode
doneanim default auditleaf
donemodel auditleaf
"""

class Terrain extends Node3D:
	var instances := {}

class World extends Node3D:
	var terrain := Terrain.new()
	var hub := Hub.new()
	var pool := Pool.new()
	var support := Support.new()
	var footsteps: Footsteps
	var admitted := []

	func stage(tile: Node3D) -> bool:
		var topology := Topology.new()
		if not topology.build(1, 1, 1, 10).available or not support.begin_stock_scene(topology): return false
		footsteps = Footsteps.new(topology, support._stock_bsp)
		terrain.add_child(tile)
		tile.set_meta(&"native_tile_index", 0)
		terrain.instances[0] = tile
		footsteps.admit(Vector2i.ZERO, tile)
		return support.admit_stock_placement(tile)

	func publish_stock_support_reference(reference: Node3D, model: Node3D, bundle: Dictionary) -> void:
		if not terrain.instances.is_empty() and terrain.is_ancestor_of(reference):
			footsteps.reference_published(reference, model, bundle, pool)
			admitted.append(support.admit_stock_reference(reference, model, bundle, pool))

# Disable rendering work while real terrain workers read the original models.
class Disconnected extends "res://systems/native_data/asset_service.gd":
	var contaminate := false
	var forbidden := false

	func decode(bytes: PackedByteArray, type: int, decoder: String, cache_path: String, store=null,
			immutable_source: bool=false, known_sha: String="") -> Dictionary:
		if type != 2002 or decoder != TILE_GEOMETRY_DECODER:
			forbidden = true
			return {"error":"Unexpected nested model decode " + decoder}
		return super.decode(bytes, type, decoder, cache_path, store, immutable_source, known_sha)

	func model_raster(_reader, _job: Dictionary, _name: String, _fetch_sampler: bool=true) -> Dictionary:
		forbidden = true
		return {"error":"Nested model requested Godot raster"}

	func attach_shared_rig(_job: Dictionary, result: Dictionary, _phases: Dictionary) -> void:
		forbidden = true
		result.error = "Nested model requested Godot rig"

	func publish_result(job: Dictionary, result: Dictionary) -> void:
		if contaminate and result.get("memory_cache_hit", false):
			result.textures = {}
		super.publish_result(job, result)

var _failed := false

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy tile reference inputs failed — " + label)
		_failed = true
	return ok

func _initialize() -> void:
	call_deferred("_run")

func _request(service: Assets, resource: String, options: Dictionary) -> Dictionary:
	var received := {}
	var capture := func(id: int, result: Dictionary): received[id] = result
	service.completed.connect(capture)
	var ticket := service.request(resource, 2002, "static-model", options)
	var deadline := Time.get_ticks_msec() + 15000
	while ticket >= 0 and not received.has(ticket) and Time.get_ticks_msec() < deadline:
		await process_frame
	service.completed.disconnect(capture)
	return received.get(ticket, {"error":"No response " + service.failure})

func _listen(parent: Node3D, resource: String) -> Reference:
	var listener := Reference.new()
	listener.original_header = {"model":resource}
	listener.origin_resource = "auditowner"
	parent.add_child(listener)
	return listener

func _drain(hub: Hub) -> void:
	var deadline := Time.get_ticks_msec() + 15000
	while not hub.ready() and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(hub.ready() and hub.requests.is_empty(), "undrained listeners " + str(hub.snapshot()))

# Keep the worker's original model identity even when corrupting a copy. A
# matching cache key must never substitute for checking the actual payload.
func _reject_static(pool: Pool, source: Dictionary, field: String) -> void:
	var bundle := source.duplicate(true)
	match field:
		"unstamped": bundle.erase(Assets.ALLOY_STATIC_GEOMETRY)
		"native_upload", "native_draw_buffers": bundle.value.nodes[1].mesh[field] = {}
		"skin_upload": bundle.value.nodes[1].skin = {"native_upload":{}}
		_: bundle[field] = {}
	var keys := pool.templates.keys()
	var hits := int(pool.stats.template_hits)
	var label := field + (" cold" if keys.is_empty() else " cached")
	for staged in [false, true]:
		var model := Model.new()
		var accepted := model.begin_install(bundle, pool) if staged else model.install(bundle, pool)
		_check(not accepted and not model.failure.is_empty() and not model.installed
			and model.get_child_count() == 0 and model.parts.is_empty() and model.pick_surfaces.is_empty(),
			("begin_install " if staged else "install ") + label)
		if staged: model.cancel_install()
		model.free()
	_check(pool.model_template(bundle) == null and not pool.failure.is_empty(), "template " + label)
	var pending := {}
	var step := pool.model_template_step(bundle, pending, 1, 0)
	_check(step.get("status") == "failed" and not str(step.get("reason", "")).is_empty()
		and step.get("template") == null and pending.is_empty(), "template step " + label)
	pool.cancel_template_step(pending)
	_check(pool.templates.keys() == keys and pool.stats.template_hits == hits, "cache admitted " + label)

func _static_templates(bundle: Dictionary) -> void:
	if not _check(Assets.tile_reference_geometry(bundle) and bundle.value.nodes.size() == 3
			and bundle.value.nodes[1].name == "deck" and not bundle.value.nodes[1].mesh.indices.is_empty(),
			"expected stamped leaf with authored triangles"): return
	var pool := Pool.new()
	pool.cooperative_templates = true
	for method in ["geometry", "material", "begin_native_model"]:
		_check(not pool.has_method(method), "retired static draw method " + method)
	var fields := ["unstamped", "textures", "native_draw_cache", "_raster_upload_sidecar",
		"native_draw_buffers", "native_upload", "skin_upload"]
	for field in fields: _reject_static(pool, bundle, field)
	var template = pool.model_template(bundle)
	if _check(template != null and template.gameplay_geometry and pool.templates.size() == 1,
			"static leaf template " + pool.failure):
		for field in fields: _reject_static(pool, bundle, field)
		var pending := {}
		var cached := pool.model_template_step(bundle, pending, 1, 0)
		_check(cached.get("status") == "ready" and cached.get("template") == template
			and cached.get("created") == false and pending.is_empty(), "original template was replaced")
		pool.cancel_template_step(pending)
		for copy in 2:
			var model = template.create()
			_check(model != null and model.parts.size() == 3 and model.pick_surfaces.size() == 2
				and model.meshes.is_empty() and model.find_children("*", "VisualInstance3D", true, false).is_empty(),
				"static template placement " + str(copy))
			if is_instance_valid(model): model.free()
	pool.clear()
	_check(pool.templates.is_empty() and pool.hidden_hit_geometry.is_empty(), "static leaf cache retirement")

func _worker(world: World, catalog: Catalog) -> void:
	var service := Disconnected.new()
	world.add_child(service)
	service.configure(catalog)
	service.mesh_preparation_enabled = true
	_check(service.request("auditleaf", 2002, "actor-model", OPTIONS) < 0, "actor misuse accepted")
	_check(service.request("auditleaf", 2002, "static-model", {Assets.ALLOY_STATIC_GEOMETRY:false}) < 0,
		"disabled static geometry request accepted")
	for warm in [false, true]:
		var result := await _request(service, "auditleaf", OPTIONS)
		_check(result.get("error") == "" and result.get("memory_cache_hit", false) == warm and
			result.get(Assets.ALLOY_STATIC_GEOMETRY) == true and not result.has("textures") and
			not result.has("emitter_textures") and not result.value.has("rig_asset") and
			not result.value.has("animations"), "leaf terrain cache " + str(result.get("error")))
		_check(not result.get("timings", {}).has("mesh_preparation") and \
			not result.get("value", {}).get("nodes", []).any(func(row): return row.mesh.has("native_upload")),
			"Godot upload preparation on nested tile geometry")
		if warm and result.get("error") == "": _static_templates(result)
	service.contaminate = true
	var bad := await _request(service, "auditleaf", OPTIONS)
	_check(str(bad.get("error")).contains("ownership mismatch") and not bad.has("value") and
		not bad.has("textures"), "foreign texture bundle survived worker validation")
	_check(not service.forbidden, "Godot rendering work ran for a gameplay reference")
	service.free()

func _stage(world: World):
	var bundle := await _request(world.hub.assets, "audittile", OPTIONS)
	if not _check(bundle.get("error") == "", "tile request " + str(bundle.get("error"))): return null
	var template = world.pool.model_template(bundle)
	if not _check(template != null, "template " + world.pool.failure): return null
	var tile = template.create()
	if not _check(tile != null and tile.reference_graph != null and tile.meshes.is_empty()
			and tile.find_children("*", "VisualInstance3D", true, false).is_empty()
			and world.stage(tile), "support placement"):
		if is_instance_valid(tile) and tile.get_parent() == null: tile.free()
		return null
	return tile

func _refuse_unscoped(world: World, resource: String) -> void:
	var hub := world.hub
	var failed: int = hub.stats.failed
	var jobs: int = hub.stats.jobs
	var hits: int = hub.stats.cache_hits
	var published: int = hub.stats.published
	var keys := hub.prepared.keys()
	var listeners: int = hub.requests.get("tile/" + resource, []).size()
	var rejected := _listen(world, resource)
	_check(rejected.failure == "Unscoped model reference: " + resource and rejected.model68 == null
		and rejected.get_child_count() == 0 and hub.stats.failed == failed + 1
		and hub.stats.jobs == jobs and hub.stats.cache_hits == hits and hub.stats.published == published
		and hub.prepared.keys() == keys and not hub.requests.has(resource)
		and hub.requests.get("tile/" + resource, []).size() == listeners
		and hub.ready_for(rejected), "unscoped reference " + resource + " " + str(hub.snapshot()))
	rejected.free()

func _exercise(world: World, catalog: Catalog) -> void:
	world.add_child(world.terrain)
	world.add_child(world.hub)
	world.set_meta(&"native_reference_hub", world.hub)
	var hub := world.hub
	hub.configure(catalog, world.pool)
	_check(hub.assets.request("auditleaf", 2002, "static-model", OPTIONS) < 0, "unscoped geometry request")
	world.set_meta(&"alloy_world_output", true)
	await _worker(world, catalog)
	var tile = await _stage(world)
	if tile == null: return
	var first = tile.parts[1].get_node("native_reference")
	# An unscoped owner must not join the real tile's pending work.
	_refuse_unscoped(world, "auditmid")
	var canceled := _listen(world.terrain, "auditmid")
	hub._profile_process(0)
	canceled.retire()
	_check(not hub.ready_for(tile), "canceling one owner canceled its sibling")
	await _drain(hub)
	_check(not is_instance_valid(canceled.model68) and canceled.retired, "canceled owner published")
	_check(hub.stats.jobs == 2 and hub.stats.published == 2 and hub.stats.failed == 1
		and hub.prepared.size() == 2 and hub.prepared.has_all(["tile/auditmid", "tile/auditleaf"]),
		"reference job ownership " + str(hub.snapshot()))
	if not _check(first.model68 is Model, "terrain ownership"): return
	var second = first.model68.parts[2].get_node("native_reference")
	if not _check(second.model68 is Model, "nested model"): return
	var leaf = second.model68
	_check(leaf.global_position.is_equal_approx(Vector3(1, 3, -3)) and leaf.meshes.is_empty() and
		leaf.pick_surfaces.size() == 2 and leaf.find_children("*", "MeshInstance3D", true, false).is_empty(),
		"nested geometry or placement")
	_check(CameraQuery.reference_origin(second, world) == tile, "nested camera owner")
	var hit: Variant = CameraQuery._reference_hit(second, [1.125, 3.125, 4.0], [1.125, 3.125, 2.5])
	_check(hit is Array and is_equal_approx(hit[2], 3.0), "camera triangle " + str(hit))
	_check(world.admitted == [true, true], "nested support membership")
	var floor_hit := world.support.trace(world, [1.125, 3.125, 4.0], [1.125, 3.125, 1.0])
	_check(floor_hit.get("hit") == true and is_equal_approx(floor_hit.position[2], 2.0),
		"support surface " + str(floor_hit))

	# ASCII MDL does not provide binary subtype flags. Preserve the rejection.
	var start := Vector3(1.125, 4.0, -3.125)
	var finish := Vector3(1.125, 1.0, -3.125)
	var step := world.footsteps.trace(start, finish, 1, 0, 0)
	_check(not step.available and step.get("reason") == "Unsupported static collision Part subtype",
		"ASCII footstep scope " + str(step))
	var jobs: int = hub.stats.jobs
	_refuse_unscoped(world, "auditleaf")
	var hits: int = hub.stats.cache_hits
	var withdrawn := _listen(world.terrain, "auditleaf")
	withdrawn.retire()
	var again := _listen(tile.parts[1], "auditleaf")
	await _drain(hub)
	_check(hub.stats.jobs == jobs and hub.stats.cache_hits == hits + 2 and hub.stats.published == 3
		and withdrawn.model68 == null and again.model68 is Model and again.model68 != leaf
		and again.model68.meshes.is_empty() and again.model68.pick_surfaces.size() == 2
		and world.admitted == [true, true, true], "cached owner routing and cancellation")

	# Revalidate the original owner at publication even after a cache hit.
	var changed := _listen(tile.parts[1], "auditleaf")
	_check(not hub.ready_for(tile), "cached reference did not wait for publication")
	world.remove_meta(&"alloy_world_output")
	await _drain(hub)
	world.set_meta(&"alloy_world_output", true)
	_check(not changed.failure.is_empty() and changed.model68 == null and changed.get_child_count() == 0
		and hub.stats.failed == 3 and hub.stats.jobs == jobs and hub.stats.published == 3
		and hub.ready_for(tile), "lost owner published cached geometry " + str(hub.snapshot()))
	var absent := _listen(world.terrain, "auditabsent")
	_check(not absent.failure.is_empty() and absent.model68 == null and hub.stats.failed == 4 and
		hub.stats.jobs == jobs and hub.ready(), "missing nested model must fail explicitly")
	tile.free()
	var empty := world.footsteps.trace(start, finish, 0, 0, 0)
	_check(empty.available and not empty.hit, "footstep retained a retired tile")
	_check(not world.support.trace(world, [1.125, 3.125, 4.0], [1.125, 3.125, 1.0]).hit,
		"support retained a retired tile")

# Exercise the installed lightning model as a terrain reference. Its two
# anchors each own a physical fx_ref, sharing one asset preparation.
func _installed(install: String) -> void:
	var catalog := Catalog.new()
	if not _check(catalog.mount_key(install.path_join("data/nwn_base.key"), install, 1),
		"installed catalog " + catalog.failure): return
	var root_model := ROOT.replace("auditmid", "tde01_s17_01").replace("1 2 0", "5 5 0")
	catalog.install_development_entries({"audittile:2002":{"identity":"lightning", "bytes":root_model.to_ascii_buffer()}})
	var world := World.new()
	root.add_child(world)
	world.set_meta(&"alloy_world_output", true)
	world.add_child(world.terrain)
	world.add_child(world.hub)
	world.set_meta(&"native_reference_hub", world.hub)
	var hub := world.hub
	var service := Disconnected.new()
	hub.pool = world.pool
	hub.assets = service
	hub.add_child(service)
	service.configure(catalog)
	service.completed.connect(hub.completed)
	var tile = await _stage(world)
	if tile == null:
		hub.close()
		world.pool.clear()
		world.free()
		return
	var lightning = tile.parts[1].get_node("native_reference")
	await _drain(hub)
	var anchors := ["light_top", "light_bottom"]
	if _check(lightning.model68 is Model, "installed lightning " + str(hub.snapshot())):
		for part: Node3D in lightning.model68.parts:
			var anchor := str(part.get_meta("native_part_name", "")).to_lower()
			if anchor not in anchors: continue
			var child = part.get_node_or_null("native_reference")
			if _check(child is Reference and str(child.original_header.model).to_lower() == "fx_ref"
					and child.model68 is Model, "installed reference " + anchor):
				anchors.erase(anchor)
				var model = child.model68
				_check(model.parts.size() == 1 and model.meshes.is_empty() and model.pick_surfaces.is_empty()
					and model.parts[0].global_position.is_equal_approx(part.global_position),
					"installed dummy " + anchor)
	_check(anchors.is_empty() and not service.forbidden and hub.stats.jobs == 2 and hub.stats.published == 3
		and hub.stats.failed == 0, "installed fx_ref ownership " + str(hub.snapshot()))
	var start := Vector3(5.125, 9.0, -5.125)
	var finish := Vector3(5.125, -9.0, -5.125)
	var step := world.footsteps.trace(start, finish, 1, 0, 0)
	_check(step.get("hit") == true, "installed reference footstep " + str(step))
	tile.free()
	var empty := world.footsteps.trace(start, finish, 0, 0, 0)
	_check(empty.available and not empty.hit, "retired installed reference footstep " + str(empty))
	hub.close()
	world.pool.clear()
	world.free()
	if not _failed: print("Alloy installed fx_ref inputs verified")

func _run() -> void:
	var catalog := Catalog.new()
	var tga := PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])
	catalog.install_development_entries({
		"audittile:2002":{"identity":"tile", "bytes":ROOT.to_ascii_buffer()},
		"auditmid:2002":{"identity":"mid", "bytes":MID.to_ascii_buffer()},
		"auditleaf:2002":{"identity":"leaf", "bytes":LEAF.to_ascii_buffer()},
		"auditpaint:3":{"identity":"paint", "bytes":tga}})
	var world := World.new()
	root.add_child(world)
	await _exercise(world, catalog)
	world.hub.close()
	world.pool.clear()
	world.free()
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not install.is_empty(): await _installed(install)
	if not _failed: print("Alloy tile reference inputs verified")
	quit(1 if _failed else 0)
