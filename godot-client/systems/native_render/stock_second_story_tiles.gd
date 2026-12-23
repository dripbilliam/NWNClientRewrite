extends RefCounted

enum Mode { AUTO = 0, NEVER = 1, ALWAYS = 2 }
const VERTEX_GRID := 0.0010000000474974513

static func _single(value: float) -> float:
	return Vector2(value, 0.0).x

static func _rounded_vertex(value: float) -> float:
	return _single(floorf(_single(_single(value / VERTEX_GRID) + 0.5)) * VERTEX_GRID)

# ProcessStaticParts calls 0x1400c63c0 before the BSP consumes the bounds.
# Round each transformed vertex in stock axes, including the original sign
# at Z=-Y, then preserve the resulting pair without an AABB extent roundtrip.
static func part_bounds(vertices: PackedVector3Array, pose: Transform3D) -> PackedVector3Array:
	if vertices.is_empty() or not pose.is_finite():
		return PackedVector3Array()
	var low := Vector3(100000.0, 100000.0, 100000.0)
	var high := Vector3(-100000.0, -100000.0, -100000.0)
	for vertex in vertices:
		var point := pose * vertex
		if not point.is_finite():
			return PackedVector3Array()
		point = Vector3(_rounded_vertex(point.x), _rounded_vertex(point.y), -_rounded_vertex(-point.z))
		low = low.min(point)
		high = high.max(point)
	return PackedVector3Array([low, high])
