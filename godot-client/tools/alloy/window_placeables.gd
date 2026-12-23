extends RefCounted

# Offline window fixture only. The live client obtains its object list and
# light state from the server. Keep the normal appearance and lamp owners here.
const Gff := preload("res://systems/native_data/gff_document.gd")
const Objects := preload("res://systems/native_render/object_stream.gd")
const Lights := preload("res://systems/native_render/placeable_lights.gd")
const FIRST_ID := 1001
const PLACEMENTS := 80
const LAMPS := 48

static func publish(tree: SceneTree, world, presenter, catalog, area_name: String) -> String:
	if area_name not in ["dense_a", "dense_b"] or not tree.root.disable_3d or world.get_tree() != tree \
			or not world.get_meta(&"alloy_world_output", false) or world.closed or world.retiring \
			or presenter._owner_id != world.get_instance_id() or presenter._generation != world.generation:
		return "Window placeables require an active offline DensePerf Alloy world"
	var data: PackedByteArray = catalog.get_resource(area_name, 2023)
	if not catalog.failure.is_empty(): return catalog.failure
	var parser := Gff.new()
	var git := parser.parse(data, "GIT ")
	if not parser.failure.is_empty(): return parser.failure
	var entries: Variant = git.root.get("Placeable List")
	if not entries is Array or entries.size() != PLACEMENTS: return "Unexpected DensePerf GIT placeable count"
	var lights: Lights = world.placeable_lights
	if not is_instance_valid(lights) or presenter._placeable_lights != lights:
		return "Missing bound placeable light owner"
	var deadline := Time.get_ticks_msec() + 60000
	if not is_instance_valid(lights.assets):
		lights.configure(world, catalog.fork(), "", [])
	while not lights.requests.is_empty() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	if not lights.requests.is_empty() or not lights.errors.is_empty() or not lights.tables.has_all(["placeables", "lightcolor"]):
		return "DensePerf light tables unavailable " + str(lights.snapshot())

	var rows := []
	for i in entries.size():
		var id: int = FIRST_ID + i
		if world.desired.has(id) or world.instances.has(id): return "Duplicate DensePerf fixture ID " + str(id)
		var entry: Dictionary = entries[i]
		if entry.get("Tag", "") != "prop_" + area_name.right(1) + "_" + str(i): return "Unexpected DensePerf GIT tag in " + area_name
		if not entry.has_all(["Appearance", "X", "Y", "Z", "Bearing", "Static", "Useable", "AnimationState"]) \
				or entry.Static != 0 or entry.AnimationState != 0 or entry.has("Animation"):
			return "Unexpected DensePerf placeable state at GIT index " + str(i)
		var point := Vector3(entry.X, entry.Y, entry.Z)
		var bearing := float(entry.Bearing)
		if not point.is_finite() or not is_finite(bearing): return "Invalid DensePerf placement " + str(i)
		var appearance := int(entry.Appearance)
		# The original placeable constructor starts on. GetLightIsOn also
		# requires a numeric LightColor row, including a valid row zero.
		var lit := bool(entry.get("LightState", 1)) and not Lights.definition(
			lights.tables.placeables, lights.tables.lightcolor, appearance).is_empty()
		rows.append({"id":id, "areaId":world.area_id, "objectType":9, "nativeLifetime":id, "clientKnownLifetime":id,
			"replicated":{"appearance":appearance, "position":[point.x, point.y, point.z],
				"orientation":{"yaw":rad_to_deg(bearing)}, "field264":bool(entry.Useable),
				"animation":entry.AnimationState, "lightOn":lit}})

	var before: Dictionary = world.pool.stats.duplicate()
	world.receive_delta(rows, [], world.controlled_id)
	var keys := {}
	for row in rows:
		if not world.desired.has(row.id): return "DensePerf placement refused " + str(row.id)
		keys[row.id] = world.desired[row.id].key
	# The offline fixture has no network area-admission handshake. Reserve
	# the same keyed ObjectStream batch as the ordinary world.
	var stream := Objects.new()
	stream.publication_keys = keys
	stream.admission_parent = world
	stream.entry_publication_allowed = world.can_publish_entry_object.bind(-1)
	stream.recover_invalid_visuals = world.recover_invalid_visuals
	world.add_child(stream)
	stream.configure(catalog, world.pool, rows, world.area_id, "")
	world.batches.append({"owner":stream, "actors":false, "keys":keys})
	while not world.batches.is_empty() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
		if not tree.root.disable_3d or world.closed or world.retiring: return "Window placeable world changed"
		world._profile_process(0.0)
		if not world.stats.errors.is_empty() or not world.failed_objects.is_empty():
			return "DensePerf placement failed " + str([world.stats.errors, world.failed_objects])
	if not world.batches.is_empty(): return "DensePerf placeable admission timed out"
	if not presenter._sync_props(world): return presenter._fault
	var error := lights.publish_alloy(world.generation, presenter._placed)
	if not error.is_empty(): return error
	var retained := 0
	for row in rows:
		var owner: Node3D = world.instances.get(row.id)
		if not is_instance_valid(owner) or not presenter.owns_prop(row.id, owner):
			return "Missing CX placeable " + str(row.id)
		if lights._attached.get(row.id, false) != row.replicated.lightOn:
			return "Incorrect attached light on " + str(row.id)
		if owner.pick_surfaces.is_empty() or not owner.meshes.is_empty(): return "Missing gameplay-only prop " + str(row.id)
		for child in owner.find_children("*", "MeshInstance3D", true, false):
			if (child as MeshInstance3D).mesh != null: retained += 1
	var state: Dictionary = presenter.stats()
	var owners := lights.snapshot()
	if not presenter._fault.is_empty(): return presenter._fault
	if state.props != PLACEMENTS or state.placeableLights != LAMPS or owners.alloy_lamps != LAMPS \
			or owners.alloy_pending != 0 or owners.count != LAMPS or lights.has_method("install_light") \
			or not lights.find_children("*", "Node3D", true, false).is_empty():
		return "Incorrect DensePerf placement or lighting ownership " + str([state.props, state.placeableLights, owners])
	var pool: Dictionary = world.pool.stats
	print("ALLOY window DensePerf props=", state.props, " lamps=", state.placeableLights,
		" Godot 3D disabled=", tree.root.disable_3d, " retained Godot mesh instances=", retained,
		" new Godot meshes=", pool.meshes_created - before.meshes_created,
		" materials=", pool.materials_created - before.materials_created,
		" textures=", pool.textures_created - before.textures_created)
	if retained != 0 or pool.meshes_created != before.meshes_created or pool.materials_created != before.materials_created \
			or pool.textures_created != before.textures_created: return "Godot prop rendering still active"
	return ""
