extends RefCounted

const Lifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Scenery=preload("res://systems/native_render/base_world_scenery.gd")
const NEAR_DISTANCE_SQUARED := 30.0 * 30.0
const PRIORITY_LIMIT := 4
const TRACE_LIMIT := 8

static func matched_light_to_model(previous: Dictionary, current: Dictionary, area_id: int) -> bool:
	if previous.get("objectType") != 9 or current.get("objectType") != 9:
		return false
	var id: Variant = current.get("id")
	if not Scenery.integer(id, 0, 4294967295) or previous.get("id") != id:
		return false
	if previous.get("areaId") != area_id or current.get("areaId") != area_id:
		return false
	if previous.get("replicationRemoved", false) or current.get("replicationRemoved", false):
		return false
	if previous.has("staticState") or current.has("staticState"):
		return false
	var light: Variant = previous.get("lightState")
	var prior: Variant = previous.get("replicated", {})
	if not light is Dictionary or not prior is Dictionary:
		return false
	if light.get("id") != id or not Scenery.integer(light.get("appearance"), 0, 65535) or not Scenery.vector(light.get("position")):
		return false
	if prior.has("appearance") or prior.has("position"):
		return false
	if not has_replicated_model_position(current):
		return false
	var lifetime := Lifetime.token(previous)
	return lifetime[0][1] and lifetime[1][1] and Lifetime.matches(current, lifetime)

static func has_replicated_model_position(row: Dictionary) -> bool:
	var state: Variant = row.get("replicated")
	return state is Dictionary and Scenery.integer(state.get("appearance"), 0, 65535) and Scenery.vector(state.get("position"))

static func nearby(position: Vector3, origin: Vector3) -> bool:
	return position.is_finite() and origin.is_finite() and position.distance_squared_to(origin) <= NEAR_DISTANCE_SQUARED
