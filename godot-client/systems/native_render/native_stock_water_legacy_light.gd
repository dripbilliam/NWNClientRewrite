extends "res://systems/native_render/native_stock_vertex_scene.gd"

const Policy := preload("res://systems/native_render/native_light_policy.gd")
const PHASE := &"stock-nonenhanced-full-before-water"

# Original SetLightGL units and caller-supplied fade. The late full-list
# publisher must use actual numbered slots; phase-zero visibility culling and
# adjusted-radius values do not apply to the legacy shader arrays.
static func ordered_rows(calls: Array, lamps: Dictionary, view: Transform3D) -> Dictionary:
	if calls.size() > VertexLight.MAX_LIGHTS or not view.is_finite():
		return {}
	var positions := PackedVector4Array()
	var colors := PackedVector4Array()
	for index in calls.size():
		if not calls[index] is Dictionary:
			return {}
		var call: Dictionary = calls[index]
		if call.get("slot", -1) != index:
			return {}
		if call.get("kind") == "disable":
			continue
		if call.get("kind") != "draw":
			return {}
		var lamp: Variant = lamps.get(call.get("id"))
		if not lamp is Dictionary:
			return {}
		var raw: Variant = lamp.get("color")
		var world_position: Variant = lamp.get("position")
		var ambient: Variant = lamp.get("ambient_only")
		var radius: Variant = lamp.get("radius")
		var fade: Variant = call.get("fade")
		if (not raw is Vector3 or not raw.is_finite() or not world_position is Vector3 or not world_position.is_finite()
			or not ambient is bool or not finite_number(radius) or not finite_number(fade) or fade < 0.0 or fade > 1.0):
			return {}
		var clamped_radius := maxf(Policy.f(float(radius)), Policy.f(0.1))
		var squared := Policy.f(clamped_radius * clamped_radius)
		var attenuation := Policy.f(9.0 / Policy.f(2.0 * squared))
		var p: Vector3 = view * world_position
		var rgb: Vector3 = raw * Policy.f(float(fade))
		if attenuation <= 0 or not p.is_finite() or not rgb.is_finite():
			return {}
		positions.append(Vector4(p.x, p.y, p.z, attenuation))
		colors.append(Vector4(rgb.x, rgb.y, rgb.z, float(ambient)))
	return {"positions": positions, "colors": colors}

static func finite_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))

func receive(frame: Dictionary, id: int, epoch: int) -> bool:
	if id != world_id or epoch != generation:
		return false
	if frame.is_empty():
		ready = false
		return true
	var phase: Variant = frame.get("phase")
	if (frame.get("world_id") != id or frame.get("generation") != epoch or
		not (phase is StringName or phase is String) or StringName(phase) != PHASE):
		return false
	# Retain the same raw sampler size. In this phase position W is the
	# per-slot quadratic term, and the shared enhanced falloff row stays zero.
	var validation := frame.duplicate()
	validation["falloff"] = Vector2.ONE
	if frame.get("gamma") != false or not VertexLight.valid_scene(validation, true):
		ready = false
		return false
	var ambient: Vector3 = frame.ambient
	var diffuse: Vector3 = frame.diffuse
	var direction: Vector3 = frame.direction_view
	var floor: Vector3 = frame.scene_color
	var positions: PackedVector4Array = frame.positions
	var colors: PackedVector4Array = frame.colors
	_image.set_pixel(0, 0, Color(ambient.x, ambient.y, ambient.z, positions.size()))
	_image.set_pixel(1, 0, Color(diffuse.x, diffuse.y, diffuse.z, 0))
	_image.set_pixel(0, 1, Color(direction.x, direction.y, direction.z, 0))
	_image.set_pixel(1, 1, Color(floor.x, floor.y, floor.z, 0))
	var fog: Vector3 = Vector3.ZERO if frame.fog_disabled else frame.fog_color
	var parameters := Vector4.ZERO if frame.fog_disabled else VertexLight.fog_parameters(frame.fog_range)
	_image.set_pixel(1, 2, Color(fog.x, fog.y, fog.z, 1))
	_image.set_pixel(0, 3, Color(parameters.x, parameters.y, parameters.z, parameters.w))
	for index in positions.size():
		var shape := positions[index]
		var color := colors[index]
		_image.set_pixel(0, index + HEADER_ROWS, Color(shape.x, shape.y, shape.z, shape.w))
		_image.set_pixel(1, index + HEADER_ROWS, Color(color.x, color.y, color.z, color.w))
	texture.update(Image.create_from_data(2, _image.get_height(), false, Image.FORMAT_RGBAF, _image.get_data()))
	ready = true
	revision += 1
	return true
