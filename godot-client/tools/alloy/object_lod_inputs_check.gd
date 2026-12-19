extends "res://tools/alloy/object_reference_inputs_check.gd"

const EXTENSION := "res://tools/alloy/alloy.gdextension"
const LodOwner := preload("res://systems/native_render/native_model_lod_instance.gd")

class LodWorld extends World:
	var terrain := Node3D.new()
	var settings_reads := 0

	func preferences() -> Dictionary:
		settings_reads += 1
		return {"enabled":true, "scale":1.0}

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy object LOD inputs failed — " + label)
		_failed = true
	return ok

# The ordinary Godot selector needs serialized MDL bounds. Use a real
# binary MDL containing one triangular mesh at a distinct size per tier.
func _triangle(resref: String, side: float) -> PackedByteArray:
	var node := 232
	var face := node + 112 + 512
	var raw := 12 + face + 32
	var bytes := PackedByteArray()
	bytes.resize(raw + 36)
	bytes.encode_u32(4, raw - 12)
	bytes.encode_u32(8, 36)
	bytes.encode_u32(84, node)
	bytes.encode_u32(88, 1)
	bytes.encode_float(12 + 164, 1.0)
	for i in resref.length():
		bytes[20+i] = resref.unicode_at(i)
		bytes[12+node+32+i] = resref.unicode_at(i)
	bytes.encode_u32(12+node+108, 33)
	var mesh := 12 + node + 112
	bytes.encode_u32(mesh+8, face)
	bytes.encode_u32(mesh+12, 1)
	bytes.encode_float(mesh+32, side)
	bytes.encode_float(mesh+36, side)
	bytes.encode_float(mesh+44, side)
	bytes.encode_u32(mesh+100, 1)
	bytes.encode_u32(mesh+108, 1)
	bytes[mesh+436] = 3
	bytes.encode_u16(mesh+448, 3)
	bytes.encode_u32(mesh+468, 0xffffffff)
	bytes.encode_u32(mesh+472, 0xffffffff)
	bytes.encode_float(12+face+8, 1.0)
	for i in 3: bytes.encode_u16(12+face+26+2*i, i)
	bytes.encode_float(raw+12, side)
	bytes.encode_float(raw+28, side)
	return bytes

func _catalog() -> Catalog:
	var catalog := Catalog.new()
	var data := {
		"auditstored:2002":_triangle("auditstored", 1.0),
		"auditmid:2002":_triangle("auditmid", 2.0),
		"auditfar:2002":_triangle("auditfar", 3.0),
		"audita:2078":"auditshape\n3 auditmid\n6 auditfar\n",
		"auditbfile:2078":"auditshape\n7 auditmid\n9 auditfar\n",
		"auditanim:2078":"auditmoving\n3 auditmid\n6 auditfar\n",
		"auditdoor:2078":"auditgate\n3 auditmid\n6 auditfar\n",
		"auditdetail:2078":"auditmoving\n3 auditmid\n6 auditfar\n",
		"auditbody:2078":"auditmoving\n3 auditmid\n6 auditfar\n",
		"auditswd_001:2078":"auditblade\n3 auditmid\n6 auditfar\n",
		"auditbad:2078":"absentroot\n3 auditmid\n6 auditfar\n",
		"placeables:2017":"2DA V2.0\n\n ModelName\n0 audita\n1 auditb\n2 auditanim\n3 auditbad\n",
		"genericdoors:2017":"2DA V2.0\n\n ModelName\n0 auditdoor\n",
		"doortypes:2017":"2DA V2.0\n\n ModelName\n0 auditdoor\n",
		"auditpaint:3":PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])
	}
	for name in ["auditmoving", "auditdoor", "auditgate", "auditdetail", "auditblade", "auditbad"]:
		var source := SOURCE.replace("auditactor", name)
		if name in ["auditdoor","auditgate"]: source = source.replace("CHARACTER", "DOOR")
		if name == "auditblade": source = source.replace("rhand", "blade")
		data[name+":2002"] = source
	var entries := {}
	for key: String in data:
		var raw: Variant = data[key]
		entries[key] = {"identity":key, "bytes":raw.to_ascii_buffer() if raw is String else raw}
	catalog.install_development_entries(entries)
	_check(catalog.apply_resource_alias("S", 2078, "auditb", "auditbfile"), "LOD alias")
	_check(catalog.apply_resource_alias("S", 2078, "auditbfile", "absentlod"), "second LOD alias")
	_check(catalog.apply_resource_alias("S", 2002, "auditshape", "auditstored"), "primary alias")
	_check(catalog.apply_resource_alias("S", 2002, "auditstored", "absentmdl"), "second MDL alias")
	return catalog

func _tiers(prop: Node3D, near_distance: int, far_distance: int) -> void:
	var selector := prop.get_meta(LodOwner.META_OWNER, null) as LodOwner
	if not _check(selector != null, "missing ordinary Godot selector"): return
	_check(selector.thresholds == PackedFloat32Array([near_distance, far_distance]), "authored thresholds")
	for pair in [[near_distance, 0], [near_distance+1, 1], [far_distance+1, 2], [0, 0]]:
		selector.select_distance(pair[0]*pair[0], true, 1.0)
		_check(selector.current_tier == pair[1], "Godot selection " + str(pair))

func _reference(parent: Node3D) -> Reference:
	var helper := Reference.new()
	helper.origin_resource = "auditbase"
	helper.original_header = {"model":"auditdetail"}
	parent.add_child(helper)
	return helper

func _placements(world: LodWorld, catalog: Catalog, native: bool, staged: bool) -> void:
	var stream := Objects.new()
	stream.admission_parent = world
	world.add_child(stream)
	var rows := [
		{"id":7,"areaId":1,"objectType":9,"staticState":{"id":7,"appearance":0,"position":[0,0,0],"orientation":[0,1,0]}},
		{"id":8,"areaId":1,"objectType":9,"replicated":{"position":[3,0,0],"appearance":1}},
		{"id":9,"areaId":1,"objectType":9,"replicated":{"position":[0,0,0],"appearance":2,"animation":73}},
		{"id":10,"areaId":1,"objectType":10,"replicated":{"position":[0,0,0],"genericType":0,"doorOpenState":0}}]
	for row in rows: world.desired[row.id] = {"object":row}
	world.instances = stream.instances
	if staged: stream.stock_model_lod_preferences = world.preferences
	stream.configure(catalog, world.pool, rows, 1, "")
	var completed := []
	stream.assets.completed.connect(func(_id: int, packet: Dictionary): completed.append(packet.resource_name))
	await _drain(stream, world.hub)
	_check((stream._stock_lod_requests == null) == native, "Godot request owner")
	_check(stream.stock_model_lod_preferences.is_valid() != native, "Godot preference connection")
	_check((world.settings_reads == 0) == native, "unexpected threshold settings reads")
	for model in ["audita", "auditb", "auditanim", "auditmid", "auditfar"]:
		_check(completed.has(model) != native, "Godot request " + model + " " + str(completed))
	for id in [7,8,9,10]:
		var instance: Node3D = stream.instances.get(id)
		if not _check(instance != null, "object " + str(id)): continue
		var original: String = ["audita","auditb","auditanim","auditdoor"][id-7]
		_check(instance.get_meta(Objects.MODEL_RESREF_META, "") == original, "lost logical name " + original)
		if native: _check(not instance.has_meta(LodOwner.META_OWNER), "Godot selector survived on " + original)
		if id < 9:
			_check(instance.get_meta(&"native_model_name", "") == "auditshape", "wrong physical primary")
			if not native: _tiers(instance, 3 if id == 7 else 7, 6 if id == 7 else 9)
		elif id == 9:
			_check(instance is Placeable and instance.primary_resource_name == "auditmoving"
				and instance.received_animation == 73, "animated placeable")
		else:
			_check(instance is Door and instance.primary_resource_name == ("auditgate" if native else "auditdoor")
				and instance.received_state == 0, "door")
		var cpu_only: bool = native and id < 9
		if cpu_only: _check(instance.meshes.is_empty(), "Godot static meshes survived on " + original)
		var surfaces: Array = instance.pick_surfaces if cpu_only else instance.meshes
		var pick: Variant = surfaces[0].get_meta(&"native_pick_geometry", null) if surfaces.size() else null
		_check(pick != null and pick.indices.size() == 3, "lost gameplay triangle " + original)
	if native and stream.instances.has(7):
		var child := _reference(stream.instances[7])
		var inline := _reference(world.terrain)
		await _drain(stream, world.hub)
		for ref in [child, inline]:
			var primary := "auditmoving" if ref == child else "auditdetail"
			_check(ref.model68 is Model and ref.model68.get_meta(&"native_model_name", "") == primary
				and ref.model68.pick_surfaces.size() == 1 and ref.model68.meshes.is_empty(), "reference " + primary)
		inline.free()
		# The selected companion names a missing primary despite a matching
		# requested .mdl. No ordinary load or alternate is allowed to rescue it.
		_check(stream._request_model("auditbad", false) < 0 and stream.assets.failure.contains("absentroot"),
			"missing level zero accepted")
		for id in [7,9]:
			var stale := {"model":"foreign","placement":{"id":id,"object":rows[id-7]},"bundle":{"stock_model_lod":{}}}
			stream.queue.append(stale)
		stream.done = false
		stream._profile_process(0.0)
		_check(stream.stats.object_failures.size() == 2 and stream._stock_lod_publication == null
			and stream._stock_animated_lod_publication == null, "foreign Godot bundles accepted")
	stream.close()
	stream.free()
	await process_frame

func _pieces(world: LodWorld, catalog: Catalog) -> void:
	var stream := Creatures.new()
	stream.admission_parent = world
	stream.pool = world.pool
	stream.catalog = catalog
	world.add_child(stream)
	stream.assets = Assets.new()
	stream.add_child(stream.assets)
	stream.assets.configure(catalog)
	stream.assets.completed.connect(stream.prepared)
	stream.tables = {"appearance":{"orderedRows":[{"RACE":"auditbody","MODELTYPE":"F"}]},
		"baseitems":{"orderedRows":[{"ItemClass":"auditswd","ModelType":"0","DefaultModel":"auditbad"}]}}
	stream._plan_object({"objectType":5,"id":42,"replicated":{"position":[0,0,0]},
		"appearance":{"appearance":0,"equipment":[{"slot":16,"item":{"baseItem":0,"parts":[1]}}]}})
	await _drain(stream, world.hub)
	if _check(stream.actors.has(42), "actor publication"):
		var actor: Actor = stream.actors[42]
		var plan: Array = stream.alloy_creature_models.get(42, [])
		_check(not actor.has_meta(&"native_creature_model_plan") and
			plan.all(func(row: Dictionary) -> bool: return not row.has("bundle")), "node or decoded asset owns the model plan")
		_check(plan.size() == 2 and plan[0].model == "auditbody" and plan[1].model == "auditswd_001",
			"native piece identity")
		_check(actor.model_names == ["auditmoving", "auditblade"] and actor.meshes.size() == 2
			and not actor.has_meta(LodOwner.META_OWNER), "actor and equipment primary")
		_check(actor.physical_part("rhand") != null and actor.equipment_part(16, "blade") != null, "physical parts")
	stream.close()
	stream.free()
	await process_frame

func _run() -> void:
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		_check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK, "load extension")
	if not _check(ClassDB.class_has_method(&"NwnAlloy", &"primary_model"), "primary_model registration"):
		quit(1)
		return
	# Scene-thread primary lookup must also work before CX begin_area.
	var catalog := _catalog()
	for native in [false, true]:
		for staged in ([true] if Template.configured_recipe() else [false, true]):
			var world := LodWorld.new()
			root.add_child(world)
			world.add_child(world.terrain)
			if native: world.set_meta(&"alloy_world_output", true)
			world.set_meta(Objects.STOCK_LOD_PREFERENCES_SCOPE, world.preferences)
			world.pool.picking = true
			world.pool.cooperative_templates = staged
			world.add_child(world.hub)
			world.set_meta(&"native_reference_hub", world.hub)
			world.hub.configure(catalog, world.pool)
			await _placements(world, catalog, native, staged)
			if native: await _pieces(world, catalog)
			world.hub.close()
			world.pool.clear()
			world.free()
	if not _failed: print("Alloy object LOD inputs verified")
	quit(1 if _failed else 0)
