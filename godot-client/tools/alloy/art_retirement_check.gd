extends SceneTree

# Isolated data-only check of the installed gameplay rig and static geometry caches.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Prework = preload("res://systems/native_asset_prework.gd")
const Store = preload("res://systems/native_data/prework_store.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const ACTOR := "pmh0"
const STATIC_MODEL := "ctl_btn_x"
var catalog := Catalog.new()
var work := Prework.new()
var directory := ""
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func _completed(_id: int, result: Dictionary, received: Array) -> void:
	for key in ["value", "bytes", "textures", "prework_inputs", "animation_sources", "_raster_upload_sidecar"]:
		if result.has(key): failures.append("Worker exposed " + key)
	received.append(result.get("resource_name", ""))

func _prepare(cancel: bool, expected: Array) -> Dictionary:
	if not work.start(catalog, directory, false):
		failures.append("Could not start model preparation " + work.state.message)
		return {}
	var received := []
	if not work.service.status_only or not work.service.prework_write:
		failures.append("Expected status-only preparation")
	work.service.completed.connect(_completed.bind(received))
	if cancel: work.cancel()
	var deadline := Time.get_ticks_msec() + 20000
	while work.state.active and Time.get_ticks_msec() < deadline:
		await process_frame
	if work.state.active or work.inflight() or work.service != null:
		failures.append("Preparation did not release its workers")
		work.close()
	if received != expected: failures.append("Unexpected worker completions " + str(received))
	return work.state.duplicate(true)

func _saved_models() -> Dictionary:
	var keys := {}
	for file in DirAccess.get_files_at(work.store.directory):
		if not file.ends_with(".bin"): continue
		var key: String = file.get_basename()
		var bundle: Dictionary = work.store.load_entry(key, catalog)
		var actor: bool = bundle.get(Assets.ALLOY_ACTOR_MATERIALS) == true
		var tag: String = Assets.ALLOY_ACTOR_MATERIALS if actor else Assets.ALLOY_STATIC_GEOMETRY
		var name := ACTOR if actor else STATIC_MODEL
		if bundle.get(tag) != true or bundle.has(Assets.ALLOY_STATIC_GEOMETRY if actor else Assets.ALLOY_ACTOR_MATERIALS) \
				or keys.has(name) or bundle.get("sha256") != Store.Cache.digest(catalog.get_resource(name, 2002)):
			failures.append("Unexpected saved model ownership for " + name)
			continue
		keys[name] = key
		for field in ["textures", "missing_textures", "dependencies", "enhanced_material_textures", "emitter_textures",
				"native_draw_cache", "_raster_upload_sidecar", "_initial_creature_environment_images"]:
			if bundle.has(field): failures.append(name + " retained " + field)
		var model: Dictionary = bundle.get("value", {})
		if model.get("nodes", []).is_empty() or (actor and model.get("rig_asset", {}).is_empty()) \
				or (not actor and not Assets.tile_reference_geometry(bundle)):
			failures.append("Incomplete gameplay source for " + name)
		for node in model.get("nodes", []):
			var mesh: Dictionary = node.get("mesh", {})
			if mesh.has("native_upload") or mesh.has("native_draw_buffers") or node.get("skin", {}).has("native_upload"):
				failures.append("Godot upload in saved " + name)
	if not keys.has_all([ACTOR, STATIC_MODEL]): failures.append("Missing saved model")
	return keys

func _run() -> void:
	root.add_child(work)
	if not catalog.mount_install(OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")):
		print("Missing installation ", catalog.failure)
		quit(2)
		return
	if catalog.has_method("ui_asset_owner") or "icons" in work or "packet_files" in work:
		failures.append("Retired icon owner or capture queue")
	var scratch := DirAccess.create_temp("alloy-art-retirement")
	if scratch == null:
		quit(2)
		return
	directory = scratch.get_current_dir()
	work.set_workers(1)
	work.extra_variants = [
		Prework.model_request(ACTOR, true),
		Prework.model_request(STATIC_MODEL, false),
		{"name":ACTOR, "type":2002, "decoder":"actor-model", "options":{"relevant_tracks":true}},
		{"name":STATIC_MODEL, "type":2002, "decoder":"static-model", "options":{}},
		{"name":ACTOR, "type":2002, "decoder":"actor-model", "options":{
			"relevant_tracks":true, Assets.ALLOY_ACTOR_MATERIALS:true, "texture_overrides":{}}}
	]
	var cold := await _prepare(false, [ACTOR, STATIC_MODEL])
	var saved := _saved_models()
	var warm := await _prepare(false, [ACTOR, STATIC_MODEL])
	if cold.get("saved") != 2 or cold.get("total") != 2 or cold.get("failed") != 0:
		failures.append("Cold " + str(cold))
	if warm.get("reused") != 2 or warm.get("total") != 2 or warm.get("failed") != 0:
		failures.append("Warm " + str(warm))
	for first in [ACTOR, STATIC_MODEL]:
		var stopped := await _prepare(true, [first])
		if stopped.get("completed") != 1 or stopped.get("reused") != 1 or stopped.get("failed") != 0:
			failures.append("Cancellation " + str(stopped))
		work.extra_variants.reverse()
	if _saved_models() != saved: failures.append("Cancellation changed saved keys")
	work.close()
	work.free()
	catalog.invalidate()
	if failures.is_empty():
		print("Installed model prework saved two, reused two, cancelled after one in both orders. No icon renderer or model uploads.")
	else:
		print(failures)
	quit(0 if failures.is_empty() else 1)
