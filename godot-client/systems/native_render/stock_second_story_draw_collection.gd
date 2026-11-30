extends Node

signal source_admitted(index: int, placement_id: int, candidates: Dictionary)
signal source_retired(index: int, placement_id: int)

const Tiles := preload("res://systems/native_render/stock_second_story_tiles.gd")
const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
const TileAdmission := preload("res://systems/native_render/native_tile_model_lod_admission.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")

var state := Tiles.new()
var _terrain: WeakRef
var _generation := -1
var _tiles: Dictionary = {}
var _parts: Dictionary = {}
var _unavailable: Dictionary = {}
var _claim_revision := 0
var _read_claim_revision := -1
var _claimed_parts: Dictionary = {}
var _cull_source: Array[Dictionary] = []
var _cull_revision := -1
var _cull_groups: Array[Dictionary] = []

# Attach after the area opens and before its first tile is placed. This
# preserves the authored collapse input while AreaStream still owns the model
# bundle. BSP visitation and renderer bucket execution are separate owners.
func watch(terrain: Node3D) -> bool:
	if _terrain != null or not is_instance_valid(terrain) or terrain.closed or not terrain.native_order_active() or terrain.static_scenery_mode != "individual" or not terrain.instances.is_empty(): return false
	_terrain = weakref(terrain)
	_generation = terrain.generation
	terrain.tile_part_source_ready.connect(_accept)
	return true

func _current() -> Node3D:
	var terrain: Node3D = _terrain.get_ref() if _terrain != null else null
	if not is_instance_valid(terrain) or terrain.closed or terrain.is_queued_for_deletion() or terrain.generation != _generation: return null
	return terrain

func _accept(index: int, placement: Node3D, model: Dictionary, selected_tile_gob: bool) -> void:
	var terrain := _current()
	if terrain == null or not is_instance_valid(placement) or terrain.instances.get(index) != placement: return
	var placement_id := placement.get_instance_id()
	if _tiles.get(index,{}).get("placement_id",-1) == placement_id: return
	_remove(index)
	_unavailable.erase(index)
	var named_gob := selected_tile_gob or TileAdmission.named_gob_marker(model, 0) >= 0
	var partition := TileAdmission.partition_active_parts(model, named_gob)
	if partition.is_empty() or model.nodes.any(func(part: Dictionary) -> bool: return part.has("reference")):
		_mark_unavailable(index, placement)
		return
	var endpoints := {}
	for part: Node3D in placement.meshes + placement.pick_surfaces:
		var source: Dictionary = part.get_meta("native_mesh_source", {})
		if source.get("part_index") is int:
			endpoints[source.part_index] = part
	var ordered: Array[Node3D] = []
	for source_index: int in partition.static_parts:
		var part: Node3D = endpoints.get(source_index)
		if is_instance_valid(part): ordered.append(part)
	var captured := Tiles.capture_parts(ordered, [])
	if not captured.unavailable.is_empty():
		_mark_unavailable(index, placement)
		return
	# ProcessStaticParts walks the collapsed array backward and appends class
	# 2/4 to separate lists. The remaining mesh list retains forward order.
	captured.caps.reverse()
	captured.borders.reverse()
	var parts: Array[int] = []
	for part: Node3D in ordered:
		var source: Dictionary = part.get_meta("native_mesh_source",{})
		if source.get("node_is_aabb",false) or not source.get("native_tilefade_available",false) or not source.get("native_tilefade") is int: continue
		var id := part.get_instance_id()
		var geometry: Resource = part.get_meta("native_pick_geometry",null)
		if geometry == null or not geometry.get("vertices") is PackedVector3Array: continue
		var bounds: PackedVector3Array = captured.roof_bounds[id] if captured.roof_bounds.has(id) else Tiles.part_bounds(geometry.vertices,part.global_transform)
		if bounds.is_empty(): continue
		_parts[id] = {"node":weakref(part),"bounds":bounds,"role":source.native_tilefade,"tile":index}
		parts.append(id)
	_tiles[index] = {"placement":weakref(placement),"placement_id":placement_id,"parts":parts}
	_claim_revision += 1
	state.add_tile(index,captured)
	# SpawnTile resolves x-1, x+1, y-1, y+1 and borrows class-4 Parts
	# in both directions. InitBSP and its cells split only along native X/Y.
	var width: int = terrain.definition.width
	var candidates: Array[int] = []
	if index % width > 0: candidates.append(index - 1)
	if index % width + 1 < width: candidates.append(index + 1)
	candidates.append(index - width)
	candidates.append(index + width)
	for neighbor in candidates:
		if _tiles.has(neighbor): state.link_tiles(index,neighbor)
	placement.tree_exiting.connect(_remove.bind(index,placement_id),CONNECT_ONE_SHOT)
	if source_admitted.has_connections():
		var bounds_by_part := {}
		for id: int in parts:
			if _parts[id].role not in [2,4]: bounds_by_part[id] = _parts[id].bounds
		bounds_by_part.make_read_only()
		source_admitted.emit(index, placement_id, bounds_by_part)

func candidate_ids(index: int) -> PackedInt64Array:
	var result := PackedInt64Array()
	if _current() == null or not _tiles.has(index): return result
	for id: int in _tiles[index].parts:
		if _parts[id].role not in [2,4]: result.append(id)
	return result

func claimed_sources() -> Dictionary:
	var terrain := _current()
	if terrain == null or not _unavailable.is_empty():
		return {"available":false}
	if _read_claim_revision != _claim_revision:
		var current := {}
		for id: int in _parts:
			var row: Dictionary = _parts[id]
			var part := row.node.get_ref() as MeshInstance3D
			if _placed(terrain, row.tile) != null and is_instance_valid(part) and part.is_inside_tree():
				var instance := part.get_instance()
				if instance.is_valid():
					current[id] = instance
		current.make_read_only()
		_claimed_parts = current
		_read_claim_revision = _claim_revision
	return {"available":true,"generation":_generation,"scenario":terrain.get_world_3d().scenario,
		"revision":_claim_revision,"parts":_claimed_parts}

func source_generation() -> int:
	return _generation if _current() != null else -1

static func outside(bounds: PackedVector3Array, planes: Array[Plane]) -> bool:
	# Original BoxAbovePlane uses the least signed corner, a strict > 0
	# reject, and f32 x/y/z arithmetic. Godot stores NWN Y as negative Z.
	var low := bounds[0]
	var high := bounds[1]
	for plane: Plane in planes:
		var n := plane.normal
		var x := low.x if n.x > 0.0 else high.x
		var y := low.y if n.y > 0.0 else high.y
		var z := low.z if n.z > 0.0 else high.z
		var horizontal := Tiles._single(Tiles._single(n.x*x) + Tiles._single(n.z*z))
		if Tiles._single(Tiles._single(horizontal + Tiles._single(n.y*y)) - plane.d) > 0.0: return true
	return false

func collect(bsp_nodes: Array[Dictionary], following: bool, eye: Vector3, target: Vector3, delta: float, fixed_source: bool = false) -> Dictionary:
	var terrain := _current()
	if terrain == null: return {"available":false,"reason":"area-generation-retired"}
	if not _unavailable.is_empty(): return {"available":false,"reason":"terrain-ordered-part-source-unavailable"}
	var ordinary: Dictionary = {}
	var fade: Dictionary = {}
	var caps: Array = []
	# Publication and retirement cannot interleave with this synchronous pass.
	var placed_tiles: Dictionary = {}
	var cull_groups := _culls_for(bsp_nodes) if fixed_source and bsp_nodes.is_read_only() else []
	var outside_tests := 0
	var outside_reused := 0
	state.begin_frame(following,eye,target,delta)
	for index in bsp_nodes.size():
		var bucket: Dictionary = bsp_nodes[index]
		var planes: Array[Plane] = bucket.planes
		var culls: Variant = cull_groups[index] if not cull_groups.is_empty() else null
		for id: int in bucket.parts:
			var row: Dictionary = _parts.get(id,{})
			if row.is_empty() or row.role in [2,4]: continue
			var tile: int = row.tile
			if not _tile_present(terrain,tile,placed_tiles): continue
			var role: int = row.role
			var decision := state.collect_class1_tile(tile) if role == 1 else Tiles.Transition.NONE
			var culled := false
			if role != 1 or decision == Tiles.Transition.NONE or state.mode != Tiles.Mode.ALWAYS:
				var previous: Variant = culls.get(id) if culls != null else null
				if previous == null:
					culled = outside(row.bounds,planes)
					outside_tests += 1
					if culls != null:
						culls[id] = culled
				else:
					culled = previous
					outside_reused += 1
			var alpha := state.current_alpha(tile) if decision != Tiles.Transition.NONE else 1.0
			var route := Tiles.part_route(role,state.mode,decision,alpha,culled)
			if route == Tiles.DrawRoute.OMIT: continue
			var part: MeshInstance3D = row.node.get_ref() as MeshInstance3D
			if not is_instance_valid(part) or not part.is_visible_in_tree(): continue
			if route == Tiles.DrawRoute.REGULAR: _append(ordinary,part,tile,1.0)
			elif route == Tiles.DrawRoute.FADE: _append(fade,part,tile,alpha)
	for command: Dictionary in state.finish_frame():
		var part: MeshInstance3D = command.part
		if not _tile_present(terrain,command.owner,placed_tiles) or not is_instance_valid(part) or not part.is_visible_in_tree(): continue
		if command.route == Tiles.DrawRoute.CAP: caps.append(_draw_row(part,command.owner,command.alpha))
		elif command.route == Tiles.DrawRoute.FADE: _append(fade,part,command.owner,command.alpha)
	FrameProfile.count("count_stock_second_story_outside_tests",outside_tests)
	FrameProfile.count("count_stock_second_story_outside_reused",outside_reused)
	return {"available":true,"generation":_generation,"ordinary":ordinary,"fade":fade,"caps":caps}

# Use the original moving pass on the first view. Cache the results only if
# the same immutable ordered buckets are submitted again. A Part can occur in
# different buckets with different planes, so each bucket owns its own results.
func _culls_for(bsp_nodes: Array[Dictionary]) -> Array[Dictionary]:
	if not is_same(_cull_source,bsp_nodes) or _cull_revision != _claim_revision:
		_cull_source = bsp_nodes
		_cull_revision = _claim_revision
		_cull_groups = []
		return []
	if _cull_groups.is_empty():
		for index in bsp_nodes.size():
			_cull_groups.append({})
	return _cull_groups

func release_cull_view() -> void:
	_cull_source = []
	_cull_groups = []
	_cull_revision = -1

static func _draw_row(part: MeshInstance3D, owner: int, alpha: float) -> Dictionary:
	return {"part":part,"instance":part.get_instance(),"tile":owner,"tile_alpha":alpha}

static func _append(buckets: Dictionary, part: MeshInstance3D, owner: int, alpha: float) -> void:
	var material := part.get_active_material(0)
	var texture: Texture2D = material.albedo_texture if material is BaseMaterial3D or material is ModelMaterial else null
	# Use the active resolved Godot texture identity. Numeric stock TID
	# ordering belongs to the later draw-list consumer, not this collector.
	var identity := texture.get_rid() if texture != null else RID()
	if not buckets.has(identity): buckets[identity] = []
	buckets[identity].append(_draw_row(part,owner,alpha))

func _tile_present(terrain: Node3D, index: int, placed_tiles: Dictionary) -> bool:
	var present: Variant = placed_tiles.get(index)
	if present == null:
		present = _placed(terrain,index) != null
		placed_tiles[index] = present
	return present

func _placed(terrain: Node3D, index: int) -> Node3D:
	if not _tiles.has(index): return null
	var part: Node3D = _tiles[index].placement.get_ref()
	if is_instance_valid(part) and not part.retired and not part.is_queued_for_deletion() and terrain.instances.get(index) == part: return part
	return null

func _remove(index: int, placement_id: int = -1) -> void:
	if not _tiles.has(index) or placement_id != -1 and _tiles[index].placement_id != placement_id: return
	var removed: int = _tiles[index].placement_id
	for id: int in _tiles[index].parts: _parts.erase(id)
	_tiles.erase(index)
	_claim_revision += 1
	state.remove_tile(index)
	source_retired.emit(index, removed)

func _mark_unavailable(index: int, placement: Node3D) -> void:
	var placement_id := placement.get_instance_id()
	_unavailable[index] = placement_id
	placement.tree_exiting.connect(_forget_unavailable.bind(index, placement_id), CONNECT_ONE_SHOT)

func _forget_unavailable(index: int, placement_id: int) -> void:
	if _unavailable.get(index, -1) == placement_id: _unavailable.erase(index)

func close() -> void:
	release_cull_view()
	var terrain: Node3D = _terrain.get_ref() if _terrain != null else null
	if is_instance_valid(terrain) and terrain.tile_part_source_ready.is_connected(_accept): terrain.tile_part_source_ready.disconnect(_accept)
	_terrain = null
	for index: int in _tiles.keys(): _remove(index)
	_unavailable.clear()

func _exit_tree() -> void: close()
