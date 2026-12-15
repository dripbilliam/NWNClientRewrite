extends SceneTree

const Extent := preload("res://systems/native_render/spatial_render_extent.gd")
const Highlight := preload("res://systems/native_render/highlighting/native_highlight_bounds_kernel.gd")
const CameraBoundary := preload("res://systems/native_render/visibility/camera_boundary.gd")
const Grass := preload("res://systems/native_render/native_grass_world.gd")

var checks: Dictionary

func _initialize() -> void:
	call_deferred("_run")

func _check(name: String, passed: bool) -> void:
	checks[name] = passed
	if not passed:
		push_error(name)

func _run() -> void:
	var bilinear := Viewport.SCALING_3D_MODE_BILINEAR
	var fsr := Viewport.SCALING_3D_MODE_FSR
	var native := Vector2i(1353, 767)
	_check("100% spatial modes preserve native extent", Extent.spatial_size(native, bilinear, 1.0) == native
		and Extent.spatial_size(native, fsr, 1.0) == native)
	_check("odd dimensions truncate at 50%", Extent.spatial_size(native, bilinear, 0.5) == Vector2i(676, 383))
	_check("odd dimensions truncate for FSR1", Extent.spatial_size(native, fsr, 0.75) == Vector2i(1014, 575))
	_check("float32 multiplication rounds before truncation",
		Extent.spatial_size(Vector2i(1300, 901), bilinear, 0.7) == Vector2i(910, 630))
	_check("spatial epsilon bypass retains original size", Extent.spatial_size(native, fsr, 0.99995) == native
		and Extent.spatial_size(native, bilinear, 0.9998) != native)
	_check("spatial extent never falls below one",
		Extent.spatial_size(Vector2i.ONE, fsr, 0.5) == Vector2i.ONE
		and Extent.spatial_size(Vector2i.ONE, bilinear, 0.5) == Vector2i.ONE)
	_check("only Bilinear clamps an oversized scaled dimension",
		Extent.spatial_size(Vector2i(50000, 3), bilinear, 0.5) == Vector2i(16384, 1)
		and Extent.spatial_size(Vector2i(50000, 3), fsr, 0.5) == Vector2i(25000, 1))
	_check("reject temporal, nearest, upscaled and invalid inputs", Extent.spatial_size(native, Viewport.SCALING_3D_MODE_FSR2, 0.5) == Vector2i.ZERO
		and Extent.spatial_size(native, Viewport.SCALING_3D_MODE_NEAREST, 0.5) == Vector2i.ZERO
		and Extent.spatial_size(native, bilinear, 1.01) == Vector2i.ZERO
		and Extent.spatial_size(native, fsr, 0.49) == Vector2i.ZERO
		and Extent.spatial_size(native, fsr, NAN) == Vector2i.ZERO
		and Extent.spatial_size(Vector2i(8, 0), fsr, 0.5) == Vector2i.ZERO)

	var viewport := SubViewport.new()
	viewport.size = native
	root.add_child(viewport)
	_check("unscaled ordinary viewport remains eligible", Extent.viewport_mode_supported(viewport))
	viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_NEAREST
	_check("unscaled nearest remains eligible for strict camera basis", Extent.viewport_mode_supported(viewport))
	viewport.scaling_3d_mode = bilinear
	viewport.scaling_3d_scale = 0.75
	_check("strict camera basis rejects scaled viewport", not Extent.viewport_mode_supported(viewport))
	viewport.scaling_3d_scale = 1.0
	viewport.scaling_3d_mode = fsr
	_check("strict camera basis rejects FSR configuration at 100%", not Extent.viewport_mode_supported(viewport))
	viewport.scaling_3d_mode = bilinear
	viewport.use_taa = true
	_check("temporal jitter rejected", not Extent.viewport_mode_supported(viewport, true))
	viewport.use_taa = false
	viewport.use_xr = true
	_check("XR rejected", not Extent.viewport_mode_supported(viewport, true))
	viewport.use_xr = false
	viewport.disable_3d = true
	_check("2D-only view rejected", not Extent.viewport_mode_supported(viewport, true))
	viewport.free()

	var pose := Transform3D(Basis(Vector3.UP, 0.4), Vector3(8.0, 2.0, -5.0))
	var logical := Vector2i(102, 103)
	var scaled := Extent.spatial_size(logical, fsr, 0.5)
	var before := Projection.create_perspective(60.0, Extent.aspect(logical), 0.1, 60.0)
	var after := Projection.create_perspective(60.0, Extent.aspect(scaled), 0.1, 60.0)
	var original_planes := Highlight._spatial_planes(before, pose)
	var scaled_planes := Highlight._spatial_planes(after, pose)
	_check("scaled projection keeps internal aspect", scaled == Vector2i(51, 51) and scaled_planes.size() == 6)
	_check("scaled planes accept forward center and reject positions behind camera",
		_scaled_clip_accepts(scaled_planes, pose * Vector3(0.0, 0.0, -3.0))
		and not _scaled_clip_accepts(scaled_planes, pose * Vector3(0.0, 0.0, 1.0)))
	var side := tan(deg_to_rad(30.0)) * 5.0
	var x_scaled_only := side * 0.996
	_check("highlight stays visible in the scaled-only edge on both sides",
		not _scaled_clip_accepts(original_planes, pose * Vector3(x_scaled_only, 0.0, -5.0))
		and not _scaled_clip_accepts(original_planes, pose * Vector3(-x_scaled_only, 0.0, -5.0))
		and _scaled_clip_accepts(scaled_planes, pose * Vector3(x_scaled_only, 0.0, -5.0))
		and _scaled_clip_accepts(scaled_planes, pose * Vector3(-x_scaled_only, 0.0, -5.0))
		and not _scaled_clip_accepts(scaled_planes, pose * Vector3(side * 1.01, 0.0, -5.0)))
	_check("clip plane is conservative at the exact internal edge",
		_scaled_clip_accepts(scaled_planes, pose * Vector3(side + 0.0005, 0.0, -5.0)))
	var pinned_width := Projection.create_perspective(60.0, Extent.aspect(Vector2i(80, 40)), 0.1, 60.0, true)
	var pinned_planes := Highlight._spatial_planes(pinned_width, Transform3D.IDENTITY)
	_check("Keep Width fixes horizontal extent instead", _scaled_clip_accepts(pinned_planes, Vector3(side * 0.9, 0.0, -5.0))
		and not _scaled_clip_accepts(pinned_planes, Vector3(0.0, side * 0.65, -5.0)))
	_check("grass and strict camera boundary compile", Grass != null and CameraBoundary != null)

	var failures := checks.values().count(false)
	print("SPATIAL_RENDER_EXTENT " + JSON.stringify({"checks": checks, "failure_count": failures}))
	quit(0 if failures == 0 else 1)

func _scaled_clip_accepts(planes: Array[Plane], point: Vector3) -> bool:
	return planes.size() == 6 and planes.all(func(plane: Plane) -> bool: return plane.distance_to(point) <= 0.0)

