extends RefCounted

const RasterOwner := preload("stock_shadow_view_runtime.gd")
const ShadowBsp := preload("stock_shadow_bsp_admission.gd")
const AreaLight := preload("res://systems/native_render/stock_shadow_area_light.gd")
const Bsp := preload("res://systems/native_render/visibility/bsp_collector.gd")

var _world: WeakRef
var _generation := -1
var _runtime: RasterOwner
var _membership := ShadowBsp.new()
var _static_frame := -1
var _last_offered := -1
var _feature_observed := false
var _environment_enabled := true

func watch(world: Node3D, enabled: bool) -> bool:
	if _world != null or not RasterOwner.retained_source_available():
		return false
	var runtime := RasterOwner.new()
	if not runtime.watch(world):
		return false
	_world = weakref(world)
	_generation = world.get("generation")
	_runtime = runtime
	_environment_enabled = enabled
	return true

func _current() -> Node3D:
	var world: Node3D = _world.get_ref() if _world != null else null
	return world if is_instance_valid(world) and world.is_inside_tree() and world.get("generation") == _generation \
		and not world.get("closed") and not world.get("retiring") else null

func attach(camera: Camera3D, known_effects: Array[CompositorEffect]) -> bool:
	return _current() != null and _runtime.attach(camera, known_effects)

func capture_neutral_or_current(view: RasterOwner.ViewInput, current_lights: AreaLight.FrameInput,
		visited: Dictionary, planes: Array, dynamic_buckets: Dictionary = {}) -> RasterOwner.Frame:
	var world := _current()
	if world == null or view == null or current_lights == null:
		return null
	var focus: Node = world.get("focus_lighting")
	if not is_instance_valid(focus):
		return null
	var receipt: Dictionary = focus.stock_shadow_frame(view.serial)
	if receipt.is_empty():
		return null
	var first := 0
	if not receipt.retained.is_empty():
		first = receipt.retained[0].id
	var retained := {}
	if _environment_enabled and _feature_observed and first != 0 and first == receipt.retained_builder_light:
		retained = _membership.visible(world.get_instance_id(), _generation, first, visited, planes,
			view.near_plane, view.far_plane, view.far_order)
	# Before renderer acknowledgement, a scoped neutral packet proves the physical
	# view. It carries no shadow geometry or selected-light plane into the draw.
	if not _feature_observed:
		receipt = receipt.merged({"dynamic": [], "retained": [], "retained_builder_light": 0}, true)
		dynamic_buckets = {}
	var prepared := _runtime.prepare(view, current_lights, _environment_enabled and _feature_observed, retained, receipt, dynamic_buckets)
	if prepared != null:
		prepared.probe = not _feature_observed
	return prepared

func accept_retained_build(frame: int, build_input: AreaLight.FrameInput, packet: Dictionary, bsp: Bsp) -> bool:
	var world := _current()
	if world == null or frame <= _static_frame or build_input == null or build_input.world_id != world.get_instance_id() \
		or build_input.generation != _generation:
		return false
	var focus: Node = world.get("focus_lighting")
	if not is_instance_valid(focus):
		return false
	var receipt: Dictionary = focus.stock_shadow_frame(frame)
	if not receipt.get("retained_builder_winner") is int:
		return false
	var winner: int = receipt.retained_builder_winner
	if winner == 0 and packet.is_empty():
		_membership.close()
		_static_frame = frame
		return true
	if winner == 0 or packet.get("builder_id") != winner or packet.get("world") != build_input.world_id or packet.get("generation") != _generation:
		return false
	for light in build_input.lights:
		if light.id != winner:
			continue
		if _membership.rebuild(packet, light, bsp):
			_static_frame = frame
			return true
		break
	return false

func offer(frame: RasterOwner.Frame) -> Dictionary:
	if _current() == null or frame == null or frame.serial <= _last_offered:
		return {}
	var payload := _runtime.publish_offer(frame)
	if not payload.is_empty():
		_last_offered = frame.serial
	return payload

func observe(frame: int) -> bool:
	if _current() == null or frame != _last_offered:
		return false
	_feature_observed = _runtime.presented(frame)
	return _feature_observed

func revoke_observation() -> void:
	_feature_observed = false

func detach_view() -> void:
	_feature_observed = false
	if _runtime != null:
		_runtime.detach_view()

func available() -> bool:
	return _feature_observed and _current() != null

func set_environment_shadows(enabled: bool) -> bool:
	if not available():
		return false
	_environment_enabled = enabled
	return true

func close() -> void:
	_world = null
	_feature_observed = false
	_membership.close()
	if _runtime != null:
		_runtime.close()
	_runtime = null
