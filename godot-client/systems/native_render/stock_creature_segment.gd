extends RefCounted

# Client 0x140767740. The live collision index supplies the resident broadphase
# candidates. Only the stock circle/segment predicate decides a hit.
static func bypass(owner: Dictionary, actor: int, control: bool) -> bool:
	return not owner.is_empty() and (
		(int(owner.get("field3b0_110", 0)) == 1 and int(owner.get("field3b0_114", 0)) == 0) or
		(int(owner.get("id", -1)) == actor and control))

static func prepare(from: Vector2, to: Vector2, radius: float) -> Dictionary:
	var vertical := from.x == to.x
	var slope := 0.0
	var constant := 0.0
	var normal_scale := 0.0
	if not vertical:
		slope = _f32(_f32(to.y - from.y) / _f32(to.x - from.x))
		constant = _f32(from.y - _f32(slope * from.x))
		normal_scale = _f32(sqrt(_f32(1.0 / _f32(_f32(slope * slope) + 1.0))))
	return {
		"to":to, "minimum":from.min(to), "maximum":from.max(to), "vertical":vertical,
		"slope":slope, "constant":constant, "normal_scale":normal_scale, "radius":_f32(radius),
	}

static func blocked(segment: Dictionary, point: Vector2, creature_radius: float) -> bool:
	var radius := _f32(float(segment.radius) + _f32(creature_radius))
	var minimum: Vector2 = segment.minimum
	var maximum: Vector2 = segment.maximum
	if segment.vertical:
		if point.y > minimum.y and point.y < maximum.y:
			return point.x >= _f32(maximum.x - radius) and point.x <= _f32(radius + maximum.x)
		return _endpoint_blocked(point, minimum if point.y <= minimum.y else maximum, radius)
	var slope: float = segment.slope
	var line_y := _f32(_f32(point.x * slope) + float(segment.constant))
	var normal_scale: float = segment.normal_scale
	var perpendicular := _f32(absf(_f32(point.y - line_y)) * normal_scale)
	if perpendicular < radius:
		var sign_from_line := -1.0 if point.y < line_y else 1.0
		var projected_x := _f32(_f32(_f32(_f32(sign_from_line * perpendicular) * slope) * normal_scale) + point.x)
		if projected_x >= minimum.x and projected_x <= maximum.x:
			return true
	return _endpoint_blocked(point, segment.to, radius)

static func _endpoint_blocked(point: Vector2, endpoint: Vector2, radius: float) -> bool:
	var delta := point - endpoint
	var distance := _f32(sqrt(_f32(_f32(delta.x * delta.x) + _f32(delta.y * delta.y))))
	return radius >= distance

static func _f32(value: float) -> float:
	return Vector2(value, 0.0).x
