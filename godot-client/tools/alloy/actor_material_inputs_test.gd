extends SceneTree

const Assets := preload("res://systems/native_data/asset_service.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const NATIVE := {"relevant_tracks":true, "alloy_actor_materials":true}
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

# Leave the actual worker, geometry, rig and caches connected. Any use of
# the Godot actor material paths must make a cold or warm request fail.
class Disconnected extends "res://systems/native_data/asset_service.gd":
	var corrupt := ""

	func model_raster(_reader, _job: Dictionary, _name: String, _fetch_sampler: bool = true) -> Dictionary:
		return {"raster":{"error":"Alloy actor called Godot model_raster"}}

	func _publish_enhanced_material_sources(_job: Dictionary, result: Dictionary) -> void:
		result.error = "Alloy actor called Godot enhanced material publication"

	func publish_result(job: Dictionary, result: Dictionary) -> void:
		if result.get("memory_cache_hit", false):
			match corrupt:
				"unstamped": result.erase(ALLOY_ACTOR_MATERIALS)
				"textures": result.textures = {}
		super.publish_result(job, result)

class PublicationProbe extends RefCounted:
	var calls := 0
	func stock_plt_shader_enabled() -> bool:
		calls += 1
		return true
	func raster_upload_preparation_active() -> bool:
		calls += 1
		return true
	func needs_initial_creature_environment_images() -> bool:
		calls += 1
		return true

var _failed := false

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy actor materials failed — " + label)
		_failed = true
	return ok

func _request(service: Assets, model: String, options: Dictionary, expected_type: int, warm := false) -> void:
	var received := {}
	var capture := func(id: int, result: Dictionary): received[id] = result
	service.completed.connect(capture)
	var ticket := service.request(model, 2002, "actor-model", options)
	var until := Time.get_ticks_msec() + 15000
	while ticket >= 0 and not received.has(ticket) and Time.get_ticks_msec() < until:
		await process_frame
	service.completed.disconnect(capture)
	var result: Dictionary = received.get(ticket, {})
	if expected_type < 0:
		_check(str(result.get("error", "")).contains("ownership mismatch") and not result.has("textures")
			and result.has("read_ms") and result.has("worker_ms"),
			"foreign cached bundle refused")
		return
	if not _check(result.get("error", "no result") == "", model + " " + str(result.get("error", service.failure))): return
	_check(bool(result.get("memory_cache_hit", false)) == warm, model + " cache ownership")
	_check(result.value.nodes.any(func(row): return row.mesh.get("textures", []) == ["auditpaint"] and row.mesh.indices.size() == 3),
		model + " keeps the authored MDL and pick geometry")
	if expected_type == 0:
		_check(result.get("alloy_actor_materials") == true, "native owner survives worker and cache")
		for field in ["textures", "dependencies", "emitter_textures", "enhanced_material_textures", "missing_textures"]:
			_check(not result.has(field), "native worker emitted " + field)
		_check(not result.phases.has("raster_upload_preparation"), "no raster sidecar preparation")
	else:
		var image: Dictionary = result.get("textures", {}).get("auditpaint", {}).get("value", {})
		_check(not result.has("alloy_actor_materials") and image.get("type") == expected_type,
			model + " preserved the Godot raster or PLT")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var catalog := Catalog.new()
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
	var native := Disconnected.new()
	var shared := Assets.new()
	var ordinary := Assets.new()
	world.add_child(native)
	world.add_child(shared)
	root.add_child(ordinary)
	for service in [native, shared, ordinary]:
		service.configure(catalog)
	var probe := PublicationProbe.new()
	native.completion_pool = probe
	native.raster_upload_preparation_enabled = true
	native.worker_texture_creation_enabled = true
	_check(ordinary.request("auditbody", 2002, "actor-model", NATIVE) == -1, "no Alloy actor outside its world")
	_check(native.request("auditbody", 2002, "static-model", NATIVE) == -1, "no static model borrowing")
	for field in ["gui_texture_info", "icon_layers", "icon_descriptor", "plt_candidates", "palette_colors", "item_plt"]:
		var invalid := NATIVE.duplicate()
		invalid[field] = []
		_check(native.request("auditbody", 2002, "actor-model", invalid) == -1, "reject mixed ownership for " + field)
	native.capture_preview_model_ticket = true
	_check(native.request("auditbody", 2002, "actor-model", NATIVE) == -1, "preview cannot claim native materials")
	native.capture_preview_model_ticket = false

	# Exercise both load orders. A non-creature in the same world shares the
	# emitter policy and differs from the native job only in material ownership.
	var ordinary_options := {"relevant_tracks":true}
	var dyed := {"plt_candidates":["auditpaint"], "palette_colors":[0,0,0,0,0,0,0,0,0,0]}
	await _request(shared, "auditbody", ordinary_options, 3)
	await _request(native, "auditbody", NATIVE, 0)
	await _request(native, "auditbody", NATIVE, 0, true)
	await _request(native, "auditarm", NATIVE, 0)
	await _request(shared, "auditarm", ordinary_options, 3)
	await _request(shared, "auditbody", ordinary_options, 3, true)
	await _request(ordinary, "auditbody", dyed, 6)
	await _request(shared, "auditbody", dyed.merged({"gui_texture_info":1}), 6)
	for fault in ["unstamped", "textures"]:
		native.corrupt = fault
		await _request(native, "auditbody", NATIVE, -1)
	_check(probe.calls == 0, "Godot palette, environment and upload preparation stayed disconnected")
	world.free()
	ordinary.free()
	if not _failed: print("Alloy actor material ownership verified")
	quit(1 if _failed else 0)
