extends SceneTree

const Assets := preload("res://systems/native_data/asset_service.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const TILE := {Assets.ALLOY_STATIC_GEOMETRY:true}
const MODEL := """newmodel audittile
setsupermodel audittile NULL
classification TILE
beginmodelgeom audittile
node dummy audittile
  parent NULL
endnode
node dummy audittilea
  parent audittile
endnode
node trimesh deck
  parent audittilea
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
node emitter smoke
  parent audittilea
  texture auditatlas
  birthrate 8
endnode
endmodelgeom audittile
newanim AnimLoop01 audittile
  length 1
  transtime 0
  animroot audittilea
  node trimesh deck
    parent audittilea
    positionkey 2
      0 0 0 0
      1 1 0 0
  endnode
  node emitter smoke
    parent audittilea
    birthratekey 2
      0 8
      1 12
  endnode
doneanim AnimLoop01 audittile
donemodel audittile
"""

# Keep the real model and cache workers. No other decoder or rig builder
# should be reachable for a physical terrain model.
class Disconnected extends "res://systems/native_data/asset_service.gd":
	var corrupt := ""
	var rig_calls := 0

	func decode(bytes: PackedByteArray, type: int, decoder: String, cache_path: String, store=null,
			immutable_source: bool=false, known_sha: String="") -> Dictionary:
		if type != 2002 or decoder != TILE_GEOMETRY_DECODER:
			return {"error":"Alloy terrain used an unexpected decoder " + decoder}
		var result := super.decode(bytes, type, decoder, cache_path, store, immutable_source, known_sha)
		if type == 2002 and corrupt == "fresh" and result.has("value"):
			result.value = result.value.duplicate()
			result.value.animations = []
		return result

	func actor_data(_reader, _name: String, _bytes: PackedByteArray, _cache_path: String, _ancestors: Array,
			_relevant_nodes: Variant=null, _known_sha: String="", _prepared_source: Dictionary={},
			_retain_shadow_topology: bool=false, _compact_inherited: bool=false) -> Dictionary:
		return {"error":"Alloy terrain called actor_data"}

	func attach_shared_rig(_job: Dictionary, result: Dictionary, _phases: Dictionary) -> void:
		rig_calls += 1
		result.error = "Alloy terrain requested a shared rig"

	func rig_data(_model: Dictionary, _sources: Array, _cache_path: String) -> Dictionary:
		rig_calls += 1
		return {}

	func publish_result(job: Dictionary, result: Dictionary) -> void:
		if result.get("memory_cache_hit", false) and not corrupt.is_empty():
			result.value = result.value.duplicate()
			match corrupt:
				"unstamped": result.erase(ALLOY_STATIC_GEOMETRY)
				"rig": result.value.rig_asset = {}
				"clips": result.value.animations = []
				"sources": result.animation_sources = []
				"mesh", "skin":
					# Never mutate the shared worker cache while testing rejection.
					result.value.nodes = result.value.nodes.duplicate(true)
					var part: Dictionary = result.value.nodes[2]
					if corrupt == "mesh": part.mesh.native_upload = {}
					else: part.skin = {"native_upload":{}}
		super.publish_result(job, result)

var _failed := false

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy tile animation inputs failed — " + label)
		_failed = true
	return ok

func _request(service: Assets, model: String, options: Dictionary, warm := false, refusal := "") -> void:
	var received := {}
	var capture := func(id: int, value: Dictionary): received[id] = value
	service.completed.connect(capture)
	var ticket := service.request(model, 2002, "static-model", options)
	var until := Time.get_ticks_msec() + 15000
	while ticket >= 0 and not received.has(ticket) and Time.get_ticks_msec() < until:
		await process_frame
	service.completed.disconnect(capture)
	var result: Dictionary = received.get(ticket, {})
	if not refusal.is_empty():
		_check(str(result.get("error", "")).contains(refusal) and not result.has("value"), refusal)
		return
	if not _check(result.get("error", "no result") == "", model + " " + str(result.get("error", service.failure))): return
	_check(bool(result.get("memory_cache_hit", false)) == warm, model + " cache isolation")
	var data: Dictionary = result.value
	_check(data.nodes.any(func(row): return row.get("emitter", {}).get("texture") == "auditatlas"),
		"retained the authored emitter node")
	_check(data.nodes.any(func(row): return row.get("mesh", {}).get("textures", []) == ["auditpaint"] and \
		row.mesh.indices.size() == 3 and row.mesh.vertices.size() == 9),
		"retained the original triangle and authored bitmap name")
	if options.has(Assets.ALLOY_STATIC_GEOMETRY):
		_check(result.get(Assets.ALLOY_STATIC_GEOMETRY) == true \
			and not result.has("textures") and not result.has("emitter_textures"), "CX tile and emitter ownership")
		_check(not data.nodes.any(func(row): return row.mesh.has("native_upload") or row.get("skin", {}).has("native_upload")) \
			and not result.get("timings", {}).has("mesh_preparation"), "Godot mesh or skin upload prepared")
		for field in ["animations", "native_ascii_preparation", "rig_asset"]:
			_check(not data.has(field), "unexpected Godot " + field)
		_check(not result.has("animation_sources") and not result.has("animation_view_identity") and
			not result.phases.has("shared_rig_preparation"), "no clip sources or rig work")
	else:
		_check(result.get("textures", {}).get("auditpaint", {}).has("value") and \
			data.nodes.any(func(row): return row.mesh.get("native_upload", {}).has("pick_bounds")),
			"ordinary static model retains material and upload preparation")
		var clips: Array = data.get("animations", [])
		_check(not result.has(Assets.ALLOY_STATIC_GEOMETRY) and data.has("rig_asset") and clips.size() == 1 and
			clips[0].name == "animloop01" and clips[0].tracks.size() == 1 and clips[0].emitter_tracks.size() == 1,
			"ordinary static-model still prepares the rig and both tracks")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var catalog := Catalog.new()
	var tga := PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])
	catalog.install_development_entries({
		"audittile:2002":{"identity":"tile", "bytes":MODEL.to_ascii_buffer()},
		"auditdeck:2002":{"identity":"deck", "bytes":MODEL.replace("audittile","auditdeck").to_ascii_buffer()},
		"auditfresh:2002":{"identity":"fresh", "bytes":MODEL.replace("audittile","auditfresh").to_ascii_buffer()},
		"auditpaint:3":{"identity":"paint", "bytes":tga},
		"auditatlas:3":{"identity":"atlas", "bytes":tga}})
	var world := Node3D.new()
	world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	var native := Disconnected.new()
	var other := Assets.new()
	var ordinary := Assets.new()
	world.add_child(native)
	world.add_child(other)
	root.add_child(ordinary)
	for service in [native, other, ordinary]:
		service.configure(catalog)
		service.mesh_preparation_enabled = true
	_check(ordinary.request("audittile", 2002, "static-model", TILE) == -1, "outside Alloy world")
	_check(native.request("audittile", 2002, "actor-model", TILE) == -1, "actor claiming terrain")
	_check(native.request("audittile", 2002, "static-model", TILE.merged({"gui_texture_info":1})) == -1,
		"GUI claiming terrain")
	_check(native.request("audittile", 2002, "static-model", TILE.merged({Assets.ALLOY_STATIC_GEOMETRY:1}, true)) == -1,
		"invalid ownership flag")
	_check(native.request("audittile", 2002, "static-model", {Assets.ALLOY_STATIC_GEOMETRY:false}) == -1,
		"disabled static geometry request")
	_check(native.request("audittile", 2002, "static-model", TILE.merged({"stock_retained_shadow_topology":true})) == -1,
		"Godot shadow topology request")
	# Same catalog and emitter owner, with and without the terrain option.
	# Reverse the order on a second model to expose decoder-cache crossover.
	await _request(other, "audittile", {})
	await _request(native, "audittile", TILE)
	await _request(native, "audittile", TILE, true)
	await _request(native, "auditdeck", TILE)
	await _request(other, "auditdeck", {})
	await _request(other, "audittile", {}, true)
	await _request(ordinary, "audittile", {})
	await _request(ordinary, "audittile", {}, true)
	for fault in ["unstamped", "rig", "clips", "sources", "mesh", "skin"]:
		native.corrupt = fault
		await _request(native, "audittile", TILE, true, "ownership mismatch")
	native.corrupt = "fresh"
	await _request(native, "auditfresh", TILE, false, "Unexpected Godot rendering data")
	native.corrupt = ""
	await _request(native, "auditfresh", TILE)
	await _request(native, "audittile", TILE, true)
	_check(native.rig_calls == 0, "Godot rig helpers stayed disconnected")
	world.free()
	ordinary.free()
	if not _failed: print("Alloy tile animation inputs verified")
	quit(1 if _failed else 0)
