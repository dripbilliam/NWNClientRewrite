extends RefCounted
const M=preload("res://systems/native_render/particle_math.gd")
# Original CNWCCreature::LoadModel803347 and world popup766ea0.
# Model-local hook height is fixed at installation, independent of animation,
# weapons, wings, robes and the rendered mesh's expanding bounding box.
static func height_for_head(found: bool,height: float) -> float:
	if not found: return M.f(2.1)
	height=M.f(height)
	return M.f(height-M.f(M.f(height*M.f(0.3))/M.f(2.4)))
static func height_for_placeable(found: bool,height: float) -> float:
	return height if found else 1.5
static func lift(point: Vector3,camera: Vector3) -> Vector3:
	var delta:=camera-point
	# Preserve original Z-up vector magnitude accumulation order after conversion.
	var square:=M.f(M.f(M.f(delta.x*delta.x)+M.f(delta.z*delta.z))+M.f(delta.y*delta.y))
	var distance:=M.f(sqrt(square))
	point.y=M.f(M.f(M.f(M.f(distance-M.f(6.06218))*M.f(0.2))/M.f(9.5))+point.y)
	return point
