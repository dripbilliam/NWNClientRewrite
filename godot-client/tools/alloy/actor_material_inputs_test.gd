extends SceneTree

const Assets := preload("res://systems/native_data/asset_service.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const NATIVE := {"relevant_tracks":true, Assets.ALLOY_ACTOR_MATERIALS:true}
const MODEL := """newmodel auditbody
setsupermodel auditbody NULL
classification CHARACTER
beginmodelgeom auditbody
node dummy auditbody
  parent NULL
endnode
node trimesh cloth
  parent auditbody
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
endmodelgeom auditbody
donemodel auditbody
"""

# Observe real catalog lookups across worker forks. Neither a cold rig nor a
# cached one should open the authored bitmap, PLT or palette.
class ObservedCatalog extends Catalog:
	var guard := Mutex.new()
	var audit := {"lookups":0}

	func fork() -> RefCounted:
		var copy := super.fork()
		copy.guard = guard
		copy.audit = audit
		return copy

	func _binding(name: String, type: int) -> Dictionary:
		if name in ["auditpaint", "pal_skin01"]:
			guard.lock()
			audit.lookups += 1
			guard.unlock()
		return super._binding(name, type)

class CheckedAssets extends "res://systems/native_data/asset_service.gd":
	var corrupt := ""

	# Alter only the outgoing copy of a real cache hit.
	func publish_result(job: Dictionary, result: Dictionary) -> void:
		if not corrupt.is_empty() and result.get("memory_cache_hit", false):
			match corrupt:
				"unstamped": result.erase(ALLOY_ACTOR_MATERIALS)
				"wrong_type": result[ALLOY_ACTOR_MATERIALS] = 1
				"stale_skin", "stale_mesh", "missing_nodes":
					result.value = result.value.duplicate(true)
					if corrupt == "missing_nodes": result.value.erase("nodes")
					elif corrupt == "stale_skin": result.value.nodes[0].skin = {"native_upload": {}}
					else: result.value.nodes[0].mesh.native_draw_buffers = {}
				_: result[corrupt] = {}
		super.publish_result(job, result)

var _failed := false

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy actor materials failed — " + label)
		_failed = true
	return ok

func _refuse(service: Assets, model: String, options: Dictionary, decoder := "actor-model", type := 2002) -> void:
	var serial := service.serial
	var ticket := service.request(model, type, decoder, options)
	_check(ticket < 0 and not service.failure.is_empty() and service.serial == serial
		and service.running.is_empty() and service.pending.is_empty(),
		"expected immediate refusal for " + decoder + " " + str(options))

func _request(service: Assets, model: String, warm := false, fault := "") -> void:
	var received := {}
	var capture := func(id: int, result: Dictionary): received[id] = result
	service.completed.connect(capture)
	var ticket := service.request(model, 2002, "actor-model", NATIVE)
	var until := Time.get_ticks_msec() + 15000
	while ticket >= 0 and not received.has(ticket) and Time.get_ticks_msec() < until:
		await process_frame
	service.completed.disconnect(capture)
	var result: Dictionary = received.get(ticket, {})
	if not fault.is_empty():
		_check(str(result.get("error", "")).contains("ownership mismatch") and not result.has("value")
			and not result.has("textures") and not result.has(fault)
			and result.has("read_ms") and result.has("worker_ms"),
			"foreign cached bundle refused " + fault)
		return
	if not _check(result.get("error", "no result") == "", model + " " + str(result.get("error", service.failure))): return
	_check(bool(result.get("memory_cache_hit", false)) == warm, model + " cache ownership")
	_check(result.value.nodes.any(func(row): return row.mesh.get("textures", []) == ["auditpaint"] and row.mesh.indices.size() == 3),
		model + " keeps the authored MDL and pick geometry")
	_check(result.get(Assets.ALLOY_ACTOR_MATERIALS) == true, "native owner survives worker and cache")
	for field in ["textures", "dependencies", "emitter_textures", "enhanced_material_textures",
			"missing_textures", "_raster_upload_sidecar", "_initial_creature_environment_images", "native_draw_cache"]:
		_check(not result.has(field), "native worker emitted " + field)
	_check(not result.phases.has("raster_upload_preparation"), "no raster sidecar preparation")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var catalog := ObservedCatalog.new()
	var tga := PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])
	var palette := PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 0,1,1,0, 32,8])
	for index in 256:
		palette.append_array(PackedByteArray([index, 70, 140, 255]))
	var plt := "PLT V1  ".to_ascii_buffer()
	plt.resize(26)
	plt.encode_u32(16, 1)
	plt.encode_u32(20, 1)
	plt[24] = 30
	plt[25] = 0
	catalog.install_development_entries({
		"auditbody:2002":{"identity":"body", "bytes":MODEL.to_ascii_buffer()},
		"auditarm:2002":{"identity":"arm", "bytes":MODEL.replace("auditbody","auditarm").to_ascii_buffer()},
		"auditpaint:3":{"identity":"ordinary", "bytes":tga},
		"auditpaint:6":{"identity":"indexed", "bytes":plt},
		"pal_skin01:3":{"identity":"skin", "bytes":palette}})
	var world := Node3D.new()
	world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	var native := CheckedAssets.new()
	var shared := Assets.new()
	var ordinary := Assets.new()
	world.add_child(native)
	world.add_child(shared)
	root.add_child(ordinary)
	for service in [native, shared, ordinary]:
		service.configure(catalog)
	for method in ["model_raster", "_publish_enhanced_material_sources", "bind_item_palette", "preview_model_result"]:
		_check(not native.has_method(method) and not shared.get_script().get_script_method_list().any(
			func(row): return row.name == method), "retired model method " + method)
	for field in ["capture_preview_model_ticket", "raster_upload_preparation_enabled", "worker_texture_creation_enabled"]:
		_check(field not in native, "retired material switch " + field)
	_refuse(ordinary, "auditbody", NATIVE)
	_refuse(native, "auditbody", NATIVE, "static-model")
	_refuse(native, "auditpaint", {}, "reflection-map", 3)
	_refuse(native, "auditbody", {Assets.ALLOY_ACTOR_MATERIALS:true, "relevant_tracks":1})
	for flag in [false, 0, 1, "true", null]:
		_refuse(native, "auditbody", {Assets.ALLOY_ACTOR_MATERIALS:flag})
	for field in ["gui_texture_info", "icon_layers", "icon_descriptor", "plt_candidates", "palette_colors", "item_plt"]:
		var invalid := NATIVE.duplicate()
		invalid[field] = []
		_refuse(native, "auditbody", invalid)

	# The same catalog must neither warm nor lend an unowned model.
	var unowned := {"relevant_tracks":true}
	var dyed := {"plt_candidates":["auditpaint"], "palette_colors":[0,0,0,0,0,0,0,0,0,0]}
	_refuse(shared, "auditbody", unowned)
	await _request(native, "auditbody")
	await _request(native, "auditbody", true)
	await _request(native, "auditarm")
	_refuse(shared, "auditarm", unowned)
	_refuse(shared, "auditbody", unowned)
	_refuse(ordinary, "auditbody", dyed)
	_refuse(shared, "auditbody", dyed.merged({"gui_texture_info":1}))
	await _request(shared, "auditarm", true)
	for fault in ["unstamped", "wrong_type", "textures", "enhanced_material_textures", "native_draw_cache",
			"_raster_upload_sidecar", "_initial_creature_environment_images", "stale_skin", "stale_mesh", "missing_nodes"]:
		native.corrupt = fault
		await _request(native, "auditbody", true, fault)
	native.corrupt = ""
	await _request(native, "auditbody", true)
	_check(catalog.audit.lookups == 0, "actor worker looked up a material image")
	world.free()
	ordinary.free()
	if not _failed: print("Alloy actor material ownership verified")
	quit(1 if _failed else 0)
