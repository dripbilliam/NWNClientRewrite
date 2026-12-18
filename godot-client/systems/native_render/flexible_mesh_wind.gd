extends Node
# Private visual deformation for authored flexible meshes in the current world.

const Solver := preload("res://systems/native_render/flexible_mesh_solver.gd")
const SceneWind := preload("res://systems/native_render/scene_point_wind.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
const SOURCE_META := &"native_flexible_mesh"
const OWNER_META := &"native_flexible_owner_path"
const GROUP_META := &"native_flexible_group"
const WORLD_WIND_META := &"native_point_wind_owner"

const MAX_GROUPS := 4096
const MAX_SURFACES := 8192
const MAX_SURFACES_PER_GROUP := 8
const MAX_ACTIVE_GROUPS := 24
const MAX_GROUP_VERTICES := 3072
const MAX_ACTIVE_SOLVER_VERTICES := 4096
const MAX_ACTIVE_DRAW_VERTICES := 6144
const MAX_NEW_SURFACES := 8
const ACTIVE_DISTANCE_SQUARED := 36.0 * 36.0
const SELECTION_INTERVAL := 0.2
const VERTEX_BYTES := 12
const UPLOAD_EPSILON := 0.00001

class Surface extends RefCounted:
	var instance: WeakRef
	var source: ArrayMesh
	var mutable: ArrayMesh
	var mapping: PackedInt32Array
	var mapping_bytes: PackedByteArray
	var exiting: Callable

	func geometry() -> MeshInstance3D:
		return instance.get_ref() as MeshInstance3D

	func restore() -> void:
		var mesh := geometry()
		if mutable != null and mesh != null and mesh.mesh == mutable:
			mesh.mesh = source
		mutable = null

class FlexibleGroup extends RefCounted:
	var members: Dictionary[int, Surface]
	var rest: PackedVector3Array
	var constraints: PackedFloat32Array
	var displacement: float
	var tightness: float
	var period: float
	var solver: Solver
	var character := false
	var character_solver: RefCounted
	var single: Surface
	var direct_upload := false
	var previous_pose: Transform3D
	var has_pose := false
	var draw_vertices := 0
	var dirty := false
	var unsupported_mesh := false

	func clear_motion() -> void:
		for surface: Surface in members.values():
			surface.restore()
		solver = null
		character_solver = null
		direct_upload = false
		has_pose = false
		dirty = false

var _world: WeakRef
var _camera: WeakRef
var _observed_tree: SceneTree
var _groups: Dictionary[String, FlexibleGroup]
var _surface_groups: Dictionary[int, String]
var _active: Array[String]
var _selection_wait := 0.0
var _enabled := false
var _closed := false
var _uploads := 0
var _meshes_created := 0
var _wind_samples := 0

func _init() -> void:
	process_priority = 20
	set_process(false)

func _ready() -> void:
	set_process(_enabled)

static func stamp_source(mesh: MeshInstance3D, payload: Dictionary, relative_owner: NodePath, group: int) -> void:
	if payload.is_empty() or relative_owner.is_empty() or group < 0:
		return
	mesh.set_meta(SOURCE_META, payload)
	mesh.set_meta(OWNER_META, relative_owner)
	mesh.set_meta(GROUP_META, group)

func configure(world: Node3D, camera: Camera3D) -> void:
	if _closed:
		return
	var old_world: Node3D = _world.get_ref() if _world != null else null
	if old_world != world and _enabled:
		set_enabled(false)
	_world = weakref(world) if is_instance_valid(world) else null
	_camera = weakref(camera) if is_instance_valid(camera) else null

func set_enabled(enabled: bool) -> void:
	if enabled == _enabled or _closed:
		return
	if not enabled:
		_enabled = false
		set_process(false)
		_clear()
		return
	if not is_inside_tree() or _world == null or not is_instance_valid(_world.get_ref()):
		return
	_enabled = true
	_selection_wait = 0.0
	_observed_tree = get_tree()
	_observed_tree.node_added.connect(_on_node_added)
	add_model(_world.get_ref())
	set_process(true)

func add_model(model: Node) -> void:
	if not _enabled or not is_instance_valid(model):
		return
	_on_node_added(model)
	for child in model.find_children("*", "MeshInstance3D", true, false):
		_on_node_added(child)

func _on_node_added(node: Node) -> void:
	var geometry := node as MeshInstance3D
	if (not _enabled or geometry == null or not geometry.has_meta(SOURCE_META)
		or _surface_groups.size() >= MAX_SURFACES or _surface_groups.has(geometry.get_instance_id())):
		return
	var world: Node3D = _world.get_ref() if _world != null else null
	if world == null or not world.is_ancestor_of(geometry):
		return
	var path: Variant = geometry.get_meta(OWNER_META, false)
	var index: Variant = geometry.get_meta(GROUP_META, -1)
	if not path is NodePath or not index is int or index < 0:
		return
	var part_owner := geometry.get_node_or_null(path) as Node3D
	if part_owner == null or not part_owner.is_ancestor_of(geometry):
		return
	var source := geometry.mesh as ArrayMesh
	if source == null or geometry.skin != null or not _supported_mesh(source):
		return
	var payload: Variant = geometry.get_meta(SOURCE_META)
	if not payload is Dictionary:
		return
	var rest: Variant = payload.get("authored_positions")
	var constraints: Variant = payload.get("constraints")
	var mapping: Variant = payload.get("source_indices")
	if (not rest is PackedVector3Array or not constraints is PackedFloat32Array or not mapping is PackedInt32Array
		or rest.is_empty() or rest.size() > MAX_GROUP_VERTICES or rest.size() != constraints.size()):
		return
	var key := "%d:%d" % [part_owner.get_instance_id(), index]
	var group: FlexibleGroup = _groups.get(key)
	if group == null:
		if _groups.size() >= MAX_GROUPS:
			return
		group = _make_group(payload, rest, constraints)
		if group == null:
			return
		group.character = (geometry.has_meta(&"native_flexible_character")
			and ClassDB.class_exists(&"NwnCharacterFlex"))
	elif (group.members.size() >= MAX_SURFACES_PER_GROUP or group.rest != rest or group.constraints != constraints
		or group.displacement != payload.get("displacement") or group.tightness != payload.get("tightness")
		or group.period != payload.get("period")):
		return
	var count := source.surface_get_array_len(0)
	if group.draw_vertices + count > MAX_ACTIVE_DRAW_VERTICES:
		return
	var draw_mapping := _draw_mapping(source, mapping, rest.size(), count)
	if draw_mapping.is_empty():
		return
	var id := geometry.get_instance_id()
	var member := Surface.new()
	member.instance = weakref(geometry)
	member.source = source
	member.mapping = draw_mapping
	if group.character: member.mapping_bytes = draw_mapping.to_byte_array()
	member.exiting = _on_surface_exiting.bind(id)
	geometry.tree_exiting.connect(member.exiting, CONNECT_ONE_SHOT)
	group.members[id] = member
	group.single = member if group.members.size() == 1 else null
	group.draw_vertices += count
	_groups[key] = group
	_surface_groups[id] = key
	_selection_wait = 0.0

static func _supported_mesh(source: ArrayMesh) -> bool:
	if (source.get_surface_count() != 1 or source.get_blend_shape_count() != 0 or source.shadow_mesh != null
		or source.surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES):
		return false
	var count := source.surface_get_array_len(0)
	var format := source.surface_get_format(0)
	return (count > 0 and count <= MAX_ACTIVE_DRAW_VERTICES and source.surface_get_array_index_len(0) > 0
		and format & Mesh.ARRAY_FORMAT_INDEX != 0 and format & (Mesh.ARRAY_FORMAT_BONES | Mesh.ARRAY_FORMAT_WEIGHTS) == 0
		and format & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES == 0
		and RenderingServer.mesh_surface_get_format_vertex_stride(format, count) == VERTEX_BYTES
		and RenderingServer.mesh_surface_get_format_offset(format, count, Mesh.ARRAY_VERTEX) == 0)

static func _make_group(payload: Dictionary, rest: PackedVector3Array, constraints: PackedFloat32Array) -> FlexibleGroup:
	for field in ["displacement", "tightness", "period"]:
		var value: Variant = payload.get(field)
		if (not value is float and not value is int) or not is_finite(value) or value < 0.0:
			return null
	if payload.displacement <= 0.0:
		return null
	var mobile := false
	for index in rest.size():
		var weight := constraints[index]
		if not rest[index].is_finite() or not is_finite(weight) or weight < 0.0 or weight > 255.0:
			return null
		mobile = mobile or (weight > 0.0 and weight < 255.0)
	if not mobile:
		return null
	var result := FlexibleGroup.new()
	result.rest = rest
	result.constraints = constraints
	result.displacement = payload.displacement
	result.tightness = payload.tightness
	result.period = payload.period
	return result

static func _draw_mapping(source: ArrayMesh, authored_mapping: PackedInt32Array, rest_count: int,
		count: int) -> PackedInt32Array:
	var mapping := authored_mapping
	var split: Variant = source.get_meta(&"stock_normal_draw_source_vertices", false)
	if split is PackedInt32Array:
		if split.size() != count:
			return PackedInt32Array()
		mapping = PackedInt32Array()
		mapping.resize(count)
		for vertex in count:
			var source_index: int = split[vertex]
			if source_index < 0 or source_index >= authored_mapping.size():
				return PackedInt32Array()
			mapping[vertex] = authored_mapping[source_index]
	if mapping.size() != count:
		return PackedInt32Array()
	for index in mapping:
		if index < 0 or index >= rest_count:
			return PackedInt32Array()
	return mapping

func _process(delta: float) -> void:
	var began := FrameProfile.begin()
	var camera: Camera3D = _camera.get_ref() if _camera != null else null
	if is_instance_valid(camera) and camera.is_inside_tree():
		# The viewport can replace its active camera for a screenshot or cutscene.
		camera = camera.get_viewport().get_camera_3d()
	advance(delta, camera)
	FrameProfile.finish("flexible_mesh_wind_ms", began)

func advance(delta: float, camera: Camera3D) -> void:
	if not _enabled or _groups.is_empty() or not is_finite(delta) or delta < 0.0:
		return
	var world: Node3D = _world.get_ref() if _world != null else null
	if world == null or not is_instance_valid(camera) or not camera.is_inside_tree() or not camera.is_current():
		for key in _active:
			if _groups.has(key):
				_groups[key].clear_motion()
		_active.clear()
		_selection_wait = 0.0
		return
	_selection_wait -= delta
	if _selection_wait <= 0.0:
		_select_nearby(camera.global_position)
		_selection_wait = SELECTION_INTERVAL
	var wind_owner := world.get_meta(WORLD_WIND_META) as Node if world.has_meta(WORLD_WIND_META) else null
	if wind_owner is SceneWind and (wind_owner.closed
		or (wind_owner.point_count == 0 and wind_owner.grass_ambient_magnitude() == 0.0)):
		wind_owner = null
	var mesh_budget := MAX_NEW_SURFACES
	for key in _active:
		var group: FlexibleGroup = _groups.get(key)
		if group != null and (delta > 0.0 or group.character):
			mesh_budget -= _advance_group(group, delta, camera.global_position, wind_owner, mesh_budget)

func _select_nearby(eye: Vector3) -> void:
	var candidates: Array[Dictionary] = []
	for key in _groups:
		var group := _groups[key]
		if group.unsupported_mesh:
			continue
		var geometry := _visible_member(group)
		if geometry == null:
			continue
		var distance := eye.distance_squared_to(geometry.global_position)
		if distance <= ACTIVE_DISTANCE_SQUARED:
			candidates.append({"key": key, "distance": distance})
	candidates.sort_custom(func(left, right):
		return left.key < right.key if left.distance == right.distance else left.distance < right.distance)
	var selected: Array[String] = []
	var solver_vertices := 0
	var draw_vertices := 0
	for candidate in candidates:
		if selected.size() >= MAX_ACTIVE_GROUPS:
			break
		var key: String = candidate.key
		var group := _groups[key]
		if (solver_vertices + group.rest.size() > MAX_ACTIVE_SOLVER_VERTICES
			or draw_vertices + group.draw_vertices > MAX_ACTIVE_DRAW_VERTICES):
			continue
		selected.append(key)
		solver_vertices += group.rest.size()
		draw_vertices += group.draw_vertices
	for key in _active:
		if _groups.has(key) and not selected.has(key):
			_groups[key].clear_motion()
	_active = selected

static func _visible_member(group: FlexibleGroup) -> MeshInstance3D:
	if group.single != null:
		return _visible_surface(group.single)
	for member: Surface in group.members.values():
		var geometry := _visible_surface(member)
		if geometry != null: return geometry
	return null

static func _visible_surface(member: Surface) -> MeshInstance3D:
	var geometry := member.geometry()
	if (geometry != null and geometry.is_inside_tree() and geometry.is_visible_in_tree()
		and not geometry.is_queued_for_deletion()
		and (geometry.mesh == member.source or (member.mutable != null and geometry.mesh == member.mutable))):
		return geometry
	return null

func _advance_group(group: FlexibleGroup, delta: float, eye: Vector3, wind_owner: Node, budget: int) -> int:
	var anchor := _visible_member(group)
	if anchor == null or eye.distance_squared_to(anchor.global_position) > ACTIVE_DISTANCE_SQUARED:
		group.clear_motion()
		return 0
	var pose := anchor.global_transform
	if not pose.is_finite() or pose.basis.determinant() <= 0.000001:
		group.clear_motion()
		return 0
	if group.character:
		return _advance_character(group, anchor, pose, delta, wind_owner, budget)
	var moved := group.has_pose and not pose.is_equal_approx(group.previous_pose)
	var wind := _wind(wind_owner, pose.origin, delta)
	if group.solver == null:
		if not moved and wind.is_zero_approx():
			group.previous_pose = pose
			group.has_pose = true
			return 0
		var initial := group.previous_pose if group.has_pose else pose
		group.solver = Solver.new(group.rest, group.constraints, group.displacement, group.tightness, group.period)
		group.solver.advance(initial.origin, initial.basis.get_rotation_quaternion(), Vector3.ZERO, 0.0)
	var change := group.solver.advance(pose.origin, pose.basis.get_rotation_quaternion(), wind, delta)
	if not moved and wind.is_zero_approx() and group.solver.at_rest():
		group.clear_motion()
		group.previous_pose = pose
		group.has_pose = true
		return 0
	group.previous_pose = pose
	group.has_pose = true
	group.dirty = group.dirty or change > UPLOAD_EPSILON
	if not group.dirty:
		return 0
	return _publish_group(group, pose, budget)

# Character PartDanglyMesh::Animate (14004ef50) commits a single clamped
# step per admitted visit. Static world props keep their existing solver.
func _advance_character(group: FlexibleGroup, anchor: MeshInstance3D, pose: Transform3D,
		delta: float, wind_owner: Node, budget: int) -> int:
	if group.character_solver == null:
		group.character_solver = ClassDB.instantiate(&"NwnCharacterFlex")
		if not group.character_solver.configure(group.rest, group.constraints, group.displacement, group.tightness, group.period):
			group.clear_motion()
			group.unsupported_mesh = true
			return 0
		group.direct_upload = group.character_solver.has_method(&"advance_surface")
	var origin := group.previous_pose.origin if group.has_pose else Vector3.ZERO
	var sample := wind_owner != null and pose.origin.distance_to(origin) <= 1.0
	# A single live private surface has already been checked at admission.
	# Keep initial allocation, custom wind callbacks and split surfaces on
	# the general path, where source and pose are checked again after calls.
	var member := group.single
	if (group.direct_upload and member != null and member.mutable != null and anchor.mesh == member.mutable
			and (not sample or (wind_owner.get_script() == SceneWind and wind_owner.token != 0))):
		var token: int = wind_owner.token if sample else 0
		var vertices: PackedByteArray = group.character_solver.advance_surface(
			pose.origin, pose.basis.get_rotation_quaternion(), token, delta, member.mapping_bytes)
		if vertices.size() == VERTEX_BYTES * member.mapping.size():
			if sample:
				_wind_samples += 1
				wind_owner.stats.samples += 1
			group.previous_pose = pose
			group.has_pose = true
			member.mutable.surface_update_vertex_region(0, 0, vertices)
			_uploads += 1
			return 0
		# Rejection occurs before simulation. Preserve the external wind
		# owner's normal diagnostics and fallback on the same tick.
		group.direct_upload = false
	var wind := Vector3.ZERO
	if sample:
		wind = _wind(wind_owner, pose.origin, delta)
	var positions: PackedByteArray = group.character_solver.advance(
		pose.origin, pose.basis.get_rotation_quaternion(), wind, delta)
	if positions.size() != VERTEX_BYTES * group.rest.size():
		group.clear_motion()
		return 0
	group.previous_pose = pose
	group.has_pose = true
	return _publish_group(group, pose, budget)

func _wind(owner: Node, position: Vector3, delta: float) -> Vector3:
	if owner == null or not owner.has_method(&"wind_vector"):
		return Vector3.ZERO
	var sample: Variant = owner.wind_vector([position.x, -position.z, position.y], clampf(delta, 0.0125, 0.035))
	_wind_samples += 1
	if not sample is Array or sample.size() != 3:
		return Vector3.ZERO
	var world_wind := Vector3(sample[0], sample[2], -sample[1])
	return world_wind if world_wind.is_finite() else Vector3.ZERO

func _publish_group(group: FlexibleGroup, pose: Transform3D, budget: int) -> int:
	var missing := 0
	for member: Surface in group.members.values():
		var geometry := member.geometry()
		if (geometry == null or not geometry.is_inside_tree() or not geometry.global_transform.is_equal_approx(pose)
			or geometry.mesh != (member.source if member.mutable == null else member.mutable)):
			group.clear_motion()
			return 0
		if member.mutable == null:
			missing += 1
	if missing > budget:
		return 0
	var created := 0
	for member: Surface in group.members.values():
		var vertices: PackedByteArray = (group.character_solver.project(member.mapping) if group.character
			else _project(group.solver.drawn, member.mapping).to_byte_array())
		if vertices.size() != member.mapping.size() * VERTEX_BYTES:
			group.clear_motion()
			return created
		if member.mutable == null:
			member.mutable = _private_mesh(member, group.rest, group.displacement, vertices)
			if member.mutable == null:
				group.clear_motion()
				group.unsupported_mesh = true
				return created
			member.geometry().mesh = member.mutable
			created += 1
			_meshes_created += 1
		else:
			member.mutable.surface_update_vertex_region(0, 0, vertices)
			_uploads += 1
	group.dirty = false
	return created

static func _project(points: PackedVector3Array, mapping: PackedInt32Array) -> PackedVector3Array:
	var positions := PackedVector3Array()
	positions.resize(mapping.size())
	for vertex in mapping.size():
		positions[vertex] = points[mapping[vertex]]
	return positions

static func _private_mesh(member: Surface, rest: PackedVector3Array, displacement: float,
		vertices: PackedByteArray) -> ArrayMesh:
	var source := member.source
	var surfaces: Array = source.get("_surfaces")
	if surfaces.size() != 1:
		return null
	var surface: Dictionary = surfaces[0].duplicate()
	var count := member.mapping.size()
	var data: PackedByteArray = surface.get("vertex_data", PackedByteArray())
	var rest_bytes := _project(rest, member.mapping).to_byte_array()
	if data.size() < count * VERTEX_BYTES or rest_bytes != data.slice(0, count * VERTEX_BYTES):
		return null
	vertices.append_array(data.slice(vertices.size()))
	surface.vertex_data = vertices
	surface.format = int(surface.format) | Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE
	var mesh := ArrayMesh.new()
	mesh.resource_name = source.resource_name
	mesh.set("_surfaces", [surface])
	if mesh.get_surface_count() != 1:
		return null
	mesh.custom_aabb = source.get_aabb().grow(displacement)
	mesh.surface_set_material(0, source.surface_get_material(0))
	mesh.surface_set_name(0, source.surface_get_name(0))
	for key in source.get_meta_list():
		mesh.set_meta(key, source.get_meta(key))
	return mesh

func _on_surface_exiting(id: int) -> void:
	var key: String = _surface_groups.get(id, "")
	if key.is_empty():
		return
	_surface_groups.erase(id)
	var group := _groups[key]
	var member := group.members[id]
	member.restore()
	group.draw_vertices -= member.mapping.size()
	group.members.erase(id)
	group.single = group.members.values()[0] if group.members.size() == 1 else null
	if group.members.is_empty():
		_groups.erase(key)
		_active.erase(key)
	_selection_wait = 0.0

func _clear() -> void:
	if is_instance_valid(_observed_tree) and _observed_tree.node_added.is_connected(_on_node_added):
		_observed_tree.node_added.disconnect(_on_node_added)
	_observed_tree = null
	for group: FlexibleGroup in _groups.values():
		group.clear_motion()
		for member: Surface in group.members.values():
			var geometry := member.geometry()
			if geometry != null and geometry.tree_exiting.is_connected(member.exiting):
				geometry.tree_exiting.disconnect(member.exiting)
	_active.clear()
	_groups.clear()
	_surface_groups.clear()

func snapshot() -> Dictionary:
	var active_surfaces := 0
	for key in _active:
		if _groups.has(key):
			for member: Surface in _groups[key].members.values():
				active_surfaces += int(member.mutable != null)
	return {"enabled": _enabled, "groups": _groups.size(), "registered_surfaces": _surface_groups.size(),
		"selected_groups": _active.size(), "active_surfaces": active_surfaces, "vertex_uploads": _uploads,
		"private_meshes_created": _meshes_created, "wind_samples": _wind_samples}

func close() -> void:
	set_enabled(false)
	_closed = true
	_world = null
	_camera = null

func _exit_tree() -> void:
	close()

