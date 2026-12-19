extends RefCounted
# Stock Scene mode 0's static phase. Publication owns the ordered Part buckets.
# A footstep visits only the nodes selected by the shared stock BSP traversal.
const Bsp := preload("res://systems/native_render/visibility/bsp_collector.gd")
const Walker := preload("res://systems/native_render/native_support_bsp.gd")
const SceneHit := preload("res://systems/native_render/projectile_scene.gd")
const Tiles := preload("res://systems/native_render/stock_second_story_tiles.gd")
const Triangle := preload("res://systems/native_data/native_support_triangle.gd")

const UNAVAILABLE := {"available": false}
const NO_HIT := {"available": true, "position": null}
const REFERENCE_CHILD := 2147483647
var _topology: Bsp
var _walker: Walker
var _root_records: Dictionary
var _index_by_instance: Dictionary
var _pending_references: Dictionary
var _buckets: Dictionary
var _dirty := true
var _sealed_counts := Vector3i(-1, -1, -1)

func _init(topology: Bsp, walker: Walker) -> void:
	_topology = topology
	_walker = walker

func admit(key: Vector2i, instance: Node3D, tile_gob: bool = false) -> void:
	var id := instance.get_instance_id()
	if _root_records.get(key, {}).get("id") != id:
		withdraw(key)
	_root_records[key] = {"root": weakref(instance), "id": id, "tile_gob": tile_gob, "parts": [], "failure": ""}
	_index_by_instance[id] = key
	var cleanup := _root_exiting.bind(key, id)
	if not instance.tree_exiting.is_connected(cleanup):
		instance.tree_exiting.connect(cleanup, CONNECT_ONE_SHOT)
	_collect_root(key)

func _root_exiting(key: Vector2i, id: int) -> void:
	if _root_records.get(key, {}).get("id") == id:
		withdraw(key)

func withdraw(key: Vector2i) -> void:
	if not _root_records.has(key):
		return
	var id: int = _root_records[key].id
	_root_records.erase(key)
	_index_by_instance.erase(id)
	_pending_references.erase(id)
	_dirty = true

func reference_published(reference: Node3D, model: Node3D, bundle: Dictionary, pool) -> void:
	var root := reference.get_parent()
	while root != null and not _index_by_instance.has(root.get_instance_id()):
		root = root.get_parent()
	if root == null:
		return
	var id := root.get_instance_id()
	if not _pending_references.has(id):
		_pending_references[id] = {}
	var reference_id := reference.get_instance_id()
	_pending_references[id][reference_id] = {"model": weakref(model), "rows": bundle.get("value", {}).get("nodes"),
		"sha": str(bundle.get("sha256", "")), "pool": pool}
	var cleanup := _reference_exiting.bind(id, reference_id)
	if not reference.tree_exiting.is_connected(cleanup):
		reference.tree_exiting.connect(cleanup, CONNECT_ONE_SHOT)
	_collect_root(_index_by_instance[id])

func _reference_exiting(root_id: int, reference_id: int) -> void:
	if not _index_by_instance.has(root_id):
		return
	var publications: Dictionary = _pending_references.get(root_id, {})
	publications.erase(reference_id)
	_collect_root(_index_by_instance[root_id])

func _collect_root(key: Vector2i) -> void:
	_dirty = true
	var record: Dictionary = _root_records[key]
	record.parts = []
	var root: Node3D = record.root.get_ref()
	if not is_instance_valid(root) or root.is_queued_for_deletion() or not root.get("parts") is Array:
		record.failure = "Static placement does not retain its authored Parts"
		return
	var paths: Dictionary
	var marker := _walker._marker(root, root.parts) if record.tile_gob else ""
	if record.tile_gob and marker.is_empty():
		record.failure = "Selected tile Gob partition has no verified Part marker"
		return
	for part: Node3D in root.parts:
		var index := int(part.get_meta(&"native_part_index", -1))
		if index < 0 or index >= root.parts.size() or root.parts[index] != part:
			record.failure = "Static Part preorder is unavailable"
			return
		paths[index] = _walker._part_order(root.parts, index, marker)
	var physical: Array = root.meshes.duplicate()
	physical.append_array(root.pick_surfaces)
	for part: Node3D in physical:
		var metadata: Dictionary = part.get_meta(&"native_mesh_source", {})
		var index := int(metadata.get("part_index", -1))
		if not paths.has(index):
			record.failure = "Static physical Part index is unavailable"
			return
		if paths[index].is_empty():
			continue
		var geometry: Resource = part.mesh if part is MeshInstance3D else part.get_meta(&"native_pick_geometry", null)
		var failure := _collect_mesh(record.parts, part, geometry, metadata, paths[index])
		if not failure.is_empty():
			record.failure = failure
			return
	var graph: Variant = root.get("reference_graph")
	if graph != null:
		for row: Dictionary in graph.rows:
			var reference: Variant = row.get("helper")
			if reference == null:
				continue
			var part: Node3D = row.object
			var path: Array = paths[int(part.get_meta(&"native_part_index"))]
			if path.is_empty():
				continue
			var publication: Dictionary = _pending_references.get(record.id, {}).get(reference.get_instance_id(), {})
			if publication.is_empty() or not is_instance_valid(reference.get("model68")) or publication.model.get_ref() != reference.get("model68"):
				record.failure = "Static Part reference is not published in this scope"
				return
			var failure := _collect_reference(record.parts, path, publication, _pending_references[record.id])
			if not failure.is_empty():
				record.failure = failure
				return
	record.parts.sort_custom(Walker._before_in_flat_tree)
	record.failure = ""

func _collect_reference(parts: Array, anchor_path: Array, publication: Dictionary, references: Dictionary) -> String:
	var model: Node3D = publication.model.get_ref()
	var rows: Variant = publication.rows
	var direct: bool = model.get_meta(&"alloy_static_geometry", false)
	var rig: Variant = null if direct else model.get("rigs")
	if not rows is Array or (not direct and rig == null):
		return "Published reference has no authored Part owner"
	var model_parts: Array = [] if direct else rig.entities.get(0, {}).get("model_parts", [])
	if direct:
		if model.parts.size() != rows.size(): return "Published tile reference Part count differs from the source"
	elif model_parts.is_empty() or model_parts[0].size() != rows.size():
		return "Published reference Part indices differ from the source"
	var render_geometry: Dictionary
	for draw: MeshInstance3D in model.meshes:
		if draw.get_meta(&"native_source_model_index", -1) == 0:
			var index := int(draw.get_meta(&"native_source_part_index", -1))
			if render_geometry.has(index):
				return "Published reference has ambiguous render geometry"
			render_geometry[index] = draw.mesh
	var paths: Array
	for index in rows.size():
		var row: Dictionary = rows[index]
		var parent := int(row.parent)
		if parent < -1 or parent >= index or (parent < 0 and index != 0):
			return "Published reference preorder is unavailable"
		var path: Array = paths[parent].duplicate() if parent >= 0 else anchor_path.duplicate()
		path.append(index if parent >= 0 else REFERENCE_CHILD)
		paths.append(path)
		var part: Node3D = model.parts[index] if direct else rig.node_at(0, model_parts[0][index])
		if not is_instance_valid(part):
			return "Published reference Part is unavailable"
		if row.has("reference"):
			var child := part.get_node_or_null("native_reference")
			if child == null:
				return "Nested static reference has no published owner"
			var nested: Dictionary = references.get(child.get_instance_id(), {})
			if nested.is_empty() or not is_instance_valid(nested.model.get_ref()) or nested.model.get_ref() != child.get("model68"):
				return "Nested static reference has not been published"
			var error := _collect_reference(parts, path, nested, references)
			if not error.is_empty():
				return error
		var mesh: Dictionary = row.get("mesh", {})
		if mesh.is_empty() or mesh.get("collision_indices", mesh.get("indices", [])).is_empty():
			continue
		var metadata: Dictionary = part.get_meta(&"native_mesh_source", {})
		var geometry: Resource = part.get_meta(&"native_pick_geometry", null) if direct else render_geometry.get(index)
		if not direct and geometry == null and mesh.get("render") == false:
			geometry = publication.pool.hidden_geometry(publication.sha, index, mesh)
		var failure := _collect_mesh(parts, part, geometry, metadata, path)
		if not failure.is_empty():
			return failure
	return ""

func _collect_mesh(rows: Array, part: Node3D, geometry: Resource, metadata: Dictionary, path: Array) -> String:
	if metadata.get("native_tilefade_available") != true or not metadata.get("node_is_aabb") is bool:
		return "Authored static Part subtype or tilefade is unavailable"
	if int(metadata.native_tilefade) in [2, 4]:
		return ""
	var aabb: bool = metadata.node_is_aabb
	if not metadata.get("node_flags") is int:
		return "Authored static Part subtype is unavailable"
	var subtype := int(metadata.node_flags) & 0x3e0
	if subtype != (0x220 if aabb else 0x20):
		return "Unsupported static collision Part subtype"
	var data: Variant = geometry.get_meta(&"native_scene_geometry", null) if geometry != null else null
	if data == null or not data.get("indices") is PackedInt32Array or not data.get("vertices") is PackedFloat32Array:
		return "Original static Part faces are unavailable"
	if data.indices.is_empty():
		return ""
	var pose := part.global_transform
	if not pose.is_finite() or is_zero_approx(pose.basis.determinant()):
		return "Static Part transform is invalid"
	var index: int
	var bounds := AABB()
	if aabb:
		index = _topology.fit_sphere(SceneHit.native(pose.origin), 0.0)
	else:
		var pick: Variant = geometry.get_meta(&"native_pick_geometry") if geometry.has_meta(&"native_pick_geometry") else geometry
		if pick == null or not pick.get("vertices") is PackedVector3Array:
			return "Ordinary static Part vertex source is unavailable"
		var corners := Tiles.part_bounds(pick.vertices, pose)
		if corners.size() != 2:
			return "Invalid original static Part bounds"
		bounds = AABB(corners[0], corners[1] - corners[0])
		var low := Vector3(corners[0].x, -corners[1].z, corners[0].y)
		var high := Vector3(corners[1].x, -corners[0].z, corners[1].y)
		index = _topology.fit_part([low.x, low.y, low.z], [high.x, high.y, high.z])
	if index < 0:
		return "Original static Part could not be fitted to the BSP"
	rows.append({"order": path, "index": index, "aabb": aabb, "bounds": bounds, "node": weakref(part),
		"data": data, "source": metadata, "pose": pose, "inverse": pose.affine_inverse()})
	return ""

func trace(start: Vector3, finish: Vector3, tile_count: int, static_count: int, edge_count: int) -> Dictionary:
	var expected := Vector3i(tile_count, static_count, edge_count)
	if _dirty or _sealed_counts != expected:
		var failure := _assemble(expected)
		if not failure.is_empty():
			return {"available": false, "reason": failure}
	return _walker.trace_footstep_bsp(start, finish, _lanes_at, _hit_part)

func _assemble(expected: Vector3i) -> String:
	var counts := Vector3i.ZERO
	for key: Vector2i in _root_records:
		var record: Dictionary = _root_records[key]
		if not record.failure.is_empty():
			return record.failure
		counts[key.x] += 1
	if counts != expected:
		return "Ordered stock static population has not been published"
	_buckets.clear()
	var order := _root_records.keys()
	order.sort()
	for key: Vector2i in order:
		for part: Dictionary in _root_records[key].parts:
			var index: int = part.index
			if not _buckets.has(index):
				_buckets[index] = {"static_triangles": [], "aabb_parts": []}
			var bucket: Dictionary = _buckets[index]
			if part.aabb:
				bucket.aabb_parts = [part]
			else:
				bucket.static_triangles.append(part)
	_sealed_counts = counts
	_dirty = false
	return ""

func _lanes_at(index: int) -> Dictionary:
	var bucket: Dictionary = _buckets.get(index, {})
	# PartTrigger::HitCheckGeom (0x1400f06d0) requires bit 30. The
	# authored footstep ray clears that bit before entering Scene mode 0.
	return {"triggers": [], "static_triangles": bucket.get("static_triangles", []),
		"aabb_complete": true, "aabb_parts": bucket.get("aabb_parts", [])}

func _hit_part(lane: StringName, part: Dictionary, start: Vector3, finish: Vector3, mask: int) -> Dictionary:
	var node: Node3D = part.node.get_ref()
	if not is_instance_valid(node) or node.is_queued_for_deletion() or node.global_transform != part.pose:
		return UNAVAILABLE
	if lane == &"static_triangle":
		var bounds: AABB = part.bounds
		if start.x < bounds.position.x or start.x > bounds.end.x or start.z < bounds.position.z or start.z > bounds.end.z:
			return NO_HIT
	var inverse: Transform3D = part.inverse
	var result := Triangle.nearest(part.data, SceneHit.native(inverse * start),
		SceneHit.native(inverse * finish), part.source, mask)
	if result.get("available") != true:
		return UNAVAILABLE
	if not result.hit:
		return NO_HIT
	return {"available": true, "position": part.pose * SceneHit.engine(result.position)}
