extends RefCounted
# Native Camera.MapToScreen(false) is GUI-up. Round in that coordinate system
# before converting to the Godot UI viewport's downwards Y. Translation by H
# must precede CVTT: -y alone differs offscreen and at half-pixel boundaries.
# This adapts the current Godot UI viewport; original GUI-scale remapping is a
# separate camera/viewport policy, not inferred from a text message.
const F=preload("res://systems/native_render/particle_math.gd")
# Physical projection belongs to the startup-selected world camera. A bound
# camera stays bound through area changes, including when its owner expires.
static func world_point(camera: Camera3D, point: Vector3, front_only := false) -> Vector2:
	if not point.is_finite(): return Vector2.INF
	if camera.has_meta(&"alloy_map_to_screen"):
		var project: Callable = camera.get_meta(&"alloy_map_to_screen")
		if not project.is_valid(): return Vector2.INF
		return project.call(camera, Vector3(point.x, -point.z, point.y), front_only)
	if front_only and camera.is_position_behind(point): return Vector2.INF
	return camera.unproject_position(point)

static func screen_down(point: Vector2,height: float) -> Dictionary:
	var screen: Variant=screen_point(point,height)
	return {"ready":true,"screen":screen} if screen is Vector2 else {"ready":false}

static func screen_point(point: Vector2,height: float) -> Variant:
	if not point.is_finite() or not is_finite(height) or height<=0:return null
	var viewport_y:=F.f(height)
	var native_y:=F.f(viewport_y-point.y)
	# Vector2 components and 0.5 already use exact native inputs. CVTT
	# performs the single binary32 conversion of the sum itself.
	var x:=F.cvtt(point.x+0.5)
	var y:=F.cvtt(native_y+0.5)
	return Vector2(x,F.f(viewport_y-F.f(float(y))))
