extends RefCounted
# The stock camera consumers require a common 1x viewport. Normal Forward+
# consumers can opt in to the proved, unjittered spatial render dimensions.

const MIN_SCALE := 0.5
const MAX_DIMENSION := 16384
const IDENTITY_EPSILON := 0.0001

static func _f32(value: float) -> float:
	return Color(value, 0.0, 0.0, 0.0).r

static func viewport_mode_supported(viewport: Viewport, allow_spatial: bool = false, custom_world: bool = false) -> bool:
	if not (viewport is Window or viewport is SubViewport) or viewport.use_xr or viewport.use_taa:
		return false
	# Only explicit consumers of the custom world's camera can operate
	# without a 3D viewport. Ordinary and diagnostic no-3D views stay gated.
	if viewport.disable_3d and (not custom_world or not viewport.is_inside_tree()
			or viewport != viewport.get_tree().root or not is_instance_valid(viewport.get_tree().get("_custom_renderer"))):
		return false
	var scale := viewport.scaling_3d_scale
	var mode := viewport.scaling_3d_mode
	if scale == 1.0 and mode in [Viewport.SCALING_3D_MODE_BILINEAR, Viewport.SCALING_3D_MODE_NEAREST]:
		return true
	return (allow_spatial and RenderingServer.get_current_rendering_method() == "forward_plus"
		and is_finite(scale) and scale >= MIN_SCALE and scale <= 1.0
		and mode in [Viewport.SCALING_3D_MODE_BILINEAR, Viewport.SCALING_3D_MODE_FSR])

# Call after viewport_mode_supported. In Canvas Items mode with a matching
# content base, the window size is the 3D target and scaling changes the UI rect.
static func viewport_internal_size(viewport: Viewport, allow_canvas_scale: bool = false) -> Vector2i:
	var target: Vector2i = viewport.get("size")
	if target.x <= 0 or target.y <= 0 or target.x > MAX_DIMENSION or target.y > MAX_DIMENSION:
		return Vector2i.ZERO
	var texture := viewport.get_texture()
	if texture == null:
		return Vector2i.ZERO
	var logical := viewport.get_visible_rect()
	var stretch := viewport.get_stretch_transform()
	var shared_size := logical.size == Vector2(target) and texture.get_size() == Vector2(target) and stretch == Transform2D.IDENTITY
	if not shared_size:
		var window := viewport as Window
		if (not allow_canvas_scale or window == null or logical.position != Vector2.ZERO
			or window.content_scale_mode != Window.CONTENT_SCALE_MODE_CANVAS_ITEMS or window.content_scale_size != target):
			return Vector2i.ZERO
		var factor := window.content_scale_factor
		if (not is_finite(factor) or factor <= 0.0 or not logical.size.is_equal_approx(Vector2(target) / factor)
			or not stretch.is_equal_approx(Transform2D(Vector2(factor, 0), Vector2(0, factor), Vector2.ZERO))):
			return Vector2i.ZERO
	if viewport.scaling_3d_scale == 1.0:
		return target
	return spatial_size(target, viewport.scaling_3d_mode, viewport.scaling_3d_scale)

# RendererViewport::_configure_3d_render_buffers uses float multiplication,
# then truncates to integer before writing internal_size for RendererSceneCull.
static func spatial_size(target: Vector2i, mode: int, scaling: float) -> Vector2i:
	var scale := _f32(scaling)
	if (target.x <= 0 or target.y <= 0 or not is_finite(scale)
		or scale < MIN_SCALE or scale > 1.0
		or mode not in [Viewport.SCALING_3D_MODE_BILINEAR, Viewport.SCALING_3D_MODE_FSR]):
		return Vector2i.ZERO
	if scale >= _f32(1.0 - IDENTITY_EPSILON):
		return target
	var width := _f32(_f32(float(target.x)) * scale)
	var height := _f32(_f32(float(target.y)) * scale)
	if mode == Viewport.SCALING_3D_MODE_BILINEAR:
		return Vector2i(int(clampf(width, 1.0, MAX_DIMENSION)), int(clampf(height, 1.0, MAX_DIMENSION)))
	return Vector2i(int(maxf(width, 1.0)), int(maxf(height, 1.0)))

static func aspect(size: Vector2i) -> float:
	return _f32(float(size.x) / float(size.y))
