extends "res://systems/native_render/native_client_support_scene_parts.gd"
# Separate private activation target; old accepted adapter/Part fixtures stay
# unchanged. Full native BSP ordering/transform parity is still a boundary.
const BoxTrace=preload("res://systems/native_render/native_support_part_trace_box.gd")

func _init() -> void:
	_part_trace=BoxTrace.new()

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
	_part_trace.clear_stock_scene()
	return true

func work_counts() -> Vector4i:
	return _part_trace.work_counts()

func snapshot() -> Dictionary:
	var result:=super.snapshot()
	if main_thread():result.ordinary_policy="authored-bounds/no-material-mask/zero-normal"
	return result
