extends RefCounted
# Support uses the area's stock render BSP topology and owns only its AABB
# slots. The ordinary stock movement query leaves TriMesh and triggers off.
const Bsp := preload("res://systems/native_render/visibility/bsp_collector.gd")
const SceneHit := preload("res://systems/native_render/projectile_scene.gd")
const MISS := {"available":true,"hit":false,"position":null,"normal":[]}
# CHitInfo at 0x1407ffc43 removes only bit 30 for the stock surface ray.
const FOOTSTEP_MASK := ~(1 << 30)
const FOOTSTEP_LANES := [&"trigger", &"static_triangle", &"aabb"]

var _topology: Bsp
var _slots: Dictionary
var _placements: Dictionary
var _placement_order: Dictionary
var _slot_order: Dictionary
var _references: Dictionary
var _next_placement := 0
var visited_nodes := 0
var slot_tests := 0
var vertical_reuses := 0
var reused_nodes := 0
var _routes: Dictionary = {}
var _route_nodes: Array = []
var _route_root := -1

func bind(topology: Bsp) -> bool:
	clear()
	_topology = topology
	return _topology != null

func clear() -> void:
	_topology = null
	_routes.clear()
	_route_nodes = []
	_route_root = -1
	_slots.clear()
	_placements.clear()
	_placement_order.clear()
	_slot_order.clear()
	_references.clear()
	_next_placement = 0

func erase(placement: int) -> void:
	_erase_slots(placement)
	_placement_order.erase(placement)
	_references.erase(placement)

func _erase_slots(placement: int) -> void:
	for index: int in _placements.get(placement,[]):
		var slot: Dictionary = _slots.get(index,{})
		if slot.get("placement") == placement:
			_slots.erase(index)
	_placements.erase(placement)

func erase_reference(placement: int, reference: int) -> void:
	var owners: Dictionary = _references.get(placement,{})
	var records: Array = owners.get(reference,[])
	owners.erase(reference)
	if owners.is_empty():
		_references.erase(placement)
	for index: int in _placements.get(placement,[]):
		var slot: Dictionary = _slots.get(index,{})
		if slot.get("placement")!=placement:
			continue
		for row: Dictionary in records:
			if is_same(slot.parts[0],row.part):
				_slots.erase(index)
				break

func _marker(instance: Node3D, nodes: Array) -> String:
	var model_name := str(instance.get_meta(&"native_stock_support_model_name",instance.get_meta(&"native_model_name","")))
	if model_name.is_empty():
		return ""
	var marker := model_name.left(62)+"a"
	for node: Node3D in nodes:
		if str(node.get_meta(&"native_part_name","")) == marker:
			return marker.to_lower()
	return ""

func _part_order(nodes: Array, index: int, marker: String) -> Array:
	var order: Array = []
	while index >= 0 and index < nodes.size():
		var node: Node3D = nodes[index]
		if not marker.is_empty() and str(node.get_meta(&"native_part_name","")).to_lower()==marker:
			return []
		order.push_front(index)
		var parent := int(node.get_meta(&"native_part_parent",-1))
		if parent >= index:
			return []
		index = parent
	return order

static func _before_in_flat_tree(a: Dictionary,b: Dictionary) -> bool:
	var first: Array = a.order
	var second: Array = b.order
	if first.size() != second.size():
		return first.size() < second.size()
	for index in first.size():
		if first[index] != second[index]:
			return first[index] < second[index]
	return false

func prepare_placement(instance: Node3D) -> Dictionary:
	if not instance.has_meta(&"native_scene_parts"):
		SceneHit.prepare_parts(instance)
	var physical: Array = instance.get_meta(&"native_scene_parts")
	var aabbs: Array = []
	for part: Dictionary in physical:
		var source: Variant = part.node.get_meta(&"native_mesh_source",false)
		if source is Dictionary and source.get("node_is_aabb")==true:
			if source.get("native_tilefade_available")!=true:
				return {"available":false,"reason":"Stock AABB tilefade unavailable"}
			if int(source.native_tilefade) not in [2,4]:
				aabbs.append(part)
	var references: Dictionary = _references.get(instance.get_instance_id(),{})
	if aabbs.is_empty() and references.is_empty():
		return {"available":true,"parts":aabbs}
	# CollapsePartTree walks the expanded physical Part tree breadth-first.
	# Its original parent indices survive renderer reparenting.
	var nodes: Variant = instance.get("parts")
	var marker := _marker(instance,nodes) if nodes is Array else ""
	var ordered: Array = []
	for part: Dictionary in aabbs:
		var source: Dictionary = part.node.get_meta(&"native_mesh_source")
		var index := int(source.get("part_index",-1))
		var order := _part_order(nodes,index,marker) if nodes is Array and index>=0 else [index]
		if not order.is_empty():
			ordered.append({"order":order,"part":part})
	for rows: Array in references.values():
		ordered.append_array(rows)
	ordered.sort_custom(_before_in_flat_tree)
	aabbs.clear()
	for row: Dictionary in ordered:
		if is_instance_valid(row.part.node) and not row.part.node.is_queued_for_deletion():
			aabbs.append(row.part)
	return {"available":true,"parts":aabbs}

func add_reference(instance: Node3D, reference: Node3D, model: Node3D, bundle: Dictionary, pool) -> bool:
	var id := instance.get_instance_id()
	if not _placement_order.has(id) or instance.is_queued_for_deletion() or not instance.is_ancestor_of(reference):
		return false
	var anchor: Node3D = reference.get_parent()
	var prefix: Array = anchor.get_meta(&"native_stock_support_order",[])
	if prefix.is_empty():
		var nodes: Variant = instance.get("parts")
		if not nodes is Array:
			return false
		prefix = _part_order(nodes,int(anchor.get_meta(&"native_part_index",-1)),_marker(instance,nodes))
		if prefix.is_empty():
			return false
	# ExpandReferenceParts appends the referenced root after the reference
	# node's authored children, before CollapsePartTree consumes the list.
	prefix = prefix.duplicate()
	prefix.append(2147483647)
	var rows: Array = bundle.value.nodes
	var direct: bool = model.get_meta(&"alloy_static_geometry", false)
	var rig: Variant = null if direct else model.rigs
	var model_parts: Array = [] if direct else rig.entities.get(0,{}).get("model_parts",[])
	if direct:
		if model.parts.size() != rows.size(): return false
	elif model_parts.is_empty() or model_parts[0].size()!=rows.size():
		return false
	var paths: Array = []
	var candidates: Array = []
	for index in rows.size():
		var source: Dictionary = rows[index]
		var parent := int(source.parent)
		if parent >= index or parent < -1:
			return false
		var path: Array = paths[parent].duplicate() if parent>=0 else prefix
		if parent >= 0:
			path.append(index)
		paths.append(path)
		var is_aabb: bool = source.features.has("aabb")
		if not is_aabb and not source.has("reference"):
			continue
		var part: Node3D = model.parts[index] if direct else rig.node_at(0,model_parts[0][index])
		if not is_instance_valid(part):
			return false
		if source.has("reference"):
			part.set_meta(&"native_stock_support_order",path)
		if not is_aabb:
			continue
		var mesh: Dictionary = source.mesh
		if mesh.is_empty() or mesh.get("collision_indices",[]).is_empty():
			continue
		if mesh.get("native_tilefade_available")!=true:
			return false
		if int(mesh.native_tilefade) in [2,4]:
			continue
		var geometry: Resource = part.get_meta(&"native_pick_geometry", null) if direct else pool.hidden_geometry(str(bundle.sha256),index,mesh)
		if geometry == null:
			return false
		candidates.append({"order":path,"part":{"node":part,"data":geometry.get_meta(&"native_scene_geometry")}})
	if not candidates.is_empty():
		if not _references.has(id):
			_references[id] = {}
		_references[id][reference.get_instance_id()] = candidates
	return true

func publish(placement: int, parts: Array) -> bool:
	if _topology == null:
		return false
	# Validate the whole placement before replacing any existing ownership.
	var fitted: Dictionary
	for part: Dictionary in parts:
		var node: Node3D = part.node
		if not is_instance_valid(node) or node.is_queued_for_deletion():
			return false
		# SceneBSPAddTileData fits AABB parts by their point, not their box.
		var index := _topology.fit_sphere(SceneHit.native(node.global_position),0.0)
		if index < 0:
			return false
		fitted[index] = part
	# Asynchronous reference completion keeps its SpawnTile position in the
	# ordered placement stream. A later slot can never be replaced by an
	# earlier placement merely because its reference or pose arrived late.
	if not _placement_order.has(placement):
		_next_placement += 1
		_placement_order[placement] = _next_placement
	var order: int = _placement_order[placement]
	_erase_slots(placement)
	for index: int in fitted:
		if int(_slot_order.get(index,0)) > order:
			continue
		_slot_order[index] = order
		_slots[index] = {"placement":placement,"parts":[fitted[index]]}
	if not fitted.is_empty():
		_placements[placement] = fitted.keys()
	return true

# An upright client-height segment inside the shell cannot cross any
# of the grid's X/Y splits. Remember the leaf and its path length only.
# The slots themselves are live, including after replacement or withdrawal.
func trace_vectors(start: Vector3, limit: Vector3, hit_part: Callable,
		direct_leaf: Callable = Callable()) -> Dictionary:
	if _topology == null:
		return {"available":false,"reason":"Stock scene BSP unavailable"}
	var nodes := _topology._nodes
	var root := _topology._root
	if start.x != limit.x or start.y != limit.y or _topology._cell != 10.0 \
			or not start.is_finite() or not limit.is_finite() or root < 0:
		return _walk(root, start, limit, hit_part)
	if not is_same(_route_nodes, nodes) or _route_root != root:
		_routes.clear()
		_route_nodes = nodes
		_route_root = root
	var shell: Dictionary = nodes[root]
	var low: Array = shell.low
	var high: Array = shell.high
	if start.x <= low[0] or start.y <= low[1] or start.x > high[0] or start.y > high[1] \
			or minf(start.z, limit.z) < low[2] or maxf(start.z, limit.z) > high[2]:
		return _walk(root, start, limit, hit_part)
	# A point on a plane follows the non-positive branch. Both axes
	# therefore use (low, high], including the negative padding cells.
	var cell := Vector2i(ceili(start.x / 10.0), ceili(start.y / 10.0))
	var route: Vector2i = _routes.get(cell, Vector2i(-1, 0))
	if route.x < 0:
		var index := root
		var depth := 1
		while index >= 0 and nodes[index].leaf == 0:
			var node: Dictionary = nodes[index]
			var plane: Array = node.plane
			var axis := 0 if plane[0] != 0.0 else (1 if plane[1] != 0.0 else 2)
			var direction: float = plane[axis]
			var divider: float = -direction * float(plane[3])
			var positive := start[axis] > divider if direction > 0.0 else start[axis] < divider
			index = node.positive if positive else node.negative
			depth += 1
		if index < 0 or nodes[index].leaf != 2:
			return _walk(root, start, limit, hit_part)
		var leaf: Dictionary = nodes[index]
		if leaf.low[0] != (cell.x - 1) * 10.0 or leaf.high[0] != cell.x * 10.0 \
				or leaf.low[1] != (cell.y - 1) * 10.0 or leaf.high[1] != cell.y * 10.0:
			return _walk(root, start, limit, hit_part)
		route = Vector2i(index, depth)
		_routes[cell] = route
	else:
		vertical_reuses += 1
		reused_nodes += route.y - 1
	visited_nodes += route.y
	# publish() fits every Part with radius zero. An interior node cannot
	# own a support slot. Footstep lanes use the full ordered walker.
	var slot: Variant = _slots.get(route.x)
	if slot == null: return MISS
	slot_tests += 1
	# This slot is the sole recipient. The ordered walker above retains its
	# ordinary array result when it may need to shorten a later segment.
	if direct_leaf.is_valid(): hit_part = direct_leaf
	var result: Dictionary = hit_part.call(slot.parts,
		Vector3(start.x, start.z, -start.y), Vector3(limit.x, limit.z, -limit.y))
	return result if not result.available or result.hit else MISS

func trace(start: Array, limit: Array, hit_part: Callable) -> Dictionary:
	if _topology == null:
		return {"available":false,"reason":"Stock scene BSP unavailable"}
	var origin := Vector3(start[0],start[1],start[2])
	var endpoint := Vector3(limit[0],limit[1],limit[2])
	return _walk(_topology._root,origin,endpoint,hit_part)

# This is the BSP phase of Scene::HitCheck for authored surface cues. It
# shares the topology and published AABB slot with support. The other lanes
# must be supplied from their own ordered membership; a missing lane is not
# a verified empty lane. The separate Gob pass consumes the returned limit.
func trace_footstep_bsp(start: Vector3, finish: Vector3, lanes_at: Callable, hit_part: Callable) -> Dictionary:
	if _topology == null:
		return {"available": false, "reason": "Stock surface BSP topology unavailable"}
	if not start.is_finite() or not finish.is_finite() or start.x != finish.x or start.z != finish.z:
		return {"available": false, "reason": "Stock surface BSP needs a finite vertical segment"}
	if not lanes_at.is_valid() or not hit_part.is_valid():
		return {"available": false, "reason": "Stock surface BSP membership or Part query unavailable"}
	var result := _walk(_topology._root, Vector3(start.x, -start.z, start.y),
		Vector3(finish.x, -finish.z, finish.y), hit_part, lanes_at)
	if result.get("hit", false):
		var point: Array = result.position
		result.position = Vector3(point[0], point[2], -point[1])
	return result

func _footstep_node_hit(index: int, start: Vector3, finish: Vector3, slot: Variant,
		lanes_at: Callable, hit_part: Callable) -> Dictionary:
	var lanes: Variant = lanes_at.call(index)
	if not lanes is Dictionary:
		return _missing_footstep_lane(index, &"membership")
	if not lanes.get("triggers") is Array:
		return _missing_footstep_lane(index, &"trigger")
	if not lanes.get("static_triangles") is Array:
		return _missing_footstep_lane(index, &"static_triangle")
	if lanes.get("aabb_complete") != true or (lanes.has("aabb_parts") and not lanes.aabb_parts is Array):
		return _missing_footstep_lane(index, &"aabb")
	var limit := finish
	var found := false
	# HitPartOnBSPNode 0x1400d9f20 walks trigger +0x70, then TriMesh
	# +0x20, then the single dedicated AABB pointer +0x90.
	for lane: StringName in FOOTSTEP_LANES:
		var parts: Array
		match lane:
			&"trigger": parts = lanes.triggers
			&"static_triangle": parts = lanes.static_triangles
			&"aabb": parts = lanes.get("aabb_parts", slot.parts if slot != null else [])
		for part: Variant in parts:
			if not part is Dictionary:
				return _missing_footstep_lane(index, lane)
			var result: Variant = hit_part.call(lane, part, start, limit, FOOTSTEP_MASK)
			if not result is Dictionary or result.get("available") != true or not result.has("position"):
				return _missing_footstep_lane(index, lane)
			var point: Variant = result.position
			if point == null:
				continue
			if not point is Vector3 or not point.is_finite():
				return _missing_footstep_lane(index, lane)
			limit = point
			found = true
	if not found:
		return MISS
	return {"available": true, "hit": true, "position": [limit.x, -limit.z, limit.y]}

static func _missing_footstep_lane(node: int, lane: StringName) -> Dictionary:
	return {"available": false, "reason": "Stock surface BSP lane unavailable", "node": node, "lane": lane}

func _walk(index: int, origin: Vector3, endpoint: Vector3, hit_part: Callable,
		footstep_lanes: Callable = Callable()) -> Dictionary:
	var winner := MISS
	var footstep := footstep_lanes.is_valid()
	while index >= 0:
		visited_nodes += 1
		var node: Dictionary = _topology._nodes[index]
		var slot: Variant = _slots.get(index)
		if slot != null or footstep:
			var first := Vector3(origin.x, origin.z, -origin.y)
			var last := Vector3(endpoint.x, endpoint.z, -endpoint.y)
			var result: Dictionary
			if footstep:
				result = _footstep_node_hit(index, first, last, slot, footstep_lanes, hit_part)
			else:
				slot_tests += 1
				result = hit_part.call(slot.parts, first, last)
			if not result.available:
				return result
			if result.hit:
				winner = result
				var point: Array = result.position
				endpoint = Vector3(point[0],point[1],point[2])
		if node.leaf != 0:
			break
		# InitBSP builds only unit axis planes. Comparing the coordinate to
		# the plane preserves the exact positive/zero side classification.
		var plane: Array = node.plane
		var axis := 0 if plane[0]!=0.0 else (1 if plane[1]!=0.0 else 2)
		var direction: float = plane[axis]
		var divider: float = -direction*float(plane[3])
		var start_positive := origin[axis]>divider if direction>0.0 else origin[axis]<divider
		var end_positive := endpoint[axis]>divider if direction>0.0 else endpoint[axis]<divider
		var near_child: int = node.positive if start_positive else node.negative
		if start_positive != end_positive:
			var delta := endpoint-origin
			var distance := Bsp.f(direction*origin[axis]+float(plane[3]))
			var parameter := Bsp.f(-distance/(direction*delta[axis]))
			var crossing := origin+delta*parameter
			var near := _walk(near_child,origin,crossing,hit_part,footstep_lanes)
			if not near.available or near.hit:
				return near
			index = node.negative if start_positive else node.positive
			origin = crossing
		else:
			index = near_child
	return winner
