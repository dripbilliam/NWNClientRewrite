extends RefCounted

const AreaLight = preload("res://systems/native_render/stock_shadow_area_light.gd")
const Helper := &"NwnStockShadowMesh"
const NativeToGodot := Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3.ZERO)

var _tiles := {}
var _topology := {}
var _retired := false
var placement_revision := 0

static func supported() -> bool:
	return ClassDB.class_exists(Helper)

func admit_tile(index: int, placement: Node3D, model: Dictionary, source_sha: String, parts: PackedInt32Array) -> void:
	if _retired or not is_instance_valid(placement) or not placement.is_inside_tree():
		return
	if source_sha.length() != 64 or not model.has("model_bytes") or not model.has("raw_bytes"):
		return
	var id := placement.get_instance_id()
	if _tiles.get(index, {}).get("id") == id:
		return
	var physical: Array = placement.get("parts")
	if physical.size() != model.nodes.size() or placement.get("reference_graph") != null:
		return
	var rows := []
	var tile_min := INF
	for part_index in parts:
		var row: Dictionary = model.nodes[part_index]
		var mesh: Dictionary = row.mesh
		if mesh.is_empty():
			continue
		var part: Node3D = physical[part_index]
		if not is_instance_valid(part) or not placement.is_ancestor_of(part):
			return
		var bounds := _bounds(mesh)
		if bounds.is_empty():
			return
		var pose := NativeToGodot.inverse() * part.global_transform * NativeToGodot
		var world_bounds: AABB = pose * bounds.value
		tile_min = minf(tile_min, world_bounds.position.z)
		var topology: Dictionary = mesh.get("stock_shadow", {})
		if not topology.get("casts_shadow", false) or topology.get("beaming", false):
			continue
		var identity := source_sha + ":" + str(part_index)
		var geometry = _topology.get(identity)
		if geometry == null:
			geometry = ClassDB.instantiate(Helper)
			if geometry == null or not geometry.configure(topology.faces, mesh.vertices, Vector3.ZERO):
				return
			_topology[identity] = geometry
		rows.append({"part_index": part_index, "part_name": row.name, "world_bounds": world_bounds,
			"pose": pose, "geometry": geometry})
	if not rows.is_empty() and not is_finite(tile_min):
		return
	_tiles[index] = {"id": id, "rows": rows, "world_z_clip": minf(tile_min, 0.0) - 0.1,
		"builder_key": [], "projected": []}
	placement_revision += 1
	placement.tree_exiting.connect(_withdraw.bind(index, id), CONNECT_ONE_SHOT)

func placement_ids() -> Dictionary:
	var result := {}
	if not _retired:
		for index: int in _tiles:
			result[index] = _tiles[index].id
	return result

func packet(lights: AreaLight.FrameInput, builder_id: int, first_id: int, visible_tiles: PackedInt32Array,
		near: Plane, far: Plane, flip: bool) -> Dictionary:
	if _retired or lights == null or builder_id == 0 or builder_id != first_id:
		return {}
	var light: AreaLight.LightPart
	for item: AreaLight.LightPart in lights.lights:
		if item.id == builder_id:
			light = item
			break
	if light == null or light.radius < 1000.0 or not light.shadow_enabled or light.ambient_only:
		return {}
	var check_plane := far if flip else near
	if not check_plane.is_finite() or check_plane.normal.is_zero_approx():
		return {}
	var source: Vector3 = light.position + Vector3(0.0, 0.0, light.vertical_displacement)
	if not source.is_finite():
		return {}
	var key := [builder_id, source, light.radius]
	var buckets := {9: [], 10: []}
	for index in visible_tiles:
		if not _tiles.has(index):
			continue
		var tile: Dictionary = _tiles[index]
		if tile.builder_key != key:
			_rebuild(tile, key, light, source)
		for row: Dictionary in tile.projected:
			buckets[bucket_for_bounds(row.world_bounds, check_plane, flip)].append(row)
	return {"world": lights.world_id, "generation": lights.generation, "builder_id": builder_id,
		"first_mode_one_id": first_id, "buckets": buckets}

func _rebuild(tile: Dictionary, key: Array, light: AreaLight.LightPart, source: Vector3) -> void:
	tile.builder_key = key
	tile.projected = []
	for row: Dictionary in tile.rows:
		var pose: Transform3D = row.pose
		var local := part_light_input(pose, source, light.radius)
		var volume: Dictionary = row.geometry.project_static(local)
		if volume.is_empty():
			continue
		tile.projected.append({"part_index": row.part_index, "part_name": row.part_name, "world_bounds": row.world_bounds,
			"model_to_world": pose, "projection_input": local, "world_z_clip": tile.world_z_clip,
			"vertices": volume.vertices, "indices": volume.indices})

static func part_light_input(pose: Transform3D, source: Vector3, radius: float) -> Vector3:
	# PartProjection::Init 0x1400a2c30: directional light skips the translation.
	var relative := source if radius > 1000.0 else source - pose.origin
	return pose.basis.orthonormalized().inverse() * relative

static func bucket_for_bounds(bounds: AABB, plane: Plane, flip: bool) -> int:
	for index in 8:
		if plane.distance_to(bounds.get_endpoint(index)) > 0.0:
			return 10 - int(flip)
	return 9 + int(flip)

static func _bounds(mesh: Dictionary) -> Dictionary:
	if not mesh.get("native_bounds_valid", false):
		return {}
	var source: Dictionary = mesh.native_bounds
	return {"value": AABB(Vector3(source.min[0], source.min[1], source.min[2]),
		Vector3(source.max[0] - source.min[0], source.max[1] - source.min[1], source.max[2] - source.min[2]))}

func _withdraw(index: int, id: int) -> void:
	if _tiles.get(index, {}).get("id") == id:
		_tiles.erase(index)
		placement_revision += 1

func retire() -> void:
	_retired = true
	placement_revision += 1
	_tiles.clear()
	_topology.clear()
