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

# Contaminate only the outgoing result of a real cache hit. Never modify
# the shared model or the store that a subsequent request will read.
class StaleBundle extends "res://systems/native_data/asset_service.gd":
	func publish_result(job: Dictionary, result: Dictionary) -> void:
		if result.get("memory_cache_hit", false):
			result.emitter_textures = {"auditatlas":{}}
		super.publish_result(job, result)

var _failed := false

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy emitter test failed — " + label)
		_failed = true
	return ok

func _request(service: Assets, decoder: String, options: Dictionary, warm := false) -> void:
	var received := {}
	var capture := func(id: int, value: Dictionary): received[id] = value
	service.completed.connect(capture)
	var ticket := service.request("auditflame", 2002, decoder, options)
	var until := Time.get_ticks_msec() + 15000
	while ticket >= 0 and not received.has(ticket) and Time.get_ticks_msec() < until:
		await process_frame
	service.completed.disconnect(capture)
	var result: Dictionary = received.get(ticket, {})
	if service is StaleBundle:
		_check(str(result.get("error", "")).contains("Godot emitter texture bundle")
			and not result.has("emitter_textures") and not result.has("value"), "rejected stale emitter atlas")
		return
	if not _check(result.get("error", "no result") == "", decoder + " " + str(result.get("error", service.failure))): return
	var owner := Assets.ALLOY_ACTOR_MATERIALS if decoder == "actor-model" else Assets.ALLOY_STATIC_GEOMETRY
	_check(result.get(owner) == true and not result.has("textures"), decoder + " lost model ownership")
	var emitter: Dictionary = result.value.nodes[1].get("emitter", {})
	_check(emitter.get("texture") == "auditatlas" and emitter.get("birthrate") == 8,
		decoder + " preserved the authored emitter")
	_check(not result.has("emitter_textures") and not result.get("textures", {}).has("auditatlas")
		and not result.get("dependencies", []).any(func(row): return row.get("role") == "emitter" or row.get("name") == "auditatlas"),
		decoder + " handed the emitter atlas to Godot")
	_check(not result.has("_alloy_emitter_model"), "private worker flag removed on delivery")
	_check(result.get("memory_cache_hit", false) == warm, decoder + " wrong model cache scope")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	# A deliberately unreadable atlas must not affect any MDL consumer.
	# All requests use one catalog and its real worker caches.
	var catalog := Catalog.new()
	catalog.install_development_entries({
		"auditflame:2002":{"identity":"emitter-model", "bytes":MODEL.to_ascii_buffer()},
		"auditatlas:3":{"identity":"invalid-atlas", "bytes":PackedByteArray([1, 2, 3])}})
	var world := Node3D.new()
	world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	var stream := Node.new()
	world.add_child(stream)
	var native := Assets.new()
	stream.add_child(native)
	var ui := Assets.new()
	stream.add_child(ui)
	var ordinary := Assets.new()
	root.add_child(ordinary)
	var stale := StaleBundle.new()
	stream.add_child(stale)
	for service in [native, ordinary, ui, stale]:
		service.configure(catalog)
		_check(not service.has_method("prepare_emitter_textures"), "legacy atlas decoder is still available")
	var actor := {"relevant_tracks":true, Assets.ALLOY_ACTOR_MATERIALS:true}
	var forged := {"alloy_emitter_owner":1, Assets.MODEL_SCOPE:true}
	_check(ordinary.request("auditflame", 2002, "actor-model", actor.merged(forged)) < 0,
		"caller forged a world owner")
	_check(native.request("auditflame", 2002, "actor-model", forged) < 0,
		"caller omitted the native actor stamp")
	await _request(native, "actor-model", actor)
	await _request(stale, "actor-model", actor)
	await _request(native, "actor-model", actor, true)
	var geometry := {Assets.ALLOY_STATIC_GEOMETRY:true}
	await _request(native, "static-model", geometry)
	_check(ordinary.request("auditflame", 2002, "static-model", {}) < 0, "unscoped static worker")
	await _request(native, "static-model", geometry, true)
	_check(ordinary.request("auditflame", 2002, "actor-model", {}) < 0, "unscoped actor cache lookup")
	_check(ui.request("auditflame", 2002, "gui-icon-v1", {}) == -1, "retired icon decoder")
	_check(ui.request("auditflame", 2002, "actor-model", {"icon_descriptor":["audit"]}) == -1, "retired icon request")
	_check(ui.request("auditflame", 2002, "actor-model", {"gui_texture_info":1}) < 0,
		"GUI borrowed an actor cache entry")
	_check(ordinary.serial == 0 and ui.serial == 0 and native.serial == 4 and stale.serial == 1,
		"unowned actor reached the worker queue")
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
