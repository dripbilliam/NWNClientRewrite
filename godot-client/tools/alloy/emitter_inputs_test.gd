extends SceneTree

const Assets := preload("res://systems/native_data/asset_service.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const MODEL := """newmodel auditflame
setsupermodel auditflame NULL
classification EFFECT
beginmodelgeom auditflame
node dummy auditflame
  parent NULL
endnode
node emitter smoke
  parent auditflame
  texture auditatlas
  birthrate 8
endnode
endmodelgeom auditflame
donemodel auditflame
"""

# Leave the real worker, model parser, texture decoder and caches in place.
# A cold Alloy job must succeed even with the Godot atlas path unplugged.
class Disconnected extends "res://systems/native_data/asset_service.gd":
	func prepare_emitter_textures(_reader, _model: Dictionary, _cache_path: String) -> Dictionary:
		return {"error":"Godot emitter preparation reached from an Alloy world"}

var _failed := false

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy emitter test failed — " + label)
		_failed = true
	return ok

func _request(service: Assets, decoder: String, options: Dictionary, alloy: bool, warm := false) -> void:
	var received := {}
	var capture := func(id: int, value: Dictionary): received[id] = value
	service.completed.connect(capture)
	var ticket := service.request("auditflame", 2002, decoder, options)
	var until := Time.get_ticks_msec() + 15000
	while ticket >= 0 and not received.has(ticket) and Time.get_ticks_msec() < until:
		await process_frame
	service.completed.disconnect(capture)
	var result: Dictionary = received.get(ticket, {})
	if not _check(result.get("error", "no result") == "", decoder + " " + str(result.get("error", service.failure))): return
	_check(result.value.nodes.any(func(row): return row.get("emitter", {}).get("texture") == "auditatlas"),
		decoder + " preserved the source emitter node")
	var prepared: bool = result.get("emitter_textures", {}).get("auditatlas", {}).has("value")
	var dependency: bool = result.get("dependencies", []).any(func(row): return row.get("role") == "emitter")
	_check(prepared == (not alloy) and dependency == (not alloy), decoder + " atlas ownership")
	_check(not result.has("_alloy_emitter_model"), "private worker flag removed on delivery")
	if warm: _check(result.get("memory_cache_hit", false), decoder + " warmed bundle")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	# One shared catalog forces both renderer modes to contend for the same
	# decoded sources. The final bundles must remain distinct in both orders.
	var catalog := Catalog.new()
	var tga := PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])
	catalog.install_development_entries({
		"auditflame:2002":{"identity":"emitter-model", "bytes":MODEL.to_ascii_buffer()},
		"auditatlas:3":{"identity":"emitter-tga", "bytes":tga}})
	var world := Node3D.new()
	world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	var stream := Node.new()
	world.add_child(stream)
	var native := Disconnected.new()
	stream.add_child(native)
	var ui := Assets.new()
	stream.add_child(ui)
	var ordinary := Assets.new()
	root.add_child(ordinary)
	for service in [native, ordinary, ui]:
		service.configure(catalog)
	var forced := {Assets.ALLOY_EMITTER_OWNER:1}
	await _request(ordinary, "actor-model", forced, false)
	await _request(native, "actor-model", {}, true)
	await _request(native, "actor-model", {}, true, true)
	await _request(native, "static-model", {}, true)
	await _request(ordinary, "static-model", {}, false)
	await _request(native, "static-model", {}, true, true)
	await _request(ordinary, "actor-model", {}, false, true)
	await _request(ui, "actor-model", {"gui_texture_info":1, "icon_descriptor":["audit"]}, false)
	_check(native.alloy_emitter_stats == {"models":4, "emitter_models":4, "textures":0, "cache_hits":2},
		"fresh and warm world models were counted")
	_check(ordinary.alloy_emitter_stats.models == 0 and ui.alloy_emitter_stats.models == 0,
		"normal and UI requests stayed separate")
	native.retire_scope()
	_check(native.alloy_emitter_stats.models == 0 and world.get_meta(&"alloy_emitter_stats", {}).get("models") == 4,
		"world retains evidence from retired streams")
	world.free()
	ordinary.free()
	if not _failed: print("Alloy emitter inputs verified")
	quit(1 if _failed else 0)
