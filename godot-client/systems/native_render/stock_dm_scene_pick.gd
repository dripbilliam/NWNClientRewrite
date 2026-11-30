extends RefCounted

const Box := preload("res://tools/native_parity/doors/native_box_hit.gd")
const AuthoredBounds := preload("res://systems/native_data/native_support_authored_box.gd")
const Triangle := preload("res://systems/native_data/native_support_triangle.gd")
const CameraScene := preload("res://systems/native_render/native_camera_scene_query.gd")
const Identity := preload("res://systems/native_data/player_identity.gd")

enum Kind { MISS, BSP, GOB }
enum GeometryMode { FACES, BOUNDS }

static func unavailable(reason: String) -> Dictionary:
	return {"available": false, "reason": reason}

static func allows_control_mode(replicated: Dictionary) -> bool:
	# Set by the ordinary U/0x2000 reader at 0x1407855a8/0x1407855b3.
	# CNWCCreature starts with a sentinel master, which yields mode zero.
	var master: Variant = replicated.get("master", Identity.INVALID)
	if not Identity.integer(master, 0xffffffff): return false
	if int(master) == Identity.INVALID: return true
	var mode: Variant = replicated.get("field908")
	return Identity.integer(mode, 0xffff) and int(mode) in [0, 8]

static func walk_mask(table: Dictionary) -> Variant:
	var columns: Variant = table.get("columns")
	var rows: Variant = table.get("orderedCells")
	if not columns is Array or not rows is Array or rows.size() > 255: return null
	var column := -1
	for index: int in columns.size():
		if str(columns[index]).nocasecmp_to("Walk") == 0:
			column = index
			break
	var decimal := RegEx.create_from_string("^\\s*[-+]?[0-9]+")
	var hexadecimal := RegEx.create_from_string("^0[xX]([0-9a-fA-F]+)")
	var result := 0
	for index: int in rows.size():
		var row: Variant = rows[index]
		if not row is Array or column >= row.size(): return null
		var cell := str(row[column] if column >= 0 else table.get("defaultValue", ""))
		var value := 0
		var matched := hexadecimal.search(cell)
		if matched != null:
			var bits := matched.get_string(1).lstrip("0")
			if bits.length() > 8: return null
			value = bits.hex_to_int() if not bits.is_empty() else 0
			if value > 0x7fffffff: value -= 0x100000000
		else:
			matched = decimal.search(cell)
			if matched != null: value = clampi(matched.get_string().to_int(), -2147483648, 2147483647)
		# RecalculateWalkableMaterials 0x1406d97a6 sign-extends GetINTEntry's
		# integer and performs the x64 shift. Most shipped rows are 0 or 1.
		result |= value << (index & 63)
	return result

static func ordinary_box(start: Vector3, end: Vector3, source: Dictionary, scale: float, expansion: Vector3) -> Dictionary:
	var bounds: Variant = source.get("native_bounds")
	if source.get("native_bounds_available") != true or source.get("native_bounds_valid") != true or not bounds is Dictionary:
		return unavailable("Stock HitCheck Part bounds unavailable")
	var low: Variant = AuthoredBounds.vector(bounds.get("min"))
	var high: Variant = AuthoredBounds.vector(bounds.get("max"))
	if low == null or high == null or not is_finite(scale) or scale <= 0.0 or not expansion.is_finite():
		return unavailable("Stock HitCheck Part transform unavailable")
	var hit := Box.hit(start, end, low * scale - expansion, high * scale + expansion)
	if not hit.available: return hit
	# 0x14009079c keeps the caller's endpoint when the ray starts inside and
	# CHitInfo+0x78 is zero, as it is for the fresh Action103 request.
	return {"available": true, "position": end if hit.face == -1 else hit.get("point")}

static func classify(start: Vector3, end: Vector3, mask: int, bsp: Callable, gobs: Array, skipped: Dictionary, mode: Variant = null) -> Dictionary:
	if not start.is_finite() or not end.is_finite() or not bsp.is_valid():
		return unavailable("Stock HitCheck BSP input unavailable")
	var terrain: Variant = bsp.call(start, end, mask) if mode == null else bsp.call(start, end, mask, mode)
	if not terrain is Dictionary or terrain.get("available") != true:
		return unavailable("Stock HitCheck BSP result unavailable")
	var limit: Variant = terrain.get("position")
	if limit != null and (not limit is Vector3 or not limit.is_finite()):
		return unavailable("Stock HitCheck BSP contact unavailable")
	var kind := Kind.MISS if limit == null else Kind.BSP
	if limit == null: limit = end
	var selected: Node3D
	# Scene mode 0 uses the current Gob bucket after BSP, including its shortened
	# endpoint. Skip membership compares actual Gob pointers, not object IDs.
	for gob: Dictionary in gobs:
		var owner: Variant = gob.get("owner")
		if not is_instance_valid(owner) or not owner is Node3D or not owner.is_inside_tree() or owner.is_queued_for_deletion():
			return unavailable("Stock HitCheck Gob lifetime unavailable")
		if skipped.has(owner): continue
		var flags: Variant = gob.get("modelFlags")
		var alpha: Variant = gob.get("alpha")
		if not flags is int or not (alpha is int or alpha is float) or not is_finite(alpha):
			return unavailable("Stock HitCheck Gob eligibility unavailable")
		if (flags & 1) != 0 or alpha <= 0.0: continue
		var trace: Variant = gob.get("hitcheck")
		if not trace is Callable or not trace.is_valid():
			return unavailable("Stock HitCheck Gob query unavailable")
		var contact: Variant = trace.call(start, limit, mask) if mode == null else trace.call(start, limit, mask, mode)
		if not contact is Dictionary or contact.get("available") != true:
			return unavailable("Stock HitCheck Gob result unavailable")
		var point: Variant = contact.get("position")
		if point == null: continue
		if not point is Vector3 or not point.is_finite():
			return unavailable("Stock HitCheck Gob contact unavailable")
		selected = owner
		kind = Kind.GOB
		limit = point
	return {"available": true, "kind": kind, "position": null if kind == Kind.MISS else limit, "gob": selected}

static func placed_part(start: Vector3, end: Vector3, mask: int, node: Node3D, geometry: Resource, mode: GeometryMode = GeometryMode.BOUNDS) -> Dictionary:
	if not is_instance_valid(node) or not node.is_inside_tree() or node.is_queued_for_deletion():
		return unavailable("Stock HitCheck Part lifetime unavailable")
	if mode not in [GeometryMode.FACES, GeometryMode.BOUNDS]:
		return unavailable("Stock HitCheck Part mode unavailable")
	var source: Variant = node.get_meta("native_mesh_source", {})
	if not source is Dictionary or not source.get("node_flags") is int or not source.get("node_is_aabb") is bool:
		return unavailable("Stock HitCheck Part subtype unavailable")
	# Part vtable +0x40 distinguishes the ordinary bounds arm from the AABB
	# directed face arm. A published animated VDO must acquire its own input.
	var subtype: int = source.node_flags & 0x3e0
	if subtype not in [0x20, 0x60, 0x120, 0x220] or source.node_is_aabb != (subtype == 0x220):
		return unavailable("Stock HitCheck Part subtype unsupported")
	var pose := node.global_transform
	if not pose.is_finite() or is_zero_approx(pose.basis.determinant()):
		return unavailable("Stock HitCheck Part transform unavailable")
	var inverse := pose.affine_inverse()
	var first := inverse * start
	var limit := inverse * end
	var native_first := Vector3(first.x, -first.z, first.y)
	var native_limit := Vector3(limit.x, -limit.z, limit.y)
	var hit: Dictionary
	if not source.node_is_aabb:
		hit = ordinary_box(native_first,native_limit,source,1.0,Vector3.ZERO)
		if not hit.available or hit.position == null: return hit
		if mode == GeometryMode.BOUNDS:
			var contact: Vector3 = hit.position
			return {"available": true, "position": end if contact == native_limit else pose * Vector3(contact.x,contact.z,-contact.y)}
	hit = Triangle.nearest(geometry, [native_first.x,native_first.y,native_first.z],
		[native_limit.x,native_limit.y,native_limit.z], source, mask)
	if not hit.available: return hit
	if not hit.hit: return {"available": true, "position": null}
	var point: Array = hit.position
	return {"available": true, "position": pose * Vector3(point[0],point[2],-point[1])}


static func perspective_segment(camera: Camera3D, point: Vector2, stock_far: float) -> Dictionary:
	if not is_instance_valid(camera) or not camera.is_inside_tree() or not camera.current or camera.projection != Camera3D.PROJECTION_PERSPECTIVE:
		return unavailable("Stock cursor perspective camera unavailable")
	if not point.is_finite() or not camera.get_viewport().get_visible_rect().has_point(point):
		return unavailable("Stock cursor pixel unavailable")
	if not is_finite(stock_far) or stock_far <= camera.near:
		return unavailable("Stock cursor clip distances unavailable")
	# Camera::HitCheck0x140059060 takes the normalized MouseDir from +0x58
	# and multiplies it by the current near and far distance independently.
	var direction := camera.project_ray_normal(Vector2(Vector2i(point)))
	var origin := camera.global_position
	return {"available": true, "start": origin + direction * camera.near, "end": origin + direction * stock_far}

static func query(start: Vector3, end: Vector3, mask: int, mode: GeometryMode, inputs: Dictionary) -> Dictionary:
	if mode not in [GeometryMode.FACES, GeometryMode.BOUNDS] or inputs.get("complete") != true:
		return unavailable("Stock mode-zero Scene membership unavailable")
	var bsp: Variant = inputs.get("bsp")
	var gobs: Variant = inputs.get("gobs")
	var skipped: Variant = inputs.get("skipped")
	if not bsp is Callable or not gobs is Array or not skipped is Dictionary:
		return unavailable("Stock mode-zero Scene inputs unavailable")
	for row in gobs:
		if not row is Dictionary: return unavailable("Stock physical Gob descriptor unavailable")
	var result := classify(start,end,mask,bsp,gobs,skipped,mode)
	if not result.available: return result
	result.hitCode = result.kind
	if result.kind != Kind.GOB: return result
	var owner: Node3D = result.gob
	for row: Dictionary in gobs:
		if row.get("owner") != owner: continue
		var id: Variant = row.get("targetId")
		var object_kind: Variant = row.get("targetType")
		var lifetime: Variant = row.get("targetLifetime")
		if Identity.integer(id,0xffffffff) and int(id) != Identity.INVALID and Identity.integer(object_kind,0xff) \
				and Identity.integer(lifetime,0x1fffffffffffff) and int(lifetime) > 0:
			result.targetId = int(id)
			result.targetType = int(object_kind)
			result.targetLifetime = int(lifetime)
		break
	return result

static func query_live(world: Node3D, camera: Camera3D, pixel: Vector2, stock_far: float, action: int, source) -> Dictionary:
	if action not in [100,103,104] or not is_instance_valid(world) or not is_instance_valid(source) or world.closed or world.retiring:
		return unavailable("Stock DM Scene scope unavailable")
	var controlled: Dictionary = world.desired.get(world.controlled_id,{}).get("object",{})
	if controlled.get("objectType") != 5 or controlled.get("replicationRemoved",false) or not allows_control_mode(controlled.get("replicated",{})):
		return unavailable("Stock DM controlled mode unavailable")
	var bucket: Dictionary = source.dm_scene_bucket(camera)
	if bucket.get("complete") != true or bucket.world != world.get_instance_id() or bucket.generation != world.generation or bucket.area != world.area_id:
		return unavailable("Stock ordered physical Gob bucket unavailable")
	var segment := perspective_segment(camera,pixel,stock_far)
	if not segment.available: return segment
	var mode := GeometryMode.FACES if action == 100 else GeometryMode.BOUNDS
	var mask: Variant = walk_mask(world.surface.table) if action == 103 else Triangle.DEFAULT_AABB_MASK
	if not mask is int:
		return unavailable("Stock active Walk surface mask unavailable")
	var gobs: Array[Dictionary] = []
	for gob: Dictionary in bucket.gobs:
		var row := {"owner":gob.node,"modelFlags":gob.flags,"alpha":gob.owner_alpha,"hitcheck":_trace_live_gob.bind(gob)}
		var id: Variant = world.instances.find_key(gob.node)
		if id is int:
			var object: Dictionary = world.desired.get(id,{}).get("object",{})
			if Identity.integer(object.get("id"),0xffffffff) and int(object.id) == id \
					and Identity.integer(object.get("areaId"),0xffffffff) and int(object.areaId) == world.area_id \
					and not object.get("replicationRemoved",false):
				row.merge({"targetId":id,"targetType":object.get("objectType"),"targetLifetime":object.get("nativeLifetime")})
		gobs.append(row)
	return query(segment.start,segment.end,int(mask),mode,
		{"complete":true,"bsp":_trace_live_bsp.bind(world),"gobs":gobs,"skipped":{}})

static func _trace_live_bsp(start: Vector3, end: Vector3, mask: int, _mode: GeometryMode, world: Node3D) -> Dictionary:
	if not world.ready_for_admission() or not world.surface.ready():
		return unavailable("Stock walk BSP surface unavailable")
	var surface = world.surface
	var first := [start.x,-start.z,start.y]
	var last := [end.x,-end.z,end.y]
	var best: Variant = null
	for index: int in surface.camera_segment_candidates(first,last):
		var tile: Dictionary = surface.definition.tiles[index]
		if not surface.meshes.has(tile.model): return unavailable("Stock walk BSP Part unavailable")
		var origin: Vector2 = surface.tile_origin(index)
		var orientation := int(tile.orientation)
		var height: float = tile.position.y
		var hit := Triangle.nearest(surface.collision_geometry(str(tile.model)),
			CameraScene.tile_local(first,origin,orientation,height),
			CameraScene.tile_local(last,origin,orientation,height),{"node_is_aabb":true},mask)
		if not hit.available: return hit
		if hit.hit:
			last = CameraScene.tile_world(hit.position,origin,orientation,height)
			best = Vector3(last[0],last[2],-last[1])
	return {"available":true,"position":best}

static func _trace_live_gob(start: Vector3, end: Vector3, mask: int, mode: GeometryMode, gob: Dictionary) -> Dictionary:
	var owner: Node3D = gob.node
	var source: Dictionary = gob.source
	var mesh_of_part := {}
	for shape: Dictionary in source.shapes:
		if shape.mesh != null: mesh_of_part[shape.index] = shape.mesh.get_ref()
	var limit := end
	var best: Variant = null
	for index: int in source.parts.size():
		if source.defs[index].mesh.is_empty(): continue
		var part: Node3D = source.parts[index].get_ref()
		if not is_instance_valid(part) or not owner.is_ancestor_of(part) or not part.has_meta("native_mesh_source"):
			return unavailable("Stock live Gob Part unavailable")
		var data: Resource
		var mesh: MeshInstance3D = mesh_of_part.get(index)
		if is_instance_valid(mesh) and mesh.mesh != null and mesh.mesh.has_meta("native_scene_geometry"):
			data = mesh.mesh.get_meta("native_scene_geometry")
		elif part.has_meta("native_pick_geometry"):
			var resource: Resource = part.get_meta("native_pick_geometry")
			data = resource.get_meta("native_scene_geometry") if resource.has_meta("native_scene_geometry") else null
		var hit := placed_part(start,limit,mask,part,data,mode)
		if not hit.available: return hit
		if hit.position is Vector3:
			var point: Vector3 = hit.position
			var native_point := Vector3(point.x,-point.z,point.y)
			if native_point.distance_to(gob.center) >= float(gob.radius):
				return unavailable("Stock live Gob sphere admission uncertain")
			limit = point
			best = point
	return {"available":true,"position":best}
