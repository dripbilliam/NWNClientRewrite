extends "res://tools/alloy/object_reference_inputs_check.gd"

const CheckedPool := preload("res://tools/alloy/actor_install_inputs_test.gd").CheckedPool

# Count catalog lookups across the production worker forks. During the native
# rig passes, make the authored raster unavailable to any old material path.
class CheckedCatalog extends Catalog:
	var guard := Mutex.new()
	var audit := {"blocked":false, "lookups":0}

	func fork() -> RefCounted:
		var copy := super.fork()
		copy.guard = guard
		copy.audit = audit
		return copy

	func _binding(name: String, type: int) -> Dictionary:
		if name == "auditpaint":
			guard.lock()
			audit.lookups += 1
			var blocked: bool = audit.blocked
			guard.unlock()
			if blocked: return {}
		return super._binding(name, type)

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy prop material inputs failed — " + label)
		_failed = true
	return ok

func _catalog() -> Catalog:
	var catalog := CheckedCatalog.new()
	var clips := ""
	for clip in ["on", "off", "closed", "opening1", "opened1"]:
		clips += """newanim %s auditpanel
  length 1
  transtime 0
  animroot auditpanel
  node trimesh rhand
    parent auditpanel
    positionkey 2
      0 1 2 3
      1 2 2 3
  endnode
doneanim %s auditpanel
""" % [clip, clip]
	var model := SOURCE.replace("auditactor", "auditpanel").replace("donemodel", clips + "donemodel")
	var entries := {
		"auditpanel:2002":{"identity":"panel", "bytes":model.to_ascii_buffer()},
		"auditpaint:3":{"identity":"paint", "bytes":PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])}}
	for table in ["placeables", "genericdoors", "doortypes"]:
		entries[table + ":2017"] = {"identity":table, "bytes":"2DA V2.0\n\n ModelName\n0 auditpanel\n".to_ascii_buffer()}
	catalog.install_development_entries(entries)
	return catalog

func _check_rig(instance: Actor, native: bool, staged: bool) -> void:
	if not _check(instance.installation_complete and instance.rigs != null and instance.meshes.size() == 1,
			"incomplete animated object " + instance.failure): return
	_check((instance.installation_steps > 0) == staged, "wrong installer")
	_check(instance.get_meta(Objects.MODEL_RESREF_META, "") == "auditpanel"
		and not instance.has_meta(&"native_creature_model_plan"), "lost one-piece model identity")
	var mesh: MeshInstance3D = instance.meshes[0]
	var geometry = mesh.get_meta(&"native_pick_geometry", null)
	_check(geometry != null and geometry.indices.size() == 3 and mesh.has_meta(&"native_pick_shape") != native, "pick shape ownership")
	_check(instance.actor_alpha.models.has(0) and instance.actor_alpha.endpoints.is_empty() == native,
		"wrong disclosure state or material enrollment")
	if native:
		_check(mesh.mesh == null and mesh.material_override == null and mesh.layers == 0
			and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Godot draw or shadow survived")
	else:
		_check(mesh.mesh != null and mesh.material_override != null and mesh.layers != 0, "Godot material missing")
	if instance is Door:
		_check(instance.rigs.clip_length(instance.object_id, 22) > 0 and instance.received_state == 0, "door rest")
		instance.observe_door({"doorOpenState":1})
		_check(instance.pending_rest == 50 and instance.remaining > 0 and instance.door_stats.transitions == 1,
			"lost door opening clip")
		instance._process(2.0)
		_check(instance.pending_rest == -1 and instance.door_stats.missing_clips.is_empty(), "door open rest")
	else:
		_check(instance.rigs.clip_length(instance.object_id, 73) > 0 and instance.received_animation == 73, "on clip")
		instance.observe_placeable({"animation":74})
		_check(instance.received_animation == 74 and instance.placeable_stats.plays == 2, "off clip")

func _reject(stream: Objects, packet: Dictionary, staged: bool) -> void:
	for field in ["stock_dynamic_shadow_topology", "stock_static_gob_shadow", "stock_bow_shadow_source_revision"]:
		var options := {"alloy_actor_materials":true}
		options[field] = true
		_check(stream.assets.request("auditpanel", 2002, "actor-model", options) < 0
			and stream.assets.failure.contains(field), "accepted shadow preparation " + field)
	for issue in ["unstamped", "textures", "native_draw_cache", "missing placement"]:
		var bad := packet.duplicate()
		var instance := Door.new()
		instance.alloy_object_references = true
		if issue != "missing placement": instance.set_meta(Objects.MODEL_RESREF_META, "auditpanel")
		if issue == "unstamped": bad.erase(Assets.ALLOY_ACTOR_MATERIALS)
		elif issue != "missing placement": bad[issue] = {}
		var accepted := instance.begin_install_door(bad, stream.pool, 42, {}) if staged else instance.install_door(bad, stream.pool, 42, {})
		_check(not accepted and not instance.failure.is_empty() and instance.rigs == null and instance.actor_alpha == null
			and instance.meshes.is_empty(), "foreign rig bundle " + issue)
		instance.free()

func _publish(catalog: CheckedCatalog, native: bool, staged: bool, mixed: bool, warm: bool) -> void:
	var world := World.new()
	root.add_child(world)
	if native: world.set_meta(&"alloy_world_output", true)
	var pool := CheckedPool.new()
	world.pool = pool
	pool.picking = true
	pool.cooperative_templates = staged
	pool.blocked = native
	catalog.audit.blocked = pool.blocked
	catalog.audit.lookups = 0
	world.add_child(world.hub)
	world.set_meta(&"native_reference_hub", world.hub)
	world.hub.configure(catalog, pool)
	var stream := Objects.new()
	stream.admission_parent = world
	world.add_child(stream)
	var rows := [
		{"id":8,"areaId":1,"objectType":9,"replicated":{"position":[0,0,0],"appearance":0,"animation":73}},
		{"id":9,"areaId":1,"objectType":10,"replicated":{"position":[0,0,0],"genericType":0,"doorOpenState":0}}]
	# The same MDL can also be the static root of another placement.
	if mixed:
		rows.append({"id":7,"areaId":1,"objectType":9,"staticState":{"id":7,"appearance":0,"position":[2,2,0],"orientation":[0,1,0]}})
		if staged: rows.reverse()
	for row in rows: world.desired[row.id] = {"object":row}
	world.instances = stream.instances
	stream.configure(catalog, pool, rows, 1, "")
	var packets := []
	stream.assets.completed.connect(func(_id: int, packet: Dictionary):
		if packet.resource_name == "auditpanel": packets.append(packet))
	await _drain(stream, world.hub)
	if _check(stream.instances.get(8) is Placeable and stream.instances.get(9) is Door, "rig publication"):
		for id in [8, 9]: _check_rig(stream.instances[id], native, staged)
	if mixed and _check(stream.instances.has(7) and not stream.instances[7] is Actor, "static root lost"):
		var root_prop: Node3D = stream.instances[7]
		if native:
			_check(root_prop.meshes.is_empty() and root_prop.pick_surfaces.size() == 1, "static gameplay geometry")
		else:
			_check(not root_prop.meshes.is_empty() and root_prop.meshes[0].mesh != null, "missing static Godot mesh")
	var owners := 0
	for result: Dictionary in packets:
		if result.get(Assets.ALLOY_ACTOR_MATERIALS) == true:
			owners += 1
			for field in ["textures", "dependencies", "enhanced_material_textures", "emitter_textures", "missing_textures",
					"native_draw_cache", "_raster_upload_sidecar", "_initial_creature_environment_images"]:
				_check(not result.has(field), "native worker published " + field)
			if not mixed: _reject(stream, result, staged)
		elif native:
			_check(mixed and Assets.tile_reference_geometry(result), "static worker produced render data")
		else:
			_check(result.get("textures", {}).has("auditpaint"), "missing ordinary raster")
		if not mixed: _check(bool(result.get("memory_cache_hit", false)) == warm, "wrong cache owner")
	_check(owners == int(native) and packets.size() == (2 if mixed and native else 1), "wrong model groups")
	if pool.blocked:
		_check(catalog.audit.lookups == 0 and pool.material_calls == 0 and pool.texture_calls == 0,
			"native installer accessed Godot raster, material or texture")
	elif not native:
		_check((warm or catalog.audit.lookups > 0) and pool.material_calls > 0 and pool.texture_calls > 0,
			"ordinary material controls did not run")
	stream.close()
	stream.free()
	world.hub.close()
	pool.clear()
	world.free()
	await process_frame

func _run() -> void:
	for staged in ([true] if Template.configured_recipe() else [false, true]):
		var catalog := _catalog() as CheckedCatalog
		# Warm both cache owners in opposite order on the two installers.
		for native in [staged, not staged]:
			await _publish(catalog, native, staged, false, false)
			await _publish(catalog, native, staged, false, true)
		await _publish(catalog, true, staged, true, true)
		await _publish(catalog, false, staged, true, true)
	if not _failed: print("Alloy prop material inputs verified")
	quit(1 if _failed else 0)
