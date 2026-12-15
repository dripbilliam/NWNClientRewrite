extends RefCounted

const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
const DISCOVERY_BUDGET := 192
# This is the outer blend radius of the local reflection in the model shader.
const PROBE_REACH := 26.0

var _world: WeakRef
var _tree: SceneTree
var _pending: Array[Node]
var _meshes: Dictionary[int, WeakRef]

func configure(world: Node3D) -> void:
	if not is_instance_valid(world) or not world.is_inside_tree():
		return
	_world = weakref(world)
	_tree = world.get_tree()
	_tree.node_added.connect(_consider)
	_tree.node_removed.connect(_retire)
	_pending.append(world)

func discover() -> void:
	for index in mini(DISCOVERY_BUDGET, _pending.size()):
		var current: Node = _pending.pop_back()
		if is_instance_valid(current) and current.is_inside_tree():
			_consider(current)
			_pending.append_array(current.get_children())

func _consider(node: Node) -> void:
	var mesh := node as MeshInstance3D
	if mesh == null:
		return
	var material := mesh.material_override as ModelMaterial
	if not _eligible(material):
		return
	var world := _world.get_ref() as Node3D
	if is_instance_valid(world) and world.is_ancestor_of(mesh) and mesh.get_world_3d() == world.get_world_3d():
		_meshes[mesh.get_instance_id()] = weakref(mesh)

func _retire(node: Node) -> void:
	if node is MeshInstance3D:
		_meshes.erase(node.get_instance_id())

func has_nearby(origin: Vector3) -> bool:
	for id: int in _meshes:
		var mesh := _meshes[id].get_ref() as MeshInstance3D
		if not is_instance_valid(mesh) or not mesh.is_visible_in_tree() or mesh.is_queued_for_deletion():
			continue
		var material := mesh.material_override as ModelMaterial
		if not _eligible(material) or mesh.mesh == null:
			continue
		var bounds := mesh.global_transform * mesh.get_aabb()
		if bounds.is_finite() and origin.distance_squared_to(origin.clamp(bounds.position, bounds.end)) < PROBE_REACH * PROBE_REACH:
			return true
	return false

func _eligible(material: ModelMaterial) -> bool:
	return material != null and (material.uses_local_material_probe() or material.uses_diffuse_material_probe())

func status() -> Dictionary:
	return {"receiver_count": _meshes.size(), "receiver_scan_pending": not _pending.is_empty()}

func close() -> void:
	if is_instance_valid(_tree):
		_tree.node_added.disconnect(_consider)
		_tree.node_removed.disconnect(_retire)
	_tree = null
	_world = null
	_pending.clear()
	_meshes.clear()
