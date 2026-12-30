extends "res://systems/native_render/native_client_support_scene_parts.gd"
# Separate private activation target; old accepted adapter/Part fixtures stay
# unchanged. Full native BSP ordering/transform parity is still a boundary.
const BoxTrace=preload("res://systems/native_render/native_support_part_trace_box.gd")
const FootstepMembership=preload("res://systems/native_render/footstep_scene_membership.gd")

var _footstep_scene: FootstepMembership

func begin_footstep_scene(topology: RefCounted) -> void:
	_footstep_scene = FootstepMembership.new(topology, _part_trace._stock_bsp) if not _retired and topology != null else null

func admit_footstep_placement(key: Vector2i, instance: Node3D, tile_gob: bool = false) -> void:
	if _footstep_scene != null:
		_footstep_scene.admit(key, instance, tile_gob)

func withdraw_footstep_placement(key: Vector2i) -> void:
	if _footstep_scene != null:
		_footstep_scene.withdraw(key)

func publish_footstep_reference(reference: Node3D, model: Node3D, bundle: Dictionary, pool) -> void:
	if _footstep_scene != null:
		_footstep_scene.reference_published(reference, model, bundle, pool)

func trace_footstep_static_bsp(start: Vector3, finish: Vector3, tile_count: int, static_count: int, edge_count: int) -> Dictionary:
	if _retired or _footstep_scene == null:
		return {"available": false, "reason": "Stock footstep static membership unavailable"}
	return _footstep_scene.trace(start, finish, tile_count, static_count, edge_count)


func _init() -> void:
	_part_trace=BoxTrace.new(true)
	_vector_provider_id = _part_trace.get_instance_id()

func begin_stock_scene(topology: RefCounted) -> bool:
	return not _retired and _part_trace.begin_stock_scene(topology)

func admit_stock_placement(instance: Node3D) -> bool:
	return not _retired and _part_trace.admit_stock_placement(instance)

func admit_stock_reference(reference: Node3D, model: Node3D, bundle: Dictionary, pool) -> bool:
	return not _retired and _part_trace.admit_stock_reference(reference,model,bundle,pool)

func withdraw_stock_placement(instance: int) -> void:
	_part_trace.withdraw_stock_placement(instance)

func retire() -> bool:
	if not super.retire():
		return false
	_footstep_scene = null
	_part_trace.clear_stock_scene()
	return true

func work_counts() -> Vector4i:
	return _part_trace.work_counts()

func snapshot() -> Dictionary:
	var result:=super.snapshot()
	if main_thread():result.ordinary_policy="authored-bounds/no-material-mask/zero-normal"
	return result
